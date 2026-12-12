import AppKit
import Foundation
import XCTest
@testable import Parrocchettami

final class MarkdownFormattingTests: XCTestCase {
    func testPreviewPreservesParagraphsAndInlineFormatting() {
        let rendered = MarkdownFormatting.render("First **line**.\n\nSecond _line_.")
        XCTAssertEqual(String(rendered.characters), "First line.\n\nSecond line.")
        XCTAssertTrue(rendered.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
    }

    func testBoldWrapsAndUnwrapsSelection() {
        let wrapped = MarkdownFormatting.toggling(
            .bold,
            in: "hello world",
            selection: NSRange(location: 0, length: 5)
        )
        XCTAssertEqual(wrapped?.text, "**hello** world")
        XCTAssertEqual(wrapped?.selection, NSRange(location: 2, length: 5))

        let unwrapped = MarkdownFormatting.toggling(
            .bold,
            in: wrapped!.text,
            selection: wrapped!.selection
        )
        XCTAssertEqual(unwrapped?.text, "hello world")
        XCTAssertEqual(unwrapped?.selection, NSRange(location: 0, length: 5))
    }

    func testItalicAtCaretInsertsPairedMarkers() {
        let result = MarkdownFormatting.toggling(
            .italic,
            in: "hello",
            selection: NSRange(location: 5, length: 0)
        )
        XCTAssertEqual(result?.text, "hello__")
        XCTAssertEqual(result?.selection, NSRange(location: 6, length: 0))
    }

    func testInvalidSelectionIsRejected() {
        XCTAssertNil(
            MarkdownFormatting.toggling(
                .bold,
                in: "hello",
                selection: NSRange(location: 20, length: 1)
            )
        )
    }

    func testEditableDraftPreservesTextAndRichTextAcrossPresentationChanges() {
        let richTextData = Data([0x7B, 0x5C, 0x72, 0x74, 0x66, 0x7D])

        let preserved = TranscriptDraftPreservation.preserve(
            text: "A corrected **transcript**",
            richTextData: richTextData
        )

        XCTAssertEqual(preserved.text, "A corrected **transcript**")
        XCTAssertEqual(preserved.richTextData, richTextData)
        XCTAssertEqual(
            TranscriptDraftPreservation.text(
                for: .markdown,
                markdownDraft: "Markdown draft",
                richTextDraft: "Rich Text draft",
                currentText: "Current"
            ),
            "Markdown draft"
        )
        XCTAssertEqual(
            TranscriptDraftPreservation.text(
                for: .rtf,
                markdownDraft: "Markdown draft",
                richTextDraft: "Rich Text draft",
                currentText: "Current"
            ),
            "Rich Text draft"
        )
    }

    @MainActor
    func testNativeTextReplacementParticipatesInUndoManager() {
        let textView = NSTextView()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = textView
        window.makeFirstResponder(textView)
        textView.allowsUndo = true
        textView.string = "edited transcript"

        textView.insertText(
            "original transcript",
            replacementRange: NSRange(location: 0, length: textView.string.utf16.count)
        )

        XCTAssertTrue(textView.undoManager?.canUndo == true)
        textView.undoManager?.undo()
        XCTAssertEqual(textView.string, "edited transcript")
    }
}
