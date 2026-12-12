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
}

enum MarkdownFormatting {
    static func render(_ text: String) -> AttributedString {
        // Full block parsing drops paragraph boundaries when displayed by SwiftUI Text.
        (try? AttributedString(markdown: text, options: .init(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        ))) ?? AttributedString(text)
    }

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
            selection: resultingSelection
        )
    }
}
