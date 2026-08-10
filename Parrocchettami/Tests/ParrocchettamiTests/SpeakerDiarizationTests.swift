import XCTest
@testable import Parrocchettami

final class SpeakerDiarizationTests: XCTestCase {
    func testAssigningSpeakersUsesLargestWordOverlap() {
        let result = TranscriptionResult(
            text: "Hello there friend",
            words: [
                TimedWord(w: "Hello", start: 0.0, end: 0.4, conf: 0.9),
                TimedWord(w: "there", start: 0.4, end: 0.8, conf: 0.9),
                TimedWord(w: "friend", start: 0.8, end: 1.2, conf: 0.9),
            ],
            frameSec: 0.08
        )

        let attributed = result.assigningSpeakers(from: [
            SpeakerSegment(speaker: 1, start: 0, end: 0.55),
            SpeakerSegment(speaker: 2, start: 0.55, end: 1.3),
        ])

        XCTAssertEqual(attributed.words.map(\.speaker), [1, 2, 2])
    }

    func testAssigningSpeakersUsesSmallBoundaryTolerance() {
        let result = TranscriptionResult(
            text: "Hello",
            words: [
                TimedWord(w: "Hello", start: 1.02, end: 1.12, conf: 0.9),
            ],
            frameSec: 0.08
        )

        let attributed = result.assigningSpeakers(from: [
            SpeakerSegment(speaker: 3, start: 0.2, end: 1.0),
        ])

        XCTAssertEqual(attributed.words.first?.speaker, 3)
    }

    func testDiarizedMarkdownCreatesSpeakerParagraphs() {
        let rawResult = TranscriptionResult(
            text: "Hello there General Kenobi",
            words: [
                TimedWord(w: "Hello", start: 0, end: 0.2, conf: 0.9),
                TimedWord(w: "there", start: 0.2, end: 0.4, conf: 0.9),
                TimedWord(w: "General", start: 0.5, end: 0.8, conf: 0.9),
                TimedWord(w: "Kenobi", start: 0.8, end: 1.1, conf: 0.9),
            ],
            frameSec: 0.08
        )
        let result = rawResult.assigningSpeakers(from: [
            SpeakerSegment(speaker: 1, start: 0, end: 0.4),
            SpeakerSegment(speaker: 2, start: 0.5, end: 1.1),
        ])

        XCTAssertEqual(
            result.formatted(as: .markdown),
            """
            **Speaker 1:** Hello there

            **Speaker 2:** General Kenobi
            """
        )
        XCTAssertEqual(
            result.formatted(as: .rtf),
            """
            Speaker 1: Hello there

            Speaker 2: General Kenobi
            """
        )
    }

    func testTimestampedGroupsSplitWhenSpeakerChanges() {
        let result = TranscriptionResult(
            text: "Hello there",
            words: [
                TimedWord(w: "Hello", start: 0, end: 0.3, conf: 0.9, speaker: 1),
                TimedWord(w: "there", start: 0.31, end: 0.6, conf: 0.9, speaker: 2),
            ],
            frameSec: 0.08
        )

        XCTAssertEqual(
            result.formatted(as: .timestamped, grouping: 1),
            """
            [0.00-0.30] Speaker 1: Hello
            [0.31-0.60] Speaker 2: there
            """
        )
    }

    func testSelectedTextCanBeReassignedAndSplitsSpeakerParagraphs() {
        let words = [
            TimedWord(w: "Hello", start: 0, end: 0.2, conf: 0.9, speaker: 1),
            TimedWord(w: "there", start: 0.2, end: 0.4, conf: 0.9, speaker: 1),
            TimedWord(w: "friend", start: 0.4, end: 0.7, conf: 0.9, speaker: 1),
        ]
        let text = "**Speaker 1:** Hello there friend"
        let selection = (text as NSString).range(of: "there")

        let assignment = SpeakerAssignmentEditing.assigning(
            speaker: 2,
            to: selection,
            in: text,
            words: words,
            fallback: text,
            markdown: true
        )

        XCTAssertEqual(assignment?.replacementWords.map(\.speaker), [1, 2, 1])
        XCTAssertEqual(
            assignment?.replacementText,
            "**Speaker 1:** Hello\n\n**Speaker 2:** there\n\n**Speaker 1:** friend"
        )
        let replacementText = assignment!.replacementText as NSString
        XCTAssertEqual(
            replacementText.substring(with: assignment!.replacementSelection),
            "there"
        )
    }

