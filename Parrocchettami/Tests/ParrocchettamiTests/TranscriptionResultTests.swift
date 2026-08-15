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
        XCTAssertEqual(merged.words[2].conf, 0.7, accuracy: 0.001)
    }

    func testMergingOverlappedSectionsDeduplicatesSharedWords() {
        let first = TranscriptionResult(
            text: "We should meet tomorrow morning",
            words: [
                TimedWord(w: "We", start: 0, end: 0.2, conf: 0.9),
                TimedWord(w: "should", start: 0.2, end: 0.4, conf: 0.9),
                TimedWord(w: "meet", start: 0.4, end: 0.6, conf: 0.9),
                TimedWord(w: "tomorrow", start: 0.6, end: 0.9, conf: 0.9),
                TimedWord(w: "morning", start: 0.9, end: 1.2, conf: 0.9),
            ],
            frameSec: 0.08
        )
        let overlapped = TranscriptionResult(
            text: "tomorrow morning at nine",
            words: [
                TimedWord(w: "tomorrow", start: 0, end: 0.3, conf: 0.8),
                TimedWord(w: "morning", start: 0.3, end: 0.6, conf: 0.8),
                TimedWord(w: "at", start: 0.6, end: 0.8, conf: 0.8),
                TimedWord(w: "nine", start: 0.8, end: 1.1, conf: 0.8),
            ],
            frameSec: 0.08
        )

        let merged = TranscriptionResult.merging([(first, 0), (overlapped, 0.6)])

        XCTAssertEqual(merged.text, "We should meet tomorrow morning at nine")
        XCTAssertEqual(merged.words.map(\.w), ["We", "should", "meet", "tomorrow", "morning", "at", "nine"])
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

    func testSRTSplitsAtSentenceBoundaryAndWrapsLongCues() {
        let tokens = [
            "This", "sentence", "ends", "here.",
            "The", "second", "sentence", "contains", "enough", "words", "to", "wrap", "across", "two", "readable", "subtitle", "lines."
        ]
        let words = tokens.enumerated().map { index, token in
            TimedWord(
                w: token,
                start: Double(index) * 0.35,
                end: Double(index) * 0.35 + 0.3,
                conf: 0.9
            )
        }
        let result = TranscriptionResult(
            text: tokens.joined(separator: " "),
            words: words,
            frameSec: 0.08
        )

        let srt = result.formatted(as: .srt, grouping: 1)

        XCTAssertTrue(srt.contains("This sentence ends here."))
        XCTAssertTrue(srt.contains("\n\n2\n"))
        let secondCueText = srt.components(separatedBy: "\n\n")[1]
            .components(separatedBy: "\n")
            .dropFirst(2)
        XCTAssertLessThanOrEqual(secondCueText.count, 2)
        XCTAssertTrue(secondCueText.allSatisfy { $0.count <= 42 })
    }

    func testEmptyTimedFormatsAreEmpty() {
        let result = TranscriptionResult(text: "Only plain text", words: [], frameSec: 0.08)

        XCTAssertEqual(result.formatted(as: .timestamped), "")
        XCTAssertEqual(result.formatted(as: .srt), "")
    }
}
