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
}
