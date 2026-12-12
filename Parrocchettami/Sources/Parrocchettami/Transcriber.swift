import Foundation
import AVFoundation
import FluidAudioBridge

class Transcriber: ObservableObject {
    @Published var cliReady = false
    @Published var isTranscribing = false
    @Published var transcriptionPhase: TranscriptionPhase = .idle
    @Published var transcriptionProgress: Double?
    @Published var cliError: String?
    @Published var debugLog: String = ""
    @Published var parakeetVersion: String = "Unknown"

    private let defaults: UserDefaults
    @Published private(set) var betaEnabled: Bool
    @Published private(set) var engine: TranscriptionEngine
    @Published var batchActive = false
    @Published var recordingActive = false
    var engineLocked: Bool { isInstalling || isTranscribing || batchActive || recordingActive }
    @Published private(set) var isInstalling = false
    private let setupRunner = ProcessRunner()
    let helperDirectory: URL?
    init(helperDirectory: URL? = Bundle.main.resourceURL?.appendingPathComponent("bin"), defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let enabled = defaults.bool(forKey: "betaTranscriptionEngines")
        betaEnabled = enabled
        engine = enabled ? TranscriptionEngine(rawValue: defaults.string(forKey: "speechEngine") ?? "") ?? .gguf : .gguf
        self.helperDirectory = helperDirectory
    }
    @MainActor func installSelectedModel() async {
        guard betaEnabled, !engineLocked, engine != .gguf, let helperDirectory else { return }
        isInstalling = true
        defer { isInstalling = false }
        setupRunner.beginCancellationScope()
        defer { setupRunner.endCancellationScope() }
        do {
            let fluid = engine == .fluid
            let executable = fluid ? helperDirectory.appendingPathComponent("ParrocchettamiFluidTranscriber") : URL(fileURLWithPath: "/bin/bash")
            let args = fluid ? ["--download", "--model-dir", FluidModelCache.directory.path] : [helperDirectory.appendingPathComponent("setup-cohere.sh").path, TranscriptionEngine.installedCohereDirectory.path]
            let output = try await setupRunner.run(executableURL: executable, arguments: args)
            guard output.terminationStatus == 0 else { throw TranscriberError.notReady(String(output.stderrText.suffix(600))) }
            await locateCLI()
        } catch { cliError = "Model setup did not finish. " + error.localizedDescription }
    }
    @MainActor private var validationID = UUID()

    @MainActor func setBetaEnabled(_ enabled: Bool) async {
        guard betaEnabled != enabled, !engineLocked else { return }
        betaEnabled = enabled
        defaults.set(enabled, forKey: "betaTranscriptionEngines")
        if !enabled { await selectEngine(.gguf) }
    }

    @MainActor func selectEngine(_ value: TranscriptionEngine) async {
        guard !engineLocked else { return }
        guard betaEnabled || value == .gguf else { return }
        engine = value
        defaults.set(value.rawValue, forKey: "speechEngine")
        await locateCLI()
    }

    private var cliPath: String?
    private var modelPath: String?
    private let processRunner = ProcessRunner()
    private let cancelLock = NSLock()
    private var pendingCancel = false

    func cancel() {
        guard isTranscribing else { return }
        cancelLock.withLock { pendingCancel = true }
        processRunner.cancel()
        transcriptionPhase = .stopping
        transcriptionProgress = nil
    }

