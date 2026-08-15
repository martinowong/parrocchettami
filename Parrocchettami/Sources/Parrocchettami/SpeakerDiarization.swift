import Foundation

struct SpeakerSegment: Codable, Equatable {
    let speaker: Int
    let start: Double
    let end: Double
}

enum SpeakerCountPreference {
    static let defaultCount = 2
    static let supportedCounts = [2, 3, 4]

    static func normalized(_ count: Int) -> Int {
        supportedCounts.contains(count) ? count : defaultCount
    }
}

private struct DiarizationHelperSegment: Codable {
    let speakerID: String
    let start: Double
    let end: Double
}

private struct DiarizationHelperOutput: Codable {
    let segments: [DiarizationHelperSegment]
}

enum SpeakerDiarizationError: LocalizedError {
    case helperUnavailable
    case helperFailed(String)
    case invalidOutput

    var errorDescription: String? {
        switch self {
        case .helperUnavailable:
            return "The experimental speaker helper is not included in this build."
        case .helperFailed(let details):
            return details.isEmpty ? "The speaker helper failed." : details
        case .invalidOutput:
            return "The speaker helper returned an unreadable result."
        }
    }
}

final class SpeakerDiarizationService {
    private let processRunner: ProcessRunning
    private let helperURLProvider: () -> URL?
    private let modelsDirectoryProvider: () -> URL

    init(
        processRunner: ProcessRunning,
        helperURLProvider: @escaping () -> URL? = SpeakerDiarizationService.locateHelper,
        modelsDirectoryProvider: @escaping () -> URL = SpeakerDiarizationService.modelsDirectory
    ) {
        self.processRunner = processRunner
        self.helperURLProvider = helperURLProvider
        self.modelsDirectoryProvider = modelsDirectoryProvider
    }

    func diarize(
        audioURL: URL,
        workingDirectory: URL,
        expectedSpeakerCount: Int? = nil
    ) async throws -> [SpeakerSegment] {
        guard let helperURL = helperURLProvider() else {
            throw SpeakerDiarizationError.helperUnavailable
        }

        let outputURL = workingDirectory.appendingPathComponent("diarization.json")
        let modelsDirectory = modelsDirectoryProvider()
        try FileManager.default.createDirectory(
            at: modelsDirectory,
            withIntermediateDirectories: true
        )

        var environment = minimalSubprocessEnvironment()
        environment["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        environment["TMPDIR"] = FileManager.default.temporaryDirectory.path

        var arguments = [
            "--input", audioURL.path,
            "--model-dir", modelsDirectory.path,
            "--output", outputURL.path,
        ]
        if let expectedSpeakerCount, expectedSpeakerCount > 0 {
            arguments += ["--speakers", String(expectedSpeakerCount)]
        }

        let output = try await processRunner.run(
            executableURL: helperURL,
            arguments: arguments,
            environment: environment
        )
        guard output.terminationStatus == 0 else {
            throw SpeakerDiarizationError.helperFailed(
                output.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        guard let data = try? Data(contentsOf: outputURL),
              let decoded = try? JSONDecoder().decode(DiarizationHelperOutput.self, from: data) else {
            throw SpeakerDiarizationError.invalidOutput
        }

        var speakerNumbers: [String: Int] = [:]
        var nextSpeaker = 1
        return decoded.segments
            .filter { $0.end > $0.start && $0.start >= 0 }
            .sorted {
                if $0.start == $1.start { return $0.end < $1.end }
                return $0.start < $1.start
            }
            .map { segment in
                let number: Int
                if let existing = speakerNumbers[segment.speakerID] {
                    number = existing
                } else {
                    number = nextSpeaker
                    speakerNumbers[segment.speakerID] = number
                    nextSpeaker += 1
                }
                return SpeakerSegment(
                    speaker: number,
                    start: segment.start,
                    end: segment.end
                )
            }
    }

    private static func locateHelper() -> URL? {
        let fileManager = FileManager.default
        var candidates: [URL] = []

        if let resources = Bundle.main.resourceURL {
            candidates.append(
                resources.appendingPathComponent("bin/ParrocchettamiDiarizer")
            )
        }

        if let projectRoot = ProcessInfo.processInfo.environment["PARROCCHETTAMI_HOME"] {
            let packageRoot = URL(fileURLWithPath: projectRoot)
                .appendingPathComponent("Parrocchettami", isDirectory: true)
            candidates.append(
                packageRoot.appendingPathComponent(".build/release/ParrocchettamiDiarizer")
            )
            candidates.append(
                packageRoot.appendingPathComponent(".build/debug/ParrocchettamiDiarizer")
            )
        }

        return candidates.first {
            fileManager.isExecutableFile(atPath: $0.path)
        }
    }

    private static func modelsDirectory() -> URL {
        FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        .appendingPathComponent("Parrocchettami", isDirectory: true)
        .appendingPathComponent("diarization-models", isDirectory: true)
    }
}

extension TranscriptionResult {
    func assigningSpeakers(from segments: [SpeakerSegment]) -> TranscriptionResult {
        guard !segments.isEmpty, !words.isEmpty else { return self }

        let attributedWords = words.map { word in
            TimedWord(
                w: word.w,
                start: word.start,
                end: word.end,
                conf: word.conf,
                speaker: Self.bestSpeaker(for: word, in: segments)
            )
        }
        let attributedResult = TranscriptionResult(
            text: text,
            words: attributedWords,
            frameSec: frameSec
        )
        return TranscriptionResult(
            text: attributedResult.speakerFormattedText(markdown: true),
            words: attributedWords,
            frameSec: frameSec
        )
    }

    private static func bestSpeaker(
        for word: TimedWord,
        in segments: [SpeakerSegment]
    ) -> Int? {
        var bestSpeaker: Int?
        var bestOverlap = 0.0

        for segment in segments {
            let overlap = max(0, min(word.end, segment.end) - max(word.start, segment.start))
            if overlap > bestOverlap {
                bestOverlap = overlap
                bestSpeaker = segment.speaker
            }
        }
        if bestSpeaker != nil {
            return bestSpeaker
        }

        // Word boundaries and diarization frames do not always meet exactly.
        // Assign a nearby segment only within a small tolerance.
        let midpoint = (word.start + word.end) / 2
        let nearest = segments.min {
            Self.distance(from: midpoint, to: $0) < Self.distance(from: midpoint, to: $1)
        }
        guard let nearest,
              Self.distance(from: midpoint, to: nearest) <= 0.35 else {
            return nil
        }
        return nearest.speaker
    }

    private static func distance(from time: Double, to segment: SpeakerSegment) -> Double {
        if time < segment.start { return segment.start - time }
        if time > segment.end { return time - segment.end }
        return 0
    }
}
