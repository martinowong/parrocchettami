import Foundation

enum MarkdownStyle {
    case bold
    case italic

    var markers: (prefix: String, suffix: String) {
        switch self {
        case .bold:
            return ("**", "**")
        case .italic:
            return ("_", "_")
        }
    }
}

struct MarkdownFormattingResult {
    let text: String
    let selection: NSRange
    let replacementRange: NSRange
    let replacement: String
}

struct MarkdownRepairPlan: Equatable {
    let originalText: String
    let repairedText: String
    let duplicatedMarkerRuns: Int
    let unmatchedBoldMarkers: Int

    var hasIssues: Bool {
        duplicatedMarkerRuns > 0 || unmatchedBoldMarkers > 0
    }

    var hasAutomaticRepairs: Bool {
        originalText != repairedText
    }
}

enum MarkdownRepair {
    /// Repairs only repeated bold delimiters produced by the editor's former
    /// formatting bug. Unmatched delimiters are reported but deliberately left
    /// untouched because choosing an opening or closing boundary would rewrite
    /// the user's prose by guesswork.
    static func plan(for text: String) -> MarkdownRepairPlan {
        let source = text as NSString
        let expression = try? NSRegularExpression(pattern: #"\*{4,}"#)
        let matches = expression?.matches(
            in: text,
            range: NSRange(location: 0, length: source.length)
        ) ?? []

        var repaired = text
        var repairedRuns = 0
        for match in matches.reversed() {
            guard match.range.length.isMultiple(of: 2) else { continue }
            repaired = (repaired as NSString).replacingCharacters(in: match.range, with: "**")
            repairedRuns += 1
        }

        return MarkdownRepairPlan(
            originalText: text,
            repairedText: repaired,
            duplicatedMarkerRuns: repairedRuns,
            unmatchedBoldMarkers: unmatchedBoldMarkerCount(in: repaired)
        )
    }

    private static func unmatchedBoldMarkerCount(in text: String) -> Int {
        let source = text as NSString
        let expression = try? NSRegularExpression(pattern: #"(?<!\\)\*{2,}"#)
        let matches = expression?.matches(
            in: text,
            range: NSRange(location: 0, length: source.length)
        ) ?? []
        let ambiguousRuns = matches.filter { !$0.range.length.isMultiple(of: 2) }.count
        let delimiterCount = matches.filter { $0.range.length.isMultiple(of: 2) }.count
        return ambiguousRuns + (delimiterCount.isMultiple(of: 2) ? 0 : 1)
    }
}

struct MarkdownPresentationSpan: Equatable {
    enum Kind: Equatable {
        case syntax
        case bold
        case italic
        case code
        case heading
        case link
    }

    let range: NSRange
    let kind: Kind
}

enum MarkdownEditorPresentation {
    static func spans(in text: String) -> [MarkdownPresentationSpan] {
        let source = text as NSString
        guard source.length > 0 else { return [] }

        var spans: [MarkdownPresentationSpan] = []

        appendDelimitedSpans(
            pattern: #"\*\*([^*\n](?:.*?[^*\n])?)\*\*"#,
            source: source,
            contentCapture: 1,
            style: .bold,
            to: &spans
        )
        appendDelimitedSpans(
            pattern: #"(?<![\w_])_([^_\n]+)_(?![\w_])"#,
            source: source,
            contentCapture: 1,
            style: .italic,
            to: &spans
        )
        appendDelimitedSpans(
            pattern: #"(?<!\*)\*([^*\n]+)\*(?!\*)"#,
            source: source,
            contentCapture: 1,
            style: .italic,
            to: &spans
        )
        appendDelimitedSpans(
            pattern: #"`([^`\n]+)`"#,
            source: source,
            contentCapture: 1,
            style: .code,
            to: &spans
        )

        appendMatches(
            pattern: #"(?m)^(#{1,6})[ \t]+(.+)$"#,
            source: source
        ) { match in
            let markerRange = NSRange(
                location: match.range(at: 1).location,
                length: match.range(at: 2).location - match.range(at: 1).location
            )
            spans.append(.init(range: markerRange, kind: .syntax))
            spans.append(.init(range: match.range(at: 2), kind: .heading))
        }

        appendMatches(
            pattern: #"\[([^\]\n]+)\]\(([^)\n]+)\)"#,
            source: source
        ) { match in
            let fullRange = match.range(at: 0)
            let labelRange = match.range(at: 1)
            spans.append(.init(
                range: NSRange(location: fullRange.location, length: 1),
                kind: .syntax
            ))
            spans.append(.init(range: labelRange, kind: .link))
            spans.append(.init(
                range: NSRange(
                    location: NSMaxRange(labelRange),
                    length: NSMaxRange(fullRange) - NSMaxRange(labelRange)
                ),
                kind: .syntax
            ))
        }

        return spans
    }

    private static func appendDelimitedSpans(
        pattern: String,
        source: NSString,
        contentCapture: Int,
        style: MarkdownPresentationSpan.Kind,
        to spans: inout [MarkdownPresentationSpan]
    ) {
        appendMatches(pattern: pattern, source: source) { match in
            let fullRange = match.range(at: 0)
            let contentRange = match.range(at: contentCapture)
            guard contentRange.location != NSNotFound else { return }

            let prefixRange = NSRange(
                location: fullRange.location,
                length: contentRange.location - fullRange.location
            )
            let suffixRange = NSRange(
                location: NSMaxRange(contentRange),
                length: NSMaxRange(fullRange) - NSMaxRange(contentRange)
            )
            spans.append(.init(range: prefixRange, kind: .syntax))
            spans.append(.init(range: contentRange, kind: style))
            spans.append(.init(range: suffixRange, kind: .syntax))
        }
    }

    private static func appendMatches(
        pattern: String,
        source: NSString,
        body: (NSTextCheckingResult) -> Void
    ) {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return }
        expression.enumerateMatches(
            in: source as String,
            range: NSRange(location: 0, length: source.length)
        ) { match, _, _ in
            if let match { body(match) }
        }
    }
}

enum MarkdownFormatting {
    static func toggling(
        _ style: MarkdownStyle,
        in text: String,
        selection: NSRange
    ) -> MarkdownFormattingResult? {
        let source = text as NSString
        guard selection.location != NSNotFound,
              selection.location >= 0,
              NSMaxRange(selection) <= source.length else { return nil }

        let markers = style.markers
        let prefixLength = (markers.prefix as NSString).length
        let suffixLength = (markers.suffix as NSString).length
        let selectedText = source.substring(with: selection)

        let replacementRange: NSRange
        let replacement: String
        let resultingSelection: NSRange

        if selectedText.hasPrefix(markers.prefix),
           selectedText.hasSuffix(markers.suffix),
           (selectedText as NSString).length >= prefixLength + suffixLength {
            replacementRange = selection
            replacement = (selectedText as NSString).substring(
                with: NSRange(
                    location: prefixLength,
                    length: (selectedText as NSString).length - prefixLength - suffixLength
                )
            )
            resultingSelection = NSRange(
                location: selection.location,
                length: (replacement as NSString).length
            )
        } else {
            let surroundingRange = NSRange(
                location: selection.location - prefixLength,
                length: prefixLength + selection.length + suffixLength
            )
            if surroundingRange.location >= 0,
               NSMaxRange(surroundingRange) <= source.length,
               source.substring(
                   with: NSRange(location: surroundingRange.location, length: prefixLength)
               ) == markers.prefix,
               source.substring(
                   with: NSRange(location: NSMaxRange(selection), length: suffixLength)
               ) == markers.suffix {
                replacementRange = surroundingRange
                replacement = selectedText
                resultingSelection = NSRange(
                    location: surroundingRange.location,
                    length: selection.length
                )
            } else {
                replacementRange = selection
                replacement = markers.prefix + selectedText + markers.suffix
                resultingSelection = NSRange(
                    location: selection.location + prefixLength,
                    length: selection.length
                )
            }
        }

        return MarkdownFormattingResult(
            text: source.replacingCharacters(in: replacementRange, with: replacement),
            selection: resultingSelection,
            replacementRange: replacementRange,
            replacement: replacement
        )
    }
}
