import Foundation

public enum FluidModelCache {
    public static let folderName = "parakeet-tdt-0.6b-v3-coreml"
    public static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FluidAudio/Models/\(folderName)", isDirectory: true)
    }

    public static func jointName(in directory: URL) -> String {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("JointDecision.mlmodelc").path)
            ? "JointDecision.mlmodelc" : "JointDecisionv3.mlmodelc"
    }

    public static func vocabularyName(in directory: URL) -> String {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("parakeet_v3_vocab.json").path)
            ? "parakeet_v3_vocab.json" : "parakeet_vocab.json"
    }

    public static func requiredNames(in directory: URL) -> [String] {
        ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc",
         jointName(in: directory), vocabularyName(in: directory)]
    }

    public static func missingNames(in directory: URL) -> [String] {
        requiredNames(in: directory).filter {
            !FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
    }

    /// Never replaces a file another app may be using, including one installed during a download.
    public static func publishMissing(from staging: URL, to destination: URL, names: [String]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for name in names {
            let target = destination.appendingPathComponent(name)
            guard !fm.fileExists(atPath: target.path) else { continue }
            do {
                try fm.moveItem(at: staging.appendingPathComponent(name), to: target)
            } catch {
                guard fm.fileExists(atPath: target.path) else { throw error }
            }
        }
    }
}

public struct FluidSectionRequest: Codable, Sendable {
    public let path: String
    public let offset: Double
    public let duration: Double
    public init(path: String, offset: Double, duration: Double) {
        self.path = path; self.offset = offset; self.duration = duration
    }
}

public struct FluidWord: Codable, Sendable {
    public let w: String
    public let start: Double
    public let end: Double
    public let conf: Double
    public init(w: String, start: Double, end: Double, conf: Double) {
        self.w = w; self.start = start; self.end = end; self.conf = conf
    }
}

public struct FluidToken: Sendable {
    public let text: String
    public let start: Double
    public let end: Double
    public let confidence: Double
    public init(text: String, start: Double, end: Double, confidence: Double) {
        self.text = text; self.start = start; self.end = end; self.confidence = confidence
    }
}

public enum FluidWordAlignment {
    /// SentencePiece boundaries define words. Confidence is the mean of each word's token scores.
    public static func words(from tokens: [FluidToken], duration: Double) -> [FluidWord] {
        var result: [FluidWord] = []
        var text = ""
        var start = 0.0
        var end = 0.0
        var confidences: [Double] = []
        func flush() {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            result.append(FluidWord(w: trimmed, start: start, end: max(start, end),
                conf: confidences.reduce(0, +) / Double(max(1, confidences.count))))
        }
        for token in tokens {
            guard token.start.isFinite, token.end.isFinite, token.confidence.isFinite,
                  !token.text.isEmpty, !["<blank>", "<pad>", "<unk>"].contains(token.text) else { continue }
            let piece = token.text.replacingOccurrences(of: "▁", with: " ")
            if piece.first?.isWhitespace == true, !text.isEmpty {
                flush(); text = ""; confidences = []
            }
            if text.isEmpty { start = min(max(0, token.start), duration) }
            text += piece
            end = min(max(start, token.end), duration)
            confidences.append(min(max(token.confidence, 0), 1))
        }
        flush()
        return result
    }
}

public struct FluidSectionResult: Codable, Sendable {
    public let text: String
    public let words: [FluidWord]
    public let offset: Double
    public init(text: String, words: [FluidWord], offset: Double) {
        self.text = text; self.words = words; self.offset = offset
    }
}

public struct FluidProgress: Codable, Sendable {
    public let progress: Double
    public let section: Int
    public let total: Int
    public init(progress: Double, section: Int = 0, total: Int = 0) {
        self.progress = progress; self.section = section; self.total = total
    }
}