    @MainActor
    func locateCLI() async {
        guard !isTranscribing else { return }
        let id = UUID()
        validationID = id
        cliReady = false
        cliError = nil
        cliPath = nil
        modelPath = nil
        parakeetVersion = engine.title
        if engine != .gguf {
            let name = engine == .fluid ? "ParrocchettamiFluidTranscriber" : "cohere-metal"
            let helper = helperDirectory?.appendingPathComponent(name)
            guard let helper, FileManager.default.isExecutableFile(atPath: helper.path) else {
                cliError = "This app is missing the selected engine helper. Switch back to Parakeet or reinstall the app."
                return
            }
            let directory: URL
            if engine == .fluid {
                directory = FluidModelCache.directory
                guard FluidModelCache.missingNames(in: directory).isEmpty else {
                    cliError = "Shared FluidAudio model missing. Open Settings to download it or choose another engine."
                    return
                }
                do {
                    let check = try await ProcessRunner().run(executableURL: helper, arguments: ["--validate", "--model-dir", directory.path])
                    guard validationID == id else { return }
                    guard check.terminationStatus == 0 else { throw TranscriberError.notReady(check.stderrText) }
                } catch {
                    guard validationID == id else { return }
                    cliError = "FluidAudio could not load its shared model. " + error.localizedDescription
                    return
                }
            } else {
                guard #available(macOS 26, *), ProcessInfo.processInfo.machineHardwareIsAppleSilicon else {
                    cliError = "This experimental Metal backend requires an Apple Silicon Mac with macOS 26 or newer. Choose another engine in Settings."
                    return
                }
                directory = TranscriptionEngine.cohereDirectory
                guard TranscriptionEngine.hasCohereModel(directory) else {
                    cliError = "Cohere needs its own speech model. Open Settings to download it or choose another engine."
                    return
                }
            }
            cliPath = helper.path
            modelPath = directory.path
            debugLog = "\(engine.title)\n\(directory.path)"
            cliReady = true
            return
        }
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
        let engineVersion = await Self.readParakeetVersion(atPath: cliPath!)
        guard validationID == id else { return }
        parakeetVersion = engineVersion
        log += "Version: \(engineVersion)\n"

        let modelCandidates = modelSearchPaths()
        log += "\nLooking for model:\n"
        for path in modelCandidates {
            let exists = FileManager.default.fileExists(atPath: path)
            let isValid = await Task.detached { exists && self.modelCandidateIsValid(atPath: path) }.value
            guard validationID == id else { return }
            let status = exists
                ? (isValid ? "FOUND" : "FOUND but checksum failed")
                : "not found"
            log += "  \(path) → \(status)\n"
            if isValid {
                modelPath = path
                break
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
    }

    @MainActor
    func transcribe(fileURL: URL, language: String = "") async throws -> TranscriptionResult {
        guard !isTranscribing else { throw TranscriberError.alreadyTranscribing }
        guard cliReady, let cli = cliPath, let model = modelPath else {
            throw TranscriberError.notReady(cliError ?? "The engine is not ready yet.")
        }
        processRunner.beginCancellationScope()
        isTranscribing = true
        transcriptionPhase = .preparing
        transcriptionProgress = nil
        defer {
            processRunner.endCancellationScope()
            cancelLock.withLock { pendingCancel = false }
            isTranscribing = false
            transcriptionPhase = .idle
            transcriptionProgress = nil
        }
        return try await perform(fileURL: fileURL, language: language, engine: engine, cli: cli, model: model)
    }

    private func perform(fileURL: URL, language: String, engine: TranscriptionEngine, cli: String, model: String) async throws -> TranscriptionResult {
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

        let tempFile = tempDir.appendingPathComponent("source").appendingPathExtension(fileURL.pathExtension)
        do {
            try FileManager.default.copyItem(at: fileURL, to: tempFile)
        } catch {
            await logError("Failed to copy file to temp: \(error.localizedDescription)")
            throw TranscriberError.processFailed("Cannot copy audio file: \(error.localizedDescription)")
        }

        let wavFile = tempDir.appendingPathComponent(UUID().uuidString + ".wav")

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

                if engine != .gguf {
                    let result = try await engine.runSection(cli: URL(fileURLWithPath: cli), model: model, audio: chunk.url, language: language, runner: processRunner)
                    completedSections.append((result, chunk.startTime))
                    completedSectionDuration += chunk.duration
                    continue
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

            await MainActor.run {
                transcriptionPhase = .formatting
                transcriptionProgress = 1
            }
            let result = TranscriptionResult.merging(completedSections)
            let fallbackNote = cpuFallbackCount == 0
                ? ""
                : "\n\(cpuFallbackCount) section(s) used the CPU fallback after Metal ran out of memory.\n"
            let finalDebugLog = "\(logMsg)\(fallbackNote)\n\(sectionLogs.joined(separator: "\n\n"))"
            await MainActor.run {
                debugLog = finalDebugLog
            }
            if cancelLock.withLock({ pendingCancel }) { throw TranscriberError.cancelled }
            return result
        } catch ProcessRunnerError.cancelled {
            throw TranscriberError.cancelled
        } catch let error as TranscriberError {
            throw error
        } catch {
            throw TranscriberError.processFailed("Cannot run \(engine.title): \(error.localizedDescription)")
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
        let runner = ProcessRunner()
        do {
            let output = try await runner.run(
                executableURL: URL(fileURLWithPath: path),
                arguments: ["--version"]
            )
            guard output.terminationStatus == 0 else { return "Unknown" }
            let text = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return "Unknown" }
            return text.components(separatedBy: .newlines).first ?? text
        } catch {
            return "Unknown"
        }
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
        let sanitized = sanitizeJSONOutput(output.stdoutText)

        let candidates = jsonObjects(in: sanitized)

        let detail = """
        Exit code: \(output.terminationStatus)
        JSON candidates found: \(candidates.count)
        Standard output: \(output.stdoutData.count) bytes
        Diagnostics: \(output.stderrData.count) bytes
        """

        if output.terminationStatus != 0 {
            throw TranscriberError.processFailed(detail)
        }

        var lastJSONError: Error?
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
                "JSON parse failed: \(lastJSONError.localizedDescription)\n\(detail)")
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
    case stopping
    case retryingOnCPU
    case formatting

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
        case .stopping: return "Stopping…"
        case .retryingOnCPU:
            return "Retrying with reduced memory"
        case .formatting:
            return "Formatting transcript"
        }
    }
}

