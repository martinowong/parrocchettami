import Foundation
import AVFoundation
import Darwin

class Transcriber: ObservableObject, @unchecked Sendable {
    @Published var cliReady = false
    @Published var isTranscribing = false
    @Published var transcriptionPhase: TranscriptionPhase = .idle
    @Published var transcriptionProgress: Double?
    @Published var transcriptionResult: TranscriptionResult?
    @Published var cliError: String?
    @Published var debugLog: String = ""
    @Published var parakeetVersion: String = "Unknown"

    private var cliPath: String?
    private var modelPath: String?
    private let processRunner = ProcessRunner()
    private lazy var speakerDiarization = SpeakerDiarizationService(processRunner: processRunner)
    private let cancelLock = NSLock()
    private let transcriptionLock = NSLock()
    private var pendingCancel = false
    private var transcriptionInProgress = false

    func cancel() {
        guard isTranscribing else { return }
        cancelLock.withLock { pendingCancel = true }
        processRunner.cancel()
        transcriptionPhase = .stopping
        transcriptionProgress = nil
    }

    @MainActor
    func locateCLI() async {
        cliReady = false
        cliError = nil
        cliPath = nil
        modelPath = nil
        var log = ""
        let candidates = cliSearchPaths()
        log += "Looking for parakeet-cli:\n"
        for path in candidates {
            let exists = FileManager.default.isExecutableFile(atPath: path)
            log += "  \(path) → \(exists ? "FOUND" : "not found")\n"
            if exists {
                cliPath = path
            }
        }
        if cliPath == nil {
            log += "NOT FOUND in any path.\n"
            cliError = "The bundled transcription engine is missing."
            debugLog = log
            parakeetVersion = "Unknown"
            return
        }
        let modelCandidates = modelSearchPaths()
        log += "\nLooking for model:\n"
        for path in modelCandidates {
            let exists = FileManager.default.fileExists(atPath: path)
            let isValid = exists && modelCandidateIsValid(atPath: path)
            let status = exists
                ? (isValid ? "FOUND" : "FOUND but checksum failed")
                : "not found"
            log += "  \(path) → \(status)\n"
            if isValid && modelPath == nil {
                modelPath = path
            }
        }
        if modelPath == nil {
            log += "NOT FOUND in any path.\n"
            cliError = "The speech model is not installed or failed its integrity check."
            debugLog = log
            return
        }
        cliReady = true
        cliError = nil
        log += "\nCLI: \(cliPath!)\nModel: \(modelPath!)\nREADY."
        debugLog = log

        let locatedCLIPath = cliPath!
        let engineVersion = await Self.readParakeetVersion(atPath: locatedCLIPath)
        guard cliPath == locatedCLIPath else { return }
        parakeetVersion = engineVersion
        debugLog += "\nVersion: \(engineVersion)"
    }

    func transcribe(
        fileURL: URL,
        language: String = "",
        diarizationEnabled: Bool = false,
        expectedSpeakerCount: Int? = nil
    ) async throws -> TranscriptionResult {
        let acquiredTranscriptionSlot = transcriptionLock.withLock { () -> Bool in
            guard !transcriptionInProgress else { return false }
            transcriptionInProgress = true
            return true
        }
        guard acquiredTranscriptionSlot else {
            throw TranscriberError.alreadyTranscribing
        }
        processRunner.beginCancellationScope()
        defer {
            processRunner.endCancellationScope()
            transcriptionLock.withLock { transcriptionInProgress = false }
        }

        if cancelLock.withLock({ pendingCancel }) {
            throw TranscriberError.cancelled
        }

        guard let cli = cliPath, let model = modelPath else {
            let msg = "Not ready: CLI=\(cliPath ?? "nil") Model=\(modelPath ?? "nil")"
            await logError(msg)
            throw TranscriberError.notReady(msg)
        }

        await MainActor.run {
            isTranscribing = true
            transcriptionPhase = .preparing
            transcriptionProgress = nil
        }
        defer {
            cancelLock.withLock { pendingCancel = false }
            Task { @MainActor in
                isTranscribing = false
                transcriptionPhase = .idle
                transcriptionProgress = nil
            }
        }

        let needsScoped = fileURL.startAccessingSecurityScopedResource()
        defer { if needsScoped { fileURL.stopAccessingSecurityScopedResource() } }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("parrocchettami-transcribe-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            await logError("Failed to create temp directory: \(error.localizedDescription)")
            throw TranscriberError.processFailed("Cannot prepare temporary workspace: \(error.localizedDescription)")
        }
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        let tempFile = tempDir.appendingPathComponent(fileURL.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: fileURL, to: tempFile)
        } catch {
            await logError("Failed to copy file to temp: \(error.localizedDescription)")
            throw TranscriberError.processFailed("Cannot copy audio file: \(error.localizedDescription)")
        }