    func testSpeakerLabelTextIsNotMistakenForSpokenWord() {
        let words = [
            TimedWord(w: "Speaker", start: 0, end: 0.2, conf: 0.9, speaker: 1),
            TimedWord(w: "one", start: 0.2, end: 0.4, conf: 0.9, speaker: 1),
        ]
        let text = "**Speaker 1:** Speaker one"
        let spokenWordRange = (text as NSString).range(of: "Speaker", options: [], range: NSRange(location: 15, length: 11))

        let assignment = SpeakerAssignmentEditing.assigning(
            speaker: 2,
            to: spokenWordRange,
            in: text,
            words: words,
            fallback: text,
            markdown: true
        )

        XCTAssertEqual(assignment?.replacementWords.map(\.speaker), [2, 1])
    }

    func testSelectingOnlySpeakerLabelDoesNotChangeWords() {
        let words = [TimedWord(w: "Hello", start: 0, end: 0.2, conf: 0.9, speaker: 1)]
        let text = "**Speaker 1:** Hello"

        XCTAssertNil(
            SpeakerAssignmentEditing.assigning(
                speaker: 2,
                to: (text as NSString).range(of: "Speaker 1"),
                in: text,
                words: words,
                fallback: text,
                markdown: true
            )
        )
    }

    func testShortWordIsNotMatchedInsideAnotherWord() {
        let words = [
            TimedWord(w: "he", start: 0, end: 0.2, conf: 0.9, speaker: 1),
            TimedWord(w: "the", start: 0.2, end: 0.4, conf: 0.9, speaker: 1),
        ]
        let text = "**Speaker 1:** he the"
        let selection = (text as NSString).range(of: "the")

        let assignment = SpeakerAssignmentEditing.assigning(
            speaker: 2,
            to: selection,
            in: text,
            words: words,
            fallback: text,
            markdown: true
        )

        XCTAssertEqual(assignment?.replacementWords.map(\.speaker), [1, 2])
    }

    func testSpeakerAssignmentDoesNotOverwriteManualTextCorrections() {
        let originalText = "Hello there"
        let editedText = "Hello Martin"
        let words = [
            TimedWord(w: "Hello", start: 0, end: 0.2, conf: 0.9),
            TimedWord(w: "there", start: 0.2, end: 0.4, conf: 0.9),
        ]

        XCTAssertNil(
            SpeakerAssignmentEditing.assigning(
                speaker: 1,
                to: (editedText as NSString).range(of: "Hello"),
                in: editedText,
                words: words,
                fallback: originalText,
                markdown: true
            )
        )
    }

    func testLegacyAutomaticSpeakerCountNormalizesToTwo() {
        XCTAssertEqual(SpeakerCountPreference.normalized(0), 2)
        XCTAssertEqual(SpeakerCountPreference.normalized(2), 2)
        XCTAssertEqual(SpeakerCountPreference.normalized(3), 3)
        XCTAssertEqual(SpeakerCountPreference.normalized(4), 4)
        XCTAssertEqual(SpeakerCountPreference.normalized(5), 2)
    }

    func testDiarizationPassesKnownSpeakerCountToHelper() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let runner = MockDiarizationProcessRunner()
        let service = SpeakerDiarizationService(
            processRunner: runner,
            helperURLProvider: { URL(fileURLWithPath: "/test/ParrocchettamiDiarizer") },
            modelsDirectoryProvider: { temporaryDirectory.appendingPathComponent("models") }
        )

        _ = try await service.diarize(
            audioURL: temporaryDirectory.appendingPathComponent("meeting.wav"),
            workingDirectory: temporaryDirectory,
            expectedSpeakerCount: 2
        )

        XCTAssertEqual(runner.arguments.suffix(2), ["--speakers", "2"])
    }

    func testAutomaticDiarizationDoesNotConstrainSpeakerCount() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let runner = MockDiarizationProcessRunner()
        let service = SpeakerDiarizationService(
            processRunner: runner,
            helperURLProvider: { URL(fileURLWithPath: "/test/ParrocchettamiDiarizer") },
            modelsDirectoryProvider: { temporaryDirectory.appendingPathComponent("models") }
        )

        _ = try await service.diarize(
            audioURL: temporaryDirectory.appendingPathComponent("meeting.wav"),
            workingDirectory: temporaryDirectory
        )

        XCTAssertFalse(runner.arguments.contains("--speakers"))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("parrocchettami-diarization-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

private final class MockDiarizationProcessRunner: ProcessRunning {
    private(set) var arguments: [String] = []

    func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]
    ) async throws -> ProcessOutput {
        self.arguments = arguments

        guard let outputIndex = arguments.firstIndex(of: "--output"),
              arguments.indices.contains(outputIndex + 1) else {
            XCTFail("Diarizer helper did not receive an output path")
            return ProcessOutput(terminationStatus: 1, data: Data())
        }

        let outputURL = URL(fileURLWithPath: arguments[outputIndex + 1])
        let result = Data(#"{"segments":[{"speakerID":"S1","start":0,"end":1}]}"#.utf8)
        try result.write(to: outputURL)
        return ProcessOutput(terminationStatus: 0, data: Data())
    }
}
