import AppKit
import Foundation
import SwiftUI
import XCTest
@testable import Parrocchettami

final class MarkdownFormattingTests: XCTestCase {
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

    @MainActor
    func testSpeakerCommandUsesNativeSelectionAndUndoesTextAndMetadataTogether() {
        let originalText = "**Speaker 1:** Hello there"
        let originalWords = [
            TimedWord(w: "Hello", start: 0, end: 0.2, conf: 0.9, speaker: 1),
            TimedWord(w: "there", start: 0.2, end: 0.4, conf: 0.9, speaker: 1),
        ]
        let assignment = SpeakerAssignmentEditing.assigning(
            speaker: 2,
            to: (originalText as NSString).range(of: "there"),
            in: originalText,
            words: originalWords,
            fallback: originalText,
            markdown: true
        )!

        var editorText = originalText
        var action: RichTextAction?
        var selection = assignment.previousSelection
        var canUndo = false
        var persistedWords = originalWords
        let editor = RichTextEditor(
            text: Binding(get: { editorText }, set: { editorText = $0 }),
            action: Binding(get: { action }, set: { action = $0 }),
            selectedRange: Binding(get: { selection }, set: { selection = $0 }),
            canUndo: Binding(get: { canUndo }, set: { canUndo = $0 }),
            isEditable: true,
            searchText: "",
            currentSearchMatchIndex: nil,
            allowsRichText: false,
            initialRTFData: nil,
            showsConfidenceReview: false,
            currentConfidenceIssueIndex: nil,
            confidenceWords: originalWords,
            speakerAssignmentFallbackText: originalText,
            onFormattingChange: {},
            onRichTextChange: { _ in },
            onSpeakerAssignmentChange: { text, words in
                editorText = text
                persistedWords = words
            }
        )
        let coordinator = editor.makeCoordinator()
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
        textView.string = originalText
        textView.setSelectedRange(assignment.previousSelection)

        coordinator.apply(.assignSelectedTextToSpeaker(2), to: textView)
        XCTAssertEqual(textView.string, assignment.replacementText)
        XCTAssertEqual(persistedWords.map(\.speaker), [1, 2])

        textView.undoManager?.undo()
        XCTAssertEqual(textView.string, originalText)
        XCTAssertEqual(editorText, originalText)
        XCTAssertEqual(persistedWords, originalWords)

        textView.undoManager?.redo()
        XCTAssertEqual(textView.string, assignment.replacementText)
        XCTAssertEqual(editorText, assignment.replacementText)
        XCTAssertEqual(persistedWords.map(\.speaker), [1, 2])
    }

    func testSpeakerSelectionSurvivesMenuTakingFocusButClearsAtEditorCaret() {
        let selectedWords = NSRange(location: 18, length: 11)
        let caret = NSRange(location: 29, length: 0)

        XCTAssertEqual(
            RichTextEditor.Coordinator.selectionForSpeakerActions(
                current: caret,
                textViewHasFocus: false,
                lastNonEmpty: selectedWords
            ),
            selectedWords
        )
        XCTAssertEqual(
            RichTextEditor.Coordinator.selectionForSpeakerActions(
                current: caret,
                textViewHasFocus: true,
                lastNonEmpty: selectedWords
            ),
            caret
        )
    }

    @MainActor
    func testRichTextFormattingBlocksSpeakerReassignment() {
        let textView = NSTextView()
        textView.string = "Hello there"
        textView.textStorage?.addAttribute(
            .font,
            value: NSFont.boldSystemFont(ofSize: 15),
            range: (textView.string as NSString).range(of: "there")
        )

        XCTAssertTrue(RichTextEditor.Coordinator.hasCustomFormatting(in: textView))

        textView.textStorage?.setAttributes(
            [.font: NSFont.systemFont(ofSize: 15)],
            range: NSRange(location: 0, length: textView.string.utf16.count)
        )
        XCTAssertFalse(RichTextEditor.Coordinator.hasCustomFormatting(in: textView))
    }
}