        let wavFile = tempDir.appendingPathComponent("transcribe_input.wav")

        let ext = fileURL.pathExtension.lowercased()
        do {
            await MainActor.run { transcriptionPhase = .converting }
            try await convertAudioTo16kHzMonoWAV(
                sourceURL: tempFile,
                destinationURL: wavFile,
                processRunner: processRunner,
                resourceBaseDir: resourceBaseDir(),
                allowSystemOpusDecoderFallback: false
            )
        } catch AudioConversionError.cancelled {
            throw TranscriberError.cancelled
        } catch {
            throw TranscriberError.processFailed("Cannot convert audio: \(error.localizedDescription)")
        }

        if cancelLock.withLock({ pendingCancel }) {
            throw TranscriberError.cancelled
        }

        let chunks: [AudioChunk]
        do {
            chunks = try splitAudioForTranscription(
                sourceURL: wavFile,
                outputDirectory: tempDir
            )
        } catch {
            throw TranscriberError.processFailed(
                "Cannot prepare audio sections: \(error.localizedDescription)"
            )
        }

        if cancelLock.withLock({ pendingCancel }) {
            throw TranscriberError.cancelled
        }

        let fileSize = (try? wavFile.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let logMsg = """
        Transcribing:
          Source: \(fileURL.path)
          Input:  \(wavFile.path) (\(ext.uppercased()) → 16kHz mono WAV)
          Size:   \(fileSize) bytes
          Sections: \(chunks.count)
          CLI:    \(cli)
          Model:  \(model)
        """
        await MainActor.run { debugLog = logMsg }

        do {
            var completedSections: [(result: TranscriptionResult, offset: TimeInterval)] = []
            var sectionLogs: [String] = []
            var cpuFallbackCount = 0
            let totalSectionDuration = chunks.reduce(0) { $0 + $1.duration }
            var completedSectionDuration: TimeInterval = 0

            for (index, chunk) in chunks.enumerated() {
                if cancelLock.withLock({ pendingCancel }) {
                    throw TranscriberError.cancelled
                }

                let progressBeforeSection = chunks.count > 1 && totalSectionDuration > 0
                    ? completedSectionDuration / totalSectionDuration
                    : nil
                await MainActor.run {
                    transcriptionPhase = chunks.count == 1
                        ? .transcribing
                        : .transcribingSection(index + 1, chunks.count)
                    transcriptionProgress = progressBeforeSection
                }

                var args = [
                    "transcribe",
                    "--model", model,
                    "--input", chunk.url.path,
                    "--json",
                    "--timestamps"
                ]
                if !language.isEmpty {
                    args.append(contentsOf: ["--lang", language])
                }

                let section = try await transcribeSection(
                    cli: cli,
                    arguments: args
                )
                completedSections.append((section.result, chunk.startTime))
                completedSectionDuration += chunk.duration
                if chunks.count > 1, totalSectionDuration > 0 {
                    let progress = min(completedSectionDuration / totalSectionDuration, 1)
                    await MainActor.run {
                        transcriptionProgress = progress
                    }
                }
                cpuFallbackCount += section.usedCPUFallback ? 1 : 0
                sectionLogs.append(
                    "Section \(index + 1)/\(chunks.count), offset \(String(format: "%.2f", chunk.startTime))s:\n\(section.debugLog)"
                )
            }

            var result = TranscriptionResult.merging(completedSections)
            var diarizationNote = ""
            if diarizationEnabled, !result.words.isEmpty {
                await MainActor.run { transcriptionPhase = .diarizing }
                do {
                    let segments = try await speakerDiarization.diarize(
                        audioURL: wavFile,
                        workingDirectory: tempDir,
                        expectedSpeakerCount: expectedSpeakerCount
                    )
                    result = result.assigningSpeakers(from: segments)
                    let speakerCount = Set(segments.map(\.speaker)).count
                    diarizationNote =
                        "\nSpeaker diarization: \(segments.count) segments, \(speakerCount) speakers.\n"
                } catch ProcessRunnerError.cancelled {
                    throw TranscriberError.cancelled
                } catch {
                    // Diarization is experimental and must never discard a successful transcript.
                    diarizationNote =
                        "\nSpeaker diarization unavailable; transcript kept without labels: \(error.localizedDescription)\n"
                }
            }
            await MainActor.run {
                transcriptionPhase = .formatting
                transcriptionProgress = 1
            }
            let fallbackNote = cpuFallbackCount == 0
                ? ""
                : "\n\(cpuFallbackCount) section(s) used the CPU fallback after Metal ran out of memory.\n"
            let finalDebugLog =
                "\(logMsg)\(fallbackNote)\(diarizationNote)\n\(sectionLogs.joined(separator: "\n\n"))"
            await MainActor.run {
                debugLog = finalDebugLog
            }
            if cancelLock.withLock({ pendingCancel }) {
                throw TranscriberError.cancelled
            }
            return result
        } catch ProcessRunnerError.cancelled {
            throw TranscriberError.cancelled
        } catch let error as TranscriberError {
            throw error
        } catch {
            throw TranscriberError.processFailed("Cannot run parakeet-cli: \(error.localizedDescription)")
        }
    }