struct TranscriptionResult {
    let text: String
    let words: [TimedWord]
    let frameSec: Double
}

struct TimedWord: Codable {
    let w: String
    let start: Double
    let end: Double
    let conf: Double?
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

    var fileExtension: String {
        switch self {
        case .markdown: "md"
        case .rtf: "rtf"
        case .timestamped: "txt"
        case .srt: "srt"
        }
    }

    static func exportBase(for title: String) -> String {
        let cleaned = title
            .replacingOccurrences(of: "[/\\\\:\\p{C}]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".-")))
        guard !cleaned.isEmpty else { return "transcription" }
        let url = URL(fileURLWithPath: cleaned)
        return AudioFileType.supports(url) ? url.deletingPathExtension().lastPathComponent : cleaned
    }

    func exportName(for title: String) -> String {
        let base = Self.exportBase(for: title)
        let suffix = "." + fileExtension
        return base.lowercased().hasSuffix(suffix) ? base : base + suffix
    }
}

extension TranscriptionResult {
    static func merging(
        _ sections: [(result: TranscriptionResult, offset: TimeInterval)]
    ) -> TranscriptionResult {
        let text = sections
            .map(\.result.text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let words = sections.flatMap { section in
            section.result.words.map { word in
                TimedWord(
                    w: word.w,
                    start: word.start + section.offset,
                    end: word.end + section.offset,
                    conf: word.conf
                )
            }
        }

        return TranscriptionResult(
            text: text,
            words: words,
            frameSec: sections.first?.result.frameSec ?? 0.08
        )
    }

    func formatted(as format: OutputFormat, grouping: Double = 0.5) -> String {
        switch format {
        case .markdown, .rtf:
            return text
        case .timestamped:
            let groups = groupWords(words, grouping: grouping)
            var out = ""
            for group in groups {
                out += "[\(fmt(group.first!.start))-\(fmt(group.last!.end))] \(group.map(\.w).joined(separator: " "))\n"
            }
            return out.trimmingCharacters(in: .whitespacesAndNewlines)
        case .srt:
            let groups = groupWords(words, grouping: grouping)
            var out = ""
            for (i, group) in groups.enumerated() {
                out += "\(i + 1)\n"
                out += "\(srtTime(group.first!.start)) --> \(srtTime(group.last!.end))\n"
                out += "\(group.map(\.w).joined(separator: " "))\n\n"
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
                if gap > maxGap || current.count >= maxWords {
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
