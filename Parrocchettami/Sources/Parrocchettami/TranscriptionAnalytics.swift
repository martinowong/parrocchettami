import Foundation

struct DailyTranscriptionStats: Identifiable, Equatable {
    let day: Date
    let audioDuration: TimeInterval
    let wordCount: Int

    var id: Date { day }
    var minutes: Double { audioDuration / 60 }
    var hasActivity: Bool { audioDuration > 0 || wordCount > 0 }
}

struct TranscriptionActivitySummary: Equatable {
    let audioDuration: TimeInterval
    let wordCount: Int
    let activeDayCount: Int
}

enum TranscriptionAnalytics {
    static func dailyStats(
        from entries: [HistoryEntry],
        dayCount: Int = 7,
        endingAt endDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [DailyTranscriptionStats] {
        guard dayCount > 0 else { return [] }

        let endDay = calendar.startOfDay(for: endDate)
        let days = (0..<dayCount).compactMap {
            calendar.date(byAdding: .day, value: $0 - (dayCount - 1), to: endDay)
        }

        return days.map { day in
            let matchingEntries = entries.filter { calendar.isDate($0.date, inSameDayAs: day) }
            return DailyTranscriptionStats(
                day: day,
                audioDuration: matchingEntries.compactMap(\.audioDuration).reduce(0, +),
                wordCount: matchingEntries.reduce(0) { total, entry in
                    total + wordCount(for: entry)
                }
            )
        }
    }

    static func wordCount(for entry: HistoryEntry) -> Int {
        if !entry.words.isEmpty {
            return entry.words.count
        }
        return entry.text.split(whereSeparator: \.isWhitespace).count
    }

    static func summary(from stats: [DailyTranscriptionStats]) -> TranscriptionActivitySummary {
        TranscriptionActivitySummary(
            audioDuration: stats.reduce(0) { $0 + $1.audioDuration },
            wordCount: stats.reduce(0) { $0 + $1.wordCount },
            activeDayCount: stats.filter(\.hasActivity).count
        )
    }
}