    private func transcribeSection(
        cli: String,
        arguments: [String]
    ) async throws -> (result: TranscriptionResult, debugLog: String, usedCPUFallback: Bool) {
        let metalOutput = try await processRunner.run(
            executableURL: URL(fileURLWithPath: cli),
            arguments: arguments
        )

        guard ParakeetOutputDecoder.isMetalOutOfMemory(metalOutput) else {
            let decoded = try ParakeetOutputDecoder.decode(metalOutput)
            return (decoded.result, decoded.debugLog, false)
        }

        if cancelLock.withLock({ pendingCancel }) {
            throw TranscriberError.cancelled
        }
        await MainActor.run { transcriptionPhase = .retryingOnCPU }
        var cpuEnvironment = minimalSubprocessEnvironment()
        cpuEnvironment["PARAKEET_DEVICE"] = "cpu"
        let cpuOutput = try await processRunner.run(
            executableURL: URL(fileURLWithPath: cli),
            arguments: arguments,
            environment: cpuEnvironment
        )

        do {
            let decoded = try ParakeetOutputDecoder.decode(cpuOutput)
            return (decoded.result, decoded.debugLog, true)
        } catch {
            throw TranscriberError.processFailed(
                """
                This Mac ran out of graphics memory. Parrocchettami automatically retried that audio section on the CPU, but the retry also failed.

                Close memory-heavy apps and try again.

                CPU fallback details:
                \(error.localizedDescription)
                """
            )
        }
    }

    @MainActor
    private func logError(_ msg: String) {
        debugLog = msg
    }

    private func cliSearchPaths() -> [String] {
        let base = resourceBaseDir()
        return [
            "\(base)/bin/parakeet-cli",
        ]
    }

