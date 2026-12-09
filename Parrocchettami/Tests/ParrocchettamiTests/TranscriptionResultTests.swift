import XCTest
@testable import Parrocchettami

final class TranscriptionResultTests: XCTestCase {
    func testMergingSectionsOffsetsWordsAndPreservesConfidence() {
        let first = TranscriptionResult(
            text: "Hello there.",
            words: [
                TimedWord(w: "Hello", start: 0.1, end: 0.4, conf: 0.9),
                TimedWord(w: "there.", start: 0.5, end: 0.9, conf: 0.8),
            ],
            frameSec: 0.08
        )
        let second = TranscriptionResult(
            text: "General Kenobi.",
            words: [
                TimedWord(w: "General", start: 0.2, end: 0.6, conf: 0.7),
                TimedWord(w: "Kenobi.", start: 0.7, end: 1.0, conf: 0.6),
            ],
            frameSec: 0.08
        )

        let merged = TranscriptionResult.merging([
            (first, 0),
            (second, 240),
        ])

        XCTAssertEqual(merged.text, "Hello there. General Kenobi.")
        XCTAssertEqual(merged.words.count, 4)
        XCTAssertEqual(merged.words[2].start, 240.2, accuracy: 0.001)
        XCTAssertEqual(merged.words[3].end, 241, accuracy: 0.001)
        XCTAssertEqual(merged.words[2].conf ?? -1, 0.7, accuracy: 0.001)
    }

    func testMarkdownFormattingReturnsFullText() {
        let result = TranscriptionResult(
            text: "Hello from Parrocchettami.",
            words: [],
            frameSec: 0.08
        )

        XCTAssertEqual(result.formatted(as: .markdown), "Hello from Parrocchettami.")
    }

    func testTimestampedFormattingGroupsWordsByGapAndLimit() {
        let result = TranscriptionResult(
            text: "Hello world again",
            words: [
                TimedWord(w: "Hello", start: 0.0, end: 0.2, conf: 0.9),
                TimedWord(w: "world", start: 0.25, end: 0.5, conf: 0.9),
                TimedWord(w: "again", start: 2.0, end: 2.4, conf: 0.9)
            ],
            frameSec: 0.08
        )

        XCTAssertEqual(
            result.formatted(as: .timestamped, grouping: 0.1),
            """
            [0.00-0.50] Hello world
            [2.00-2.40] again
            """
        )
    }

    func testSRTFormatting() {
        let result = TranscriptionResult(
            text: "Hello world",
            words: [
                TimedWord(w: "Hello", start: 0.0, end: 0.25, conf: 0.9),
                TimedWord(w: "world", start: 0.3, end: 1.5, conf: 0.9)
            ],
            frameSec: 0.08
        )

        XCTAssertEqual(
            result.formatted(as: .srt, grouping: 0.5),
            """
            1
            00:00:00,000 --> 00:00:01,500
            Hello world
            """
        )
    }

    func testEmptyTimedFormatsAreEmpty() {
        let result = TranscriptionResult(text: "Only plain text", words: [], frameSec: 0.08)

        XCTAssertEqual(result.formatted(as: .timestamped), "")
        XCTAssertEqual(result.formatted(as: .srt), "")
    }
}
