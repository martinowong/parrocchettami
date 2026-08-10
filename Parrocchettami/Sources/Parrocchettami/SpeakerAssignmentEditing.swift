import Foundation

struct SpeakerTextAssignment: Equatable {
    let previousText: String
    let replacementText: String
    let previousSelection: NSRange
    let replacementSelection: NSRange
    let previousWords: [TimedWord]
    let replacementWords: [TimedWord]
}

enum SpeakerAssignmentEditing {
    static func canonicalText(
        words: [TimedWord],
        fallback: String,
        markdown: Bool
    ) -> String {
        guard words.contains(where: { $0.speaker != nil }) else { return fallback }
        return TranscriptionResult(text: fallback, words: words, frameSec: 0.08)
            .speakerFormattedText(markdown: markdown)
    }

    static func selectedWordIndices(
        in text: String,
        selection: NSRange,
        words: [TimedWord]
    ) -> [Int] {
        guard selection.location != NSNotFound, selection.length > 0 else { return [] }
        return wordRanges(in: text, words: words).enumerated().compactMap { index, range in
            guard range.location != NSNotFound else { return nil }
            return NSIntersectionRange(range, selection).length > 0 ? index : nil
        }
    }

    static func assigning(
        speaker: Int?,
        to selection: NSRange,
        in text: String,
        words: [TimedWord],
        fallback: String,
        markdown: Bool
    ) -> SpeakerTextAssignment? {
        guard text == canonicalText(words: words, fallback: fallback, markdown: markdown) else {
            return nil
        }
        let indices = selectedWordIndices(in: text, selection: selection, words: words)
        guard let firstIndex = indices.first, let lastIndex = indices.last else { return nil }

        var replacementWords = words
        for index in indices {
            let word = replacementWords[index]
            replacementWords[index] = TimedWord(
                w: word.w,
                start: word.start,
                end: word.end,
                conf: word.conf,
                speaker: speaker
            )
        }

        let replacementText = replacementWords.contains(where: { $0.speaker != nil })
            ? canonicalText(words: replacementWords, fallback: text, markdown: markdown)
            : replacementWords.map(\.w).joined(separator: " ")
        let replacementRanges = wordRanges(in: replacementText, words: replacementWords)
        guard replacementRanges.indices.contains(firstIndex),
              replacementRanges.indices.contains(lastIndex) else { return nil }
        let replacementSelection = NSUnionRange(
            replacementRanges[firstIndex],
            replacementRanges[lastIndex]
        )

        return SpeakerTextAssignment(
            previousText: text,
            replacementText: replacementText,
            previousSelection: selection,
            replacementSelection: replacementSelection,
            previousWords: words,
            replacementWords: replacementWords
        )
    }

    private static func wordRanges(in text: String, words: [TimedWord]) -> [NSRange] {
        let source = text as NSString
        let labelRanges = speakerLabelRanges(in: text)
        var ranges: [NSRange] = []
        var searchLocation = 0

        for word in words {
            let needle = word.w.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !needle.isEmpty, searchLocation <= source.length else {
                ranges.append(NSRange(location: NSNotFound, length: 0))
                continue
            }

            var match = NSRange(location: NSNotFound, length: 0)
            var candidateLocation = searchLocation
            while candidateLocation <= source.length {
                let searchRange = NSRange(
                    location: candidateLocation,
                    length: source.length - candidateLocation
                )
                let candidate = source.range(
                    of: needle,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    range: searchRange
                )
                guard candidate.location != NSNotFound else { break }
                if hasJoinedWordBoundaries(candidate, in: source),
                   !labelRanges.contains(where: { NSIntersectionRange($0, candidate).length > 0 }) {
                    match = candidate
                    break
                }
                candidateLocation = NSMaxRange(candidate)
            }

            ranges.append(match)
            if match.location != NSNotFound {
                searchLocation = NSMaxRange(match)
            }
        }
        return ranges
    }

    private static func hasJoinedWordBoundaries(_ range: NSRange, in source: NSString) -> Bool {
        let startsAtBoundary = range.location == 0
            || isWhitespace(at: range.location - 1, in: source)
        let end = NSMaxRange(range)
        let endsAtBoundary = end == source.length || isWhitespace(at: end, in: source)
        return startsAtBoundary && endsAtBoundary
    }

    private static func isWhitespace(at location: Int, in source: NSString) -> Bool {
        guard location >= 0, location < source.length else { return false }
        guard let scalar = UnicodeScalar(source.character(at: location)) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private static func speakerLabelRanges(in text: String) -> [NSRange] {
        let pattern = #"(?:\*\*)?Speaker\s+[0-9]+:(?:\*\*)?"#
        guard let expression = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive]
        ) else { return [] }
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        return expression.matches(in: text, range: fullRange).map(\.range)
    }
}