    private func modelSearchPaths() -> [String] {
        let base = resourceBaseDir()
        let names = [
            "tdt-0.6b-v3-q5_k.gguf",
            "tdt-0.6b-v3-q8_0.gguf",
            "tdt-0.6b-v3-f16.gguf",
        ]
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Parrocchettami/models").path
        return names.map { "\(appSupport)/\($0)" }
            + names.map { "\(base)/models/\($0)" }
    }

    private func modelCandidateIsValid(atPath path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard url.lastPathComponent == ModelInstaller.modelFileName else { return true }
        return ModelInstaller.modelFileIsValid(at: url)
    }

    private func resourceBaseDir() -> String {
        if let env = ProcessInfo.processInfo.environment["PARROCCHETTAMI_HOME"] {
            return env
        }
        if let resources = Bundle.main.resourceURL?.path {
            return resources
        }
        return FileManager.default.currentDirectoryPath
    }

    private static func readParakeetVersion(atPath path: String) async -> String {
        await Task.detached(priority: .utility) {
            ProcessVersionProbe.firstOutputLine(
                executableURL: URL(fileURLWithPath: path),
                arguments: ["--version"],
                timeout: 0.75
            ) ?? "Unknown"
        }.value
    }

}

enum ProcessVersionProbe {
    static func firstOutputLine(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval
    ) -> String? {
        let process = Process()
        let outputPipe = Pipe()

        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = minimalSubprocessEnvironment()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(max(0, timeout))
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }

        let timedOut = process.isRunning
        if timedOut {
            process.terminate()
            let terminationDeadline = Date().addingTimeInterval(0.2)
            while process.isRunning, Date() < terminationDeadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if process.isRunning {
                Darwin.kill(process.processIdentifier, SIGKILL)
            }
        }

        process.waitUntilExit()
        guard !timedOut, process.terminationStatus == 0 else { return nil }

        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return nil }
        return text.components(separatedBy: .newlines).first
    }
}

enum ParakeetOutputDecoder {
    static func isMetalOutOfMemory(_ output: ProcessOutput) -> Bool {
        guard output.terminationStatus != 0 else { return false }
        let normalized = output.text.lowercased()
        return normalized.contains("kiogpucommandbuffercallbackerroroutofmemory")
            || (normalized.contains("ggml_metal")
                && normalized.contains("insufficient memory"))
    }

    static func decode(_ output: ProcessOutput) throws -> (result: TranscriptionResult, debugLog: String) {
        let raw = output.stdoutText
        let sanitized = sanitizeJSONOutput(raw)

        let candidates = jsonObjects(in: sanitized)

        let detail = """
        Exit code: \(output.terminationStatus)
        JSON candidates found: \(candidates.count)
        --- STDOUT FIRST 500 CHARS ---
        \(String(raw.prefix(500)))
        --- STDOUT LAST 500 CHARS ---
        \(String(raw.suffix(500)))
        --- STDERR LAST 500 CHARS ---
        \(String(output.stderrText.suffix(500)))
        """

        if output.terminationStatus != 0 {
            throw TranscriberError.processFailed(detail)
        }

        var lastJSONError: Error?
        var lastCandidatePreview: String = ""
        for jsonObject in deduplicated(candidates) {
            guard let jsonData = jsonObject.data(using: .utf8) else { continue }
            do {
                let resp = try decodeTranscriptionResponse(from: jsonData)
                return (
                    TranscriptionResult(
                        text: resp.text,
                        words: resp.words ?? [],
                        frameSec: resp.frame_sec ?? 0.08
                    ),
                    detail
                )
            } catch {
                lastJSONError = error
                lastCandidatePreview = String(jsonObject.prefix(200))
            }
        }

        if let firstCandidate = candidates.first,
           let text = extractTextField(from: firstCandidate) {
            var words: [TimedWord] = []
            if let wordsText = extractRawWordsArray(from: firstCandidate),
               let data = wordsText.data(using: .utf8),
               let parsed = try? JSONDecoder().decode([TimedWord].self, from: data) {
                words = parsed
            }
            return (
                TranscriptionResult(text: text, words: words, frameSec: 0.08),
                detail
            )
        }

        if let lastJSONError,
           candidates.contains(where: { $0.contains("\"text\"") || $0.contains("\"words\"") }) {
            throw TranscriberError.processFailed(
                "JSON parse failed: \(lastJSONError.localizedDescription)\nCandidate preview: \(lastCandidatePreview)\n\(detail)")
        }

        let plainOutput = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidates.isEmpty, !plainOutput.isEmpty {
            return (
                TranscriptionResult(text: plainOutput, words: [], frameSec: 0.08),
                detail
            )
        }

        throw TranscriberError.processFailed("No output from transcription.\n\(detail)")
    }

