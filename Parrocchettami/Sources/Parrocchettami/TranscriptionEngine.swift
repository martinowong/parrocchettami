import Foundation
import FluidAudioBridge

extension ProcessInfo {
    var machineHardwareIsAppleSilicon: Bool {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }
}

enum TranscriptionEngine: String, CaseIterable {
    case gguf, fluid, cohere

    var title: String {
        switch self {
        case .gguf: "Parakeet · GGUF"
        case .fluid: "FluidAudio · Core ML"
        case .cohere: "Cohere Nano · Metal"
        }
    }

    var detail: String {
        switch self {
        case .gguf: "The regular Parakeet engine, with word confidence and a CPU fallback."
        case .fluid: "Uses the Parakeet model shared with other FluidAudio apps. Language is detected automatically."
        case .cohere: "Transcribes verbatim in 14 languages. Includes word timestamps, but not word confidence."
        }
    }

    func language(for code: String) -> TranscriptionLanguage {
        languages.first { $0.code == code } ?? .auto
    }

    var languages: [TranscriptionLanguage] {
        switch self {
        case .gguf: return TranscriptionLanguage.supported
        case .fluid: return [.auto]
        case .cohere:
            return Self.cohereLanguages
        }
    }

    private static let cohereLanguages: [TranscriptionLanguage] = {
        let codes = ["en", "it", "ar", "zh", "nl", "fr", "de", "el", "ja", "ko", "pl", "pt", "es", "vi"]
        return [.auto] + codes.map {
            TranscriptionLanguage(code: $0, name: Locale.current.localizedString(forLanguageCode: $0) ?? $0)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }()

    static var installedCohereDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Parrocchettami/models/cohere-nano", isDirectory: true)
    }

    static var cohereDirectory: URL {
        let fm = FileManager.default
        let shared = fm.homeDirectoryForCurrentUser.appendingPathComponent(".cache/cohere-metal/nano")
        if hasCohereModel(shared) { return shared }
        if let root = ProcessInfo.processInfo.environment["PARROCCHETTAMI_HOME"] {
            let local = URL(fileURLWithPath: root).appendingPathComponent("models/cohere-nano")
            if hasCohereModel(local) { return local }
        }
        return installedCohereDirectory
    }

    static func hasCohereModel(_ url: URL) -> Bool {
        ["weights.bin","alignment.json","index.json","vocab.json"].allSatisfy {
            ((try? url.appendingPathComponent($0).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 0
        }
    }

    func runSection(cli: URL, model: String, audio: URL, language: String, runner: ProcessRunner) async throws -> TranscriptionResult {
        guard languages.contains(where: { $0.code == language }) else {
            throw TranscriberError.processFailed("This engine does not support the selected language. Choose Auto-detect or change engines in Settings.")
        }
        var env = minimalSubprocessEnvironment()
        let args: [String]
        switch self {
        case .gguf: preconditionFailure("GGUF uses the CPU-retry path")
        case .fluid: args = ["--input", audio.path, "--model-dir", model]
        case .cohere:
            env["COHERE_METAL_DIR"] = model
            args = ["transcribe", "--language", language.isEmpty ? "auto" : language, "--timestamps", "--verbatim", audio.path]
        }
        let output = try await runner.run(executableURL: cli, arguments: args, environment: env)
        guard output.terminationStatus == 0 else {
            throw TranscriberError.processFailed("\(title) could not finish this section.\n\(output.stderrText.suffix(700))")
        }
        if self == .cohere { return try CohereTranscript.decode(output.stdoutData) }
        let sections = try JSONDecoder().decode([FluidSectionResult].self, from: output.stdoutData)
        guard sections.count == 1, let section = sections.first else { throw TranscriberError.processFailed("Incomplete FluidAudio result.") }
        return TranscriptionResult(text: section.text, words: section.words.map {
            TimedWord(w: $0.w, start: $0.start, end: $0.end, conf: $0.conf)
        }, frameSec: 0.08)
    }
}

private struct CohereTranscript: Decodable {
    struct Word: Decodable { let text: String; let start, end: Double }
    let text: String
    let words: [Word]
    let alignment_error: String?
    static func decode(_ data: Data) throws -> TranscriptionResult {
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.alignment_error == nil, result.text.isEmpty || !result.words.isEmpty,
              result.words.allSatisfy({ $0.start >= 0 && $0.end >= $0.start }) else {
            throw TranscriberError.processFailed("Cohere could not align the transcript to the audio.")
        }
        return TranscriptionResult(text: result.text, words: result.words.map {
            TimedWord(w: $0.text, start: $0.start, end: $0.end, conf: nil)
        }, frameSec: 0.01)
    }
}
