import Foundation
import SwiftUI

struct ConfidenceIssue {
    let word: TimedWord
    let range: Range<String.Index>

    var confidenceLabel: String {
        word.conf.map { "\(Int(($0 * 100).rounded()))% confidence" } ?? "Confidence unavailable"
    }
}

enum ConfidenceReview {
    static let defaultThreshold = 0.72

    static func lowConfidenceWords(
        in words: [TimedWord],
        threshold: Double = defaultThreshold
    ) -> [TimedWord] {
        words.filter { ($0.conf ?? 1) < threshold }
    }

    static func ranges(
        in text: String,
        words: [TimedWord],
        threshold: Double = defaultThreshold
    ) -> [Range<String.Index>] {
        issues(in: text, words: words, threshold: threshold).map(\.range)
    }

    static func issues(
        in text: String,
        words: [TimedWord],
        threshold: Double = defaultThreshold
    ) -> [ConfidenceIssue] {
        var issues: [ConfidenceIssue] = []
        var searchStart = text.startIndex

        for word in words {
            let token = word.w.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty, searchStart < text.endIndex else { continue }

            let searchRange = searchStart..<text.endIndex
            guard let range = text.range(
                of: token,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: searchRange
            ) else { continue }

            if let confidence = word.conf, confidence < threshold {
                issues.append(ConfidenceIssue(word: word, range: range))
            }
            searchStart = range.upperBound
        }

        return issues
    }

    static func highlightedText(
        _ text: String,
        words: [TimedWord],
        threshold: Double = defaultThreshold
    ) -> AttributedString {
        var attributed = AttributedString(text)
        applyHighlights(to: &attributed, words: words, threshold: threshold)
        return attributed
    }

    static func applyHighlights(
        to attributed: inout AttributedString,
        words: [TimedWord],
        threshold: Double = defaultThreshold,
        currentIssueIndex: Int? = nil
    ) {
        var searchStart = attributed.startIndex
        var issueIndex = 0

        for word in words {
            let token = word.w.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty, searchStart < attributed.endIndex,
                  let range = attributed[searchStart..<attributed.endIndex].range(
                    of: token,
                    options: [.caseInsensitive, .diacriticInsensitive]
                  ) else { continue }

            if let confidence = word.conf, confidence < threshold {
                attributed[range].backgroundColor = Color.orange.opacity(
                    issueIndex == currentIssueIndex ? 0.48 : 0.22
                )
                attributed[range].foregroundColor = .primary
                issueIndex += 1
            }
            searchStart = range.upperBound
        }
    }
}