    private static func sanitizeJSONOutput(_ raw: String) -> String {
        raw.components(separatedBy: "\n")
            .map { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("ggml_") || trimmed.hasPrefix("[parakeet]") || trimmed.hasPrefix("main:") {
                    return ""
                }
                var cleaned = line
                for phrase in ["ggml_metal_free: deallocating", "ggml_metal_free", "ggml_metal_init:"] {
                    cleaned = cleaned.replacingOccurrences(of: phrase, with: "")
                }
                return cleaned
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private static func extractTextField(from jsonText: String) -> String? {
        guard let keyRange = jsonText.range(of: "\"text\"") else { return nil }
        var idx = keyRange.upperBound
        while idx < jsonText.endIndex, jsonText[idx].isWhitespace { idx = jsonText.index(after: idx) }
        guard idx < jsonText.endIndex, jsonText[idx] == ":" else { return nil }
        idx = jsonText.index(after: idx)
        while idx < jsonText.endIndex, jsonText[idx].isWhitespace { idx = jsonText.index(after: idx) }
        guard idx < jsonText.endIndex, jsonText[idx] == "\"" else { return nil }
        idx = jsonText.index(after: idx)

        var result = ""
        var escaped = false
        while idx < jsonText.endIndex {
            let ch = jsonText[idx]
            if escaped {
                switch ch {
                case "n": result.append("\n")
                case "r": result.append("\r")
                case "t": result.append("\t")
                case "\\": result.append("\\")
                case "\"": result.append("\"")
                default: result.append(ch)
                }
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "\"" {
                return result
            } else {
                result.append(ch)
            }
            idx = jsonText.index(after: idx)
        }
        return result.isEmpty ? nil : result
    }

    private static func extractRawWordsArray(from jsonText: String) -> String? {
        guard let bracketStart = jsonText.range(of: "\"words\":[") ?? jsonText.range(of: "\"words\": [") else {
            return nil
        }
        let contentStart = jsonText[bracketStart.upperBound...]
        var depth = 1
        var inString = false
        var escaped = false
        for (offset, ch) in contentStart.enumerated() {
            if escaped { escaped = false; continue }
            if ch == "\\" { escaped = inString; continue }
            if ch == "\"" { inString.toggle(); continue }
            guard !inString else { continue }
            if ch == "[" { depth += 1 }
            else if ch == "]" {
                depth -= 1
                if depth == 0 {
                    let endIdx = contentStart.index(contentStart.startIndex, offsetBy: offset)
                    return "[" + String(contentStart[..<endIdx]) + "]"
                }
            }
        }
        return nil
    }

    private static func compactJSONFrom(lines: [String]) -> [String] {
        guard let startIdx = lines.firstIndex(where: { $0.hasPrefix("{") }),
              let endIdx = lines.lastIndex(where: { $0.hasSuffix("}") || $0.hasSuffix("]") }) else {
            return []
        }

        let jsonLines = Array(lines[startIdx...endIdx])
        let compacted = jsonLines.joined()
        return [compacted]
    }

    private static func filteredLines(from raw: String) -> [String] {
        raw.components(separatedBy: "\n")
            .map { line in
                var trimmed = line.trimmingCharacters(in: .whitespaces)
                let prefixes = ["ggml_", "[parakeet]", "main:"]
                for prefix in prefixes where trimmed.hasPrefix(prefix) {
                    if let brace = trimmed.firstIndex(of: "{") {
                        trimmed = String(trimmed[brace...])
                    } else {
                        trimmed = ""
                    }
                    break
                }
                return trimmed
            }
            .filter { !$0.isEmpty }
    }

    private static func deduplicated(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    /// parakeet-cli 0.4 can return decoder tokens (`id`, `t`, `conf`) in the
    /// `words` field. Keep the transcript usable in that case, but omit timed
    /// formatting until the CLI supplies rendered word records (`w`, `start`,
    /// `end`, `conf`).
    private static func decodeTranscriptionResponse(from data: Data) throws -> TranscriptionResponse {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let response = object as? [String: Any],
              let text = response["text"] as? String else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: [],
                debugDescription: "Expected a transcription object with a text field."
            ))
        }

        let frameSec = (response["frame_sec"] as? NSNumber)?.doubleValue
        let words: [TimedWord]
        if let rawWords = response["words"],
           JSONSerialization.isValidJSONObject(rawWords),
           let wordsData = try? JSONSerialization.data(withJSONObject: rawWords) {
            words = (try? JSONDecoder().decode([TimedWord].self, from: wordsData)) ?? []
        } else {
            words = []
        }

        return TranscriptionResponse(text: text, frame_sec: frameSec, words: words)
    }

    private static func jsonObjects(in raw: String) -> [String] {
        var objects: [String] = []
        var start: String.Index?
        var depth = 0
        var isInString = false
        var isEscaped = false

        for index in raw.indices {
            let char = raw[index]

            if start == nil {
                if char == "{" {
                    start = index
                    depth = 1
                    isInString = false
                    isEscaped = false
                }
                continue
            }

            if isEscaped {
                isEscaped = false
                continue
            }

            if char == "\\" {
                isEscaped = isInString
                continue
            }

            if char == "\"" {
                isInString.toggle()
                continue
            }

            guard !isInString else { continue }

            if char == "{" {
                depth += 1
            } else if char == "}" {
                depth -= 1
                if depth == 0, let objectStart = start {
                    objects.append(String(raw[objectStart...index]))
                    Self.startOver(
                        start: &start,
                        depth: &depth,
                        isInString: &isInString,
                        isEscaped: &isEscaped
                    )
                }
            }
        }

        return objects
    }

    private static func startOver(
        start: inout String.Index?,
        depth: inout Int,
        isInString: inout Bool,
        isEscaped: inout Bool
    ) {
        start = nil
        depth = 0
        isInString = false
        isEscaped = false
    }
}

enum TranscriberError: LocalizedError {
    case notReady(String)
    case processFailed(String)
    case cancelled
    case alreadyTranscribing

