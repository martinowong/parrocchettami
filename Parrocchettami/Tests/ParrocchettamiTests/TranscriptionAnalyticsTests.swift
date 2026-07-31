import XCTest
@testable import Parrocchettami

final class TranscriptionAnalyticsTests: XCTestCase {
    func testDailyStatsIncludeEmptyDaysAndAggregateEntries() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let endDate = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 7, day: 31, hour: 12))
        )
        let earlierDate = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 7, day: 30, hour: 9))
        )
        let laterDate = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 7, day: 30, hour: 17))
        )
        let entries = [
            entry(date: earlierDate, duration: 90, text: "one two three"),
            entry(date: laterDate, duration: 30, text: "four five")
        ]

        let stats = TranscriptionAnalytics.dailyStats(
            from: entries,
            dayCount: 3,
            endingAt: endDate,
            calendar: calendar
        )

        XCTAssertEqual(stats.count, 3)
        XCTAssertEqual(stats[0].audioDuration, 0)
        XCTAssertEqual(stats[1].audioDuration, 120)
        XCTAssertEqual(stats[1].wordCount, 5)
        XCTAssertEqual(stats[2].audioDuration, 0)
    }

    func testWordCountPrefersTimedWordsWhenAvailable() {
        let words = [
            TimedWord(w: "one", start: 0, end: 0.2, conf: 1),
            TimedWord(w: "two", start: 0.2, end: 0.4, conf: 1)
        ]
        let item = HistoryEntry(
            id: UUID(),
            fileName: "test.wav",
            text: "one two three",
            words: words,
            frameSec: 0.08,
            date: Date(),
            audioDuration: 1
        )

        XCTAssertEqual(TranscriptionAnalytics.wordCount(for: item), 2)
    }

    func testSummaryCountsOnlyActiveDaysAndTotalsThePeriod() {
        let stats = [
            DailyTranscriptionStats(day: Date(timeIntervalSince1970: 0), audioDuration: 60, wordCount: 100),
            DailyTranscriptionStats(day: Date(timeIntervalSince1970: 86_400), audioDuration: 0, wordCount: 0),
            DailyTranscriptionStats(day: Date(timeIntervalSince1970: 172_800), audioDuration: 30, wordCount: 50),
        ]

        XCTAssertEqual(
            TranscriptionAnalytics.summary(from: stats),
            TranscriptionActivitySummary(audioDuration: 90, wordCount: 150, activeDayCount: 2)
        )
    }

    func testSummaryTreatsTextOnlyDayAsActive() {
        let stats = [
            DailyTranscriptionStats(day: Date(), audioDuration: 0, wordCount: 12),
        ]

        XCTAssertTrue(stats[0].hasActivity)
        XCTAssertEqual(TranscriptionAnalytics.summary(from: stats).activeDayCount, 1)
    }

    private func entry(
        date: Date,
        duration: TimeInterval,
        text: String
    ) -> HistoryEntry {
        HistoryEntry(
            id: UUID(),
            fileName: "test.wav",
            text: text,
            words: [],
            frameSec: 0.08,
            date: date,
            audioDuration: duration
        )
    }
}
