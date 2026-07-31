import Foundation
import SwiftUI

enum TranscriptSearchDirection {
    case previous
    case next
}

struct TranscriptSearchNavigation: Equatable {
    private(set) var matchCount = 0
    private(set) var currentIndex: Int?

    var positionLabel: String {
        guard let currentIndex, matchCount > 0 else { return "No matches" }
        return "\(currentIndex + 1) of \(matchCount)"
    }

    mutating func updateMatchCount(_ newCount: Int) {
        matchCount = max(0, newCount)
        guard matchCount > 0 else {
            currentIndex = nil
            return
        }
        currentIndex = min(currentIndex ?? 0, matchCount - 1)
    }

    mutating func move(_ direction: TranscriptSearchDirection) {
        guard matchCount > 0 else {
            currentIndex = nil
            return
        }
        let index = currentIndex ?? 0
        switch direction {
        case .previous:
            currentIndex = (index - 1 + matchCount) % matchCount
        case .next:
            currentIndex = (index + 1) % matchCount
        }
    }
}

enum TranscriptSearch {
    static func normalizedQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matchCount(in text: String, query: String) -> Int {
        matchRanges(in: text, query: query).count
    }

    static func matchRanges(in text: String, query: String) -> [Range<String.Index>] {
        let query = normalizedQuery(query)
        guard !query.isEmpty else { return [] }

        var ranges: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(
                of: query,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: searchStart..<text.endIndex
              ) {
            ranges.append(range)
            searchStart = range.upperBound
        }

        return ranges
    }

    static func highlightedText(
        _ text: String,
        query: String,
        currentMatchIndex: Int? = nil
    ) -> AttributedString {
        var attributed = AttributedString(text)
        applyHighlights(
            to: &attributed,
            query: query,
            currentMatchIndex: currentMatchIndex
        )
        return attributed
    }

    static func applyHighlights(
        to attributed: inout AttributedString,
        query: String,
        currentMatchIndex: Int? = nil
    ) {
        let query = normalizedQuery(query)
        guard !query.isEmpty else { return }

        var searchStart = attributed.startIndex
        var matchIndex = 0
        while searchStart < attributed.endIndex,
              let range = attributed[searchStart..<attributed.endIndex].range(
                of: query,
                options: [.caseInsensitive, .diacriticInsensitive]
              ) {
            attributed[range].backgroundColor = Color.accentColor.opacity(
                matchIndex == currentMatchIndex ? 0.42 : 0.20
            )
            attributed[range].foregroundColor = .primary
            searchStart = range.upperBound
            matchIndex += 1
        }
    }
}