    var errorDescription: String? {
        switch self {
        case .notReady(let msg): return msg
        case .processFailed(let msg): return msg
        case .cancelled: return nil
        case .alreadyTranscribing: return "A transcription is already in progress."
        }
    }
}

enum TranscriptionPhase: Equatable {
    case idle
    case preparing
    case converting
    case transcribing
    case transcribingSection(Int, Int)
    case retryingOnCPU
    case diarizing
    case formatting
    case stopping

    var title: String {
        switch self {
        case .idle:
            return ""
        case .preparing:
            return "Preparing audio"
        case .converting:
            return "Converting audio"
        case .transcribing:
            return "Transcribing audio"
        case .transcribingSection(let current, let total):
            return "Transcribing section \(current) of \(total)"
        case .retryingOnCPU:
            return "Retrying with reduced memory"
        case .diarizing:
            return "Identifying speakers"
        case .formatting:
            return "Formatting transcript"
        case .stopping:
            return "Stopping transcription"
        }
    }
}

struct TranscriptionResult {
    let text: String
    let words: [TimedWord]
    let frameSec: Double
}

struct TimedWord: Codable, Equatable {
    let w: String
    let start: Double
    let end: Double
    let conf: Double
    let speaker: Int?

    init(
        w: String,
        start: Double,
        end: Double,
        conf: Double,
        speaker: Int? = nil
    ) {
        self.w = w
        self.start = start
        self.end = end
        self.conf = conf
        self.speaker = speaker
    }
}

struct TranscriptionResponse: Codable {
    let text: String
    let frame_sec: Double?
    let words: [TimedWord]?
}

enum OutputFormat: String, CaseIterable, Codable {
    case markdown = "Markdown"
    case rtf = "Rich Text"
    case timestamped = "Timestamped"
    case srt = "SRT"
}

extension TranscriptionResult {
    static func merging(
        _ sections: [(result: TranscriptionResult, offset: TimeInterval)]
    ) -> TranscriptionResult {
        var words: [TimedWord] = []
        for section in sections {
            let adjusted = section.result.words.map { word in
                TimedWord(
                    w: word.w,
                    start: word.start + section.offset,
                    end: word.end + section.offset,
                    conf: word.conf,
                    speaker: word.speaker
                )
            }
            let duplicatePrefixCount = overlappingPrefixCount(
                existing: words,
                incoming: adjusted
            )
            words.append(contentsOf: adjusted.dropFirst(duplicatePrefixCount))
        }

        let text: String
        if !words.isEmpty, sections.allSatisfy({ !$0.result.words.isEmpty }) {
            text = words.map(\.w).joined(separator: " ")
        } else {
            text = sections
                .map(\.result.text)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }

        return TranscriptionResult(
            text: text,
            words: words,
            frameSec: sections.first?.result.frameSec ?? 0.08
        )
    }

    func formatted(as format: OutputFormat, grouping: Double = 0.5) -> String {
        switch format {
        case .markdown:
            return text
        case .rtf:
            return text.replacingOccurrences(
                of: #"\*\*(Speaker [0-9]+:)\*\*"#,
                with: "$1",
                options: .regularExpression
            )
        case .timestamped:
            let groups = groupWords(words, grouping: grouping)
            var out = ""
            for group in groups {
                let speaker = group.first?.speaker.map { "Speaker \($0): " } ?? ""
                out += "[\(fmt(group.first!.start))-\(fmt(group.last!.end))] \(speaker)\(group.map(\.w).joined(separator: " "))\n"
            }
            return out.trimmingCharacters(in: .whitespacesAndNewlines)
        case .srt:
            let groups = subtitleGroups(words, grouping: grouping)
            var out = ""
            for (i, group) in groups.enumerated() {
                let nextStart = groups.indices.contains(i + 1)
                    ? groups[i + 1].first?.start
                    : nil
                let start = group.first!.start
                let naturalEnd = min(group.last!.end, start + 7)
                let extendedEnd = max(naturalEnd, start + 1)
                let end = nextStart.map { min(extendedEnd, max(start + 0.1, $0 - 0.001)) }
                    ?? extendedEnd
                out += "\(i + 1)\n"
                out += "\(srtTime(start)) --> \(srtTime(end))\n"
                let speaker = group.first?.speaker.map { "Speaker \($0): " } ?? ""
                out += "\(wrapSubtitle(speaker + group.map(\.w).joined(separator: " ")))\n\n"
            }
            return out.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func groupWords(_ words: [TimedWord], grouping: Double) -> [[TimedWord]] {
        let maxGap = 0.1 + grouping * 2.9
        let maxWords = max(1, Int(1 + grouping * 29))

        var groups: [[TimedWord]] = []
        var current: [TimedWord] = []

        for word in words {
            if let last = current.last {
                let gap = word.start - last.end
                let speakerChanged =
                    last.speaker != nil
                    && word.speaker != nil
                    && last.speaker != word.speaker
                if gap > maxGap || current.count >= maxWords || speakerChanged {
                    groups.append(current)
                    current = [word]
                } else {
                    current.append(word)
                }
            } else {
                current.append(word)
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    private func subtitleGroups(_ words: [TimedWord], grouping: Double) -> [[TimedWord]] {
        let maxGap = 0.1 + grouping * 2.9
        let maxWords = max(1, Int(1 + grouping * 29))
        var groups: [[TimedWord]] = []
        var current: [TimedWord] = []

        for word in words {
            guard let first = current.first, let last = current.last else {
                current = [word]
                continue
            }

            let gap = word.start - last.end
            let candidateText = (current + [word]).map(\.w).joined(separator: " ")
            let candidateDuration = max(word.end - first.start, 0.1)
            let durationCharacterLimit = max(42, Int(candidateDuration * 20))
            let speakerChanged = last.speaker != nil
                && word.speaker != nil
                && last.speaker != word.speaker
            let sentenceEnded = last.w.last.map { ".!?".contains($0) } == true
            let shouldBreak = gap > maxGap
                || current.count >= maxWords
                || speakerChanged
                || candidateDuration > 7
                || candidateText.count > 84
                || (candidateText.count > durationCharacterLimit && current.count >= 4)
                || (sentenceEnded && current.count >= 3)

            if shouldBreak {
                groups.append(current)
                current = [word]
            } else {
                current.append(word)
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    private func wrapSubtitle(_ text: String, lineLimit: Int = 42) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return "" }
        let singleLine = words.joined(separator: " ")
        guard singleLine.count > lineLimit, words.count > 1 else { return singleLine }

        let candidates = (1..<words.count).map { split -> (String, String) in
            (
                words[..<split].joined(separator: " "),
                words[split...].joined(separator: " ")
            )
        }
        let best = candidates.min { lhs, rhs in
            let lhsOverflow = max(0, lhs.0.count - lineLimit) + max(0, lhs.1.count - lineLimit)
            let rhsOverflow = max(0, rhs.0.count - lineLimit) + max(0, rhs.1.count - lineLimit)
            if lhsOverflow != rhsOverflow { return lhsOverflow < rhsOverflow }
            return abs(lhs.0.count - lhs.1.count) < abs(rhs.0.count - rhs.1.count)
        }
        guard let best else { return singleLine }
        return "\(best.0)\n\(best.1)"
    }

    private static func overlappingPrefixCount(
        existing: [TimedWord],
        incoming: [TimedWord]
    ) -> Int {
        guard let previousEnd = existing.last?.end,
              let incomingStart = incoming.first?.start,
              incomingStart <= previousEnd + 0.5 else { return 0 }

        let maximum = min(12, min(existing.count, incoming.count))
        for count in stride(from: maximum, through: 1, by: -1) {
            let suffix = existing.suffix(count).map { normalizedWord($0.w) }
            let prefix = incoming.prefix(count).map { normalizedWord($0.w) }
            if suffix.elementsEqual(prefix) { return count }
        }
        return 0
    }

    private static func normalizedWord(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }

    func speakerFormattedText(markdown: Bool) -> String {
        guard words.contains(where: { $0.speaker != nil }) else { return text }

        var paragraphs: [(speaker: Int?, words: [TimedWord])] = []
        for word in words {
            if let lastIndex = paragraphs.indices.last,
               paragraphs[lastIndex].speaker == word.speaker {
                paragraphs[lastIndex].words.append(word)
            } else {
                paragraphs.append((word.speaker, [word]))
            }
        }

        return paragraphs.map { paragraph in
            let content = paragraph.words.map(\.w).joined(separator: " ")
            guard let speaker = paragraph.speaker else { return content }
            return markdown
                ? "**Speaker \(speaker):** \(content)"
                : "Speaker \(speaker): \(content)"
        }
        .joined(separator: "\n\n")
    }

    private func fmt(_ t: Double) -> String {
        String(format: "%.2f", t)
    }

    private func srtTime(_ t: Double) -> String {
        let h = Int(t) / 3600
        let m = (Int(t) % 3600) / 60
        let s = Int(t) % 60
        let ms = Int((t - Double(Int(t))) * 1000)
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }
}
