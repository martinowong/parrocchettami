import AppKit
import SwiftUI

enum RichTextAction: Equatable {
    case bold
    case italic
    case underline
    case resetFormatting
    case undo
    case replaceAll(String)
    case assignSelectedTextToSpeaker(Int?)
    case assignSpeaker(SpeakerTextAssignment)
}

struct RichTextEditor: NSViewRepresentable {
    @Environment(\.interfaceZoom) private var interfaceZoom

    @Binding var text: String
    @Binding var action: RichTextAction?
    @Binding var selectedRange: NSRange
    @Binding var canUndo: Bool
    let isEditable: Bool
    let searchText: String
    let currentSearchMatchIndex: Int?
    let allowsRichText: Bool
    let initialRTFData: Data?
    let showsConfidenceReview: Bool
    let currentConfidenceIssueIndex: Int?
    let confidenceWords: [TimedWord]
    let speakerAssignmentFallbackText: String
    let onFormattingChange: () -> Void
    let onRichTextChange: (Data) -> Void
    let onSpeakerAssignmentChange: (String, [TimedWord]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextView {
        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = allowsRichText
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.font = NSFont.systemFont(ofSize: 15 * interfaceZoom)
        if allowsRichText,
           let initialRTFData,
           let attributed = NSAttributedString(rtf: initialRTFData, documentAttributes: nil) {
            textView.textStorage?.setAttributedString(attributed)
        } else {
            textView.string = text
        }
        context.coordinator.configureParagraphStyle(for: textView)
        context.coordinator.updateTemporaryHighlights(in: textView)
        return textView
    }

    func updateNSView(_ textView: NSTextView, context: Context) {
        context.coordinator.parent = self
        textView.isEditable = isEditable
        textView.isRichText = allowsRichText

        if textView.string != text {
            context.coordinator.isUpdatingFromSwiftUI = true
            textView.string = text
            context.coordinator.applyDefaultAttributes(to: textView)
            context.coordinator.noteTextReplacement()
            context.coordinator.isUpdatingFromSwiftUI = false
        }
        if selectedRange.location != NSNotFound,
           NSMaxRange(selectedRange) <= textView.string.utf16.count,
           textView.selectedRange() != selectedRange {
            textView.setSelectedRange(selectedRange)
        }

        if let action {
            if context.coordinator.handledAction != action {
                context.coordinator.handledAction = action
                context.coordinator.apply(action, to: textView)
                DispatchQueue.main.async {
                    self.action = nil
                }
            }
        } else {
            context.coordinator.handledAction = nil
        }

        context.coordinator.updateTemporaryHighlights(in: textView)
        context.coordinator.publishUndoAvailability(from: textView)
    }

    static func dismantleNSView(_ textView: NSTextView, coordinator: Coordinator) {
        coordinator.flushRichTextPublication(from: textView)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView textView: NSTextView,
        context: Context
    ) -> CGSize? {
        guard let proposedWidth = proposal.width, proposedWidth.isFinite else {
            return nil
        }

        let width = max(1, proposedWidth)
        textView.frame.size.width = width
        textView.textContainer?.containerSize = NSSize(
            width: width,
            height: .greatestFiniteMagnitude
        )

        guard let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return nil
        }

        layoutManager.ensureLayout(for: textContainer)
        let laidOutHeight = layoutManager.usedRect(for: textContainer).height
        let verticalInsets = textView.textContainerInset.height * 2
        return CGSize(width: width, height: ceil(laidOutHeight + verticalInsets))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichTextEditor
        var isUpdatingFromSwiftUI = false
        var handledAction: RichTextAction?
        private var lastSelectedRange = NSRange(location: NSNotFound, length: 0)
        private var textRevision = 0
        private var lastHighlightedRevision = -1
        private var lastSearchText = ""
        private var lastSearchMatchIndex: Int?
        private var lastShowsConfidenceReview = false
        private var lastConfidenceIssueIndex: Int?
        private var richTextPublishWorkItem: DispatchWorkItem?

        init(_ parent: RichTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingFromSwiftUI,
                  let textView = notification.object as? NSTextView else { return }
            textRevision += 1
            parent.text = textView.string
            if parent.allowsRichText {
                scheduleRichTextPublication(from: textView)
            }
            publishUndoAvailability(from: textView)
            updateTemporaryHighlights(in: textView)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let range = textView.selectedRange()
            if range.length > 0 {
                lastSelectedRange = range
            }
            let textViewHasFocus = textView.window?.firstResponder === textView
            let reportedRange = Self.selectionForSpeakerActions(
                current: range,
                textViewHasFocus: textViewHasFocus,
                lastNonEmpty: lastSelectedRange
            )
            if parent.selectedRange != reportedRange {
                DispatchQueue.main.async {
                    self.parent.selectedRange = reportedRange
                }
            }
        }

        static func selectionForSpeakerActions(
            current: NSRange,
            textViewHasFocus: Bool,
            lastNonEmpty: NSRange
        ) -> NSRange {
            guard current.length == 0,
                  !textViewHasFocus,
                  lastNonEmpty.location != NSNotFound else { return current }
            return lastNonEmpty
        }

        func configureParagraphStyle(for textView: NSTextView) {
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineSpacing = 5 * parent.interfaceZoom
            paragraphStyle.paragraphSpacing = 0
            textView.defaultParagraphStyle = paragraphStyle
            textView.typingAttributes = defaultAttributes(paragraphStyle: paragraphStyle)
            if parent.allowsRichText {
                let range = NSRange(location: 0, length: textView.string.utf16.count)
                if range.length > 0 {
                    textView.textStorage?.addAttribute(
                        .paragraphStyle,
                        value: paragraphStyle,
                        range: range
                    )
                }
            } else {
                applyDefaultAttributes(to: textView)
            }
        }

        func noteTextReplacement() {
            textRevision += 1
        }

        func applyDefaultAttributes(to textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            let range = NSRange(location: 0, length: storage.length)
            guard range.length > 0 else { return }
            storage.addAttributes(defaultAttributes(paragraphStyle: textView.defaultParagraphStyle ?? NSParagraphStyle()), range: range)
        }

        func apply(_ action: RichTextAction, to textView: NSTextView) {
            if action == .undo {
                textView.undoManager?.undo()
                publishUndoAvailability(from: textView)
                return
            }

            if case let .replaceAll(replacement) = action {
                replaceAllText(in: textView, with: replacement)
                return
            }

            if case let .assignSpeaker(assignment) = action {
                applySpeakerAssignment(assignment, to: textView)
                return
            }

            if case let .assignSelectedTextToSpeaker(speaker) = action {
                assignSelectedText(to: speaker, in: textView)
                return
            }

            if action == .resetFormatting {
                applyDefaultAttributes(to: textView)
                scheduleRichTextPublication(from: textView)
                return
            }

            let currentRange = textView.selectedRange()
            if !parent.allowsRichText {
                guard currentRange.location != NSNotFound,
                      NSMaxRange(currentRange) <= textView.string.utf16.count else { return }
                applyMarkdown(action, in: textView, selection: currentRange)
                return
            }

            let selectedRange = currentRange.length > 0 ? currentRange : lastSelectedRange
            guard selectedRange.length > 0,
                  selectedRange.location != NSNotFound,
                  NSMaxRange(selectedRange) <= textView.string.utf16.count else { return }

            guard let storage = textView.textStorage else { return }

            switch action {
            case .bold:
                toggleTrait(.bold, in: storage, range: selectedRange, textView: textView)
            case .italic:
                toggleTrait(.italic, in: storage, range: selectedRange, textView: textView)
            case .underline:
                let hasUnderline = storage.attribute(.underlineStyle, at: selectedRange.location, effectiveRange: nil) as? Int ?? 0
                if hasUnderline == 0 {
                    storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: selectedRange)
                } else {
                    storage.removeAttribute(.underlineStyle, range: selectedRange)
                }
            case .resetFormatting:
                break
            case .undo:
                break
            case .replaceAll(_):
                break
            case .assignSpeaker(_):
                break
            case .assignSelectedTextToSpeaker(_):
                break
            }

            if action != .resetFormatting {
                parent.onFormattingChange()
                scheduleRichTextPublication(from: textView)
            }
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
                textView.setSelectedRange(selectedRange)
            }
        }

        func scheduleRichTextPublication(from textView: NSTextView) {
            richTextPublishWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView else { return }
                self.publishRichText(from: textView)
            }
            richTextPublishWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: item)
        }

        func flushRichTextPublication(from textView: NSTextView) {
            guard parent.allowsRichText else { return }
            richTextPublishWorkItem?.cancel()
            richTextPublishWorkItem = nil
            publishRichText(from: textView)
        }

        private func publishRichText(from textView: NSTextView) {
            let range = NSRange(location: 0, length: textView.string.utf16.count)
            guard let data = textView.rtf(from: range) else { return }
            parent.onRichTextChange(data)
        }

        private func applyMarkdown(
            _ action: RichTextAction,
            in textView: NSTextView,
            selection: NSRange
        ) {
            let style: MarkdownStyle
            switch action {
            case .bold:
                style = .bold
            case .italic:
                style = .italic
            case .underline, .resetFormatting, .undo, .replaceAll(_),
                 .assignSpeaker(_), .assignSelectedTextToSpeaker(_):
                return
            }

            guard let result = MarkdownFormatting.toggling(
                style,
                in: textView.string,
                selection: selection
            ) else { return }

            let original = textView.string as NSString
            let replacementRange = NSRange(location: 0, length: original.length)
            textView.insertText(result.text, replacementRange: replacementRange)
            textView.setSelectedRange(result.selection)
            parent.onFormattingChange()
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }

        private func replaceAllText(in textView: NSTextView, with replacement: String) {
            let range = NSRange(location: 0, length: textView.string.utf16.count)
            textView.insertText(replacement, replacementRange: range)
            if parent.allowsRichText {
                applyDefaultAttributes(to: textView)
            }
            textView.setSelectedRange(
                NSRange(location: replacement.utf16.count, length: 0)
            )
            publishUndoAvailability(from: textView)
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }

        private func applySpeakerAssignment(
            _ assignment: SpeakerTextAssignment,
            to textView: NSTextView
        ) {
            let undoManager = textView.undoManager
            undoManager?.beginUndoGrouping()
            textView.insertText(
                assignment.replacementText,
                replacementRange: NSRange(location: 0, length: textView.string.utf16.count)
            )
            if parent.allowsRichText {
                applyDefaultAttributes(to: textView)
                scheduleRichTextPublication(from: textView)
            }
            textView.setSelectedRange(assignment.replacementSelection)
            parent.onSpeakerAssignmentChange(
                assignment.replacementText,
                assignment.replacementWords
            )
            registerSpeakerAssignmentUndo(
                restoreText: assignment.previousText,
                restoreWords: assignment.previousWords,
                inverseText: assignment.replacementText,
                inverseWords: assignment.replacementWords,
                in: textView
            )
            undoManager?.setActionName("Assign Speaker")
            undoManager?.endUndoGrouping()
            publishUndoAvailability(from: textView)
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
                textView.scrollRangeToVisible(assignment.replacementSelection)
            }
        }

        private func assignSelectedText(to speaker: Int?, in textView: NSTextView) {
            guard !parent.allowsRichText || !Self.hasCustomFormatting(in: textView) else {
                NSSound.beep()
                return
            }
            let liveSelection = textView.selectedRange()
            let selection = liveSelection.length > 0 ? liveSelection : lastSelectedRange
            guard let assignment = SpeakerAssignmentEditing.assigning(
                speaker: speaker,
                to: selection,
                in: textView.string,
                words: parent.confidenceWords,
                fallback: parent.speakerAssignmentFallbackText,
                markdown: !parent.allowsRichText
            ) else {
                NSSound.beep()
                return
            }
            applySpeakerAssignment(assignment, to: textView)
        }

        static func hasCustomFormatting(in textView: NSTextView) -> Bool {
            guard let storage = textView.textStorage, storage.length > 0 else { return false }
            let range = NSRange(location: 0, length: storage.length)
            var found = false
            storage.enumerateAttributes(in: range) { attributes, _, stop in
                let traits = (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
                let underline = attributes[.underlineStyle] as? Int ?? 0
                if !traits.intersection([.bold, .italic]).isEmpty || underline != 0 {
                    found = true
                    stop.pointee = true
                }
            }
            return found
        }

        private func registerSpeakerAssignmentUndo(
            restoreText: String,
            restoreWords: [TimedWord],
            inverseText: String,
            inverseWords: [TimedWord],
            in textView: NSTextView
        ) {
            textView.undoManager?.registerUndo(withTarget: self) { [weak textView] coordinator in
                coordinator.parent.onSpeakerAssignmentChange(restoreText, restoreWords)
                guard let textView else { return }
                coordinator.registerSpeakerAssignmentUndo(
                    restoreText: inverseText,
                    restoreWords: inverseWords,
                    inverseText: restoreText,
                    inverseWords: restoreWords,
                    in: textView
                )
            }
        }

        private func toggleTrait(
            _ trait: NSFontDescriptor.SymbolicTraits,
            in storage: NSTextStorage,
            range: NSRange,
            textView: NSTextView
        ) {
            var everyRunHasTrait = true
            storage.enumerateAttribute(.font, in: range) { value, _, _ in
                let font = value as? NSFont
                    ?? textView.font
                    ?? NSFont.systemFont(ofSize: 15 * parent.interfaceZoom)
                if !font.fontDescriptor.symbolicTraits.contains(trait) {
                    everyRunHasTrait = false
                }
            }

            storage.enumerateAttribute(.font, in: range) { value, runRange, _ in
                let currentFont = value as? NSFont
                    ?? textView.font
                    ?? NSFont.systemFont(ofSize: 15 * parent.interfaceZoom)
                var traits = currentFont.fontDescriptor.symbolicTraits
                if everyRunHasTrait {
                    traits.remove(trait)
                } else {
                    traits.insert(trait)
                }
                let descriptor = currentFont.fontDescriptor.withSymbolicTraits(traits)
                let font = NSFont(descriptor: descriptor, size: currentFont.pointSize) ?? currentFont
                storage.addAttribute(.font, value: font, range: runRange)
            }
        }

        func updateTemporaryHighlights(in textView: NSTextView) {
            guard lastHighlightedRevision != textRevision
                    || lastSearchText != parent.searchText
                    || lastSearchMatchIndex != parent.currentSearchMatchIndex
                    || lastShowsConfidenceReview != parent.showsConfidenceReview
                    || lastConfidenceIssueIndex != parent.currentConfidenceIssueIndex,
                  let layoutManager = textView.layoutManager else { return }

            lastHighlightedRevision = textRevision
            lastSearchText = parent.searchText
            lastSearchMatchIndex = parent.currentSearchMatchIndex
            lastShowsConfidenceReview = parent.showsConfidenceReview
            lastConfidenceIssueIndex = parent.currentConfidenceIssueIndex

            let fullRange = NSRange(location: 0, length: textView.string.utf16.count)
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: fullRange)

            if parent.showsConfidenceReview {
                let ranges = ConfidenceReview.ranges(
                    in: textView.string,
                    words: parent.confidenceWords
                )
                for (index, range) in ranges.enumerated() {
                    layoutManager.addTemporaryAttribute(
                        .backgroundColor,
                        value: NSColor.systemOrange.withAlphaComponent(
                            index == parent.currentConfidenceIssueIndex ? 0.48 : 0.22
                        ),
                        forCharacterRange: NSRange(range, in: textView.string)
                    )
                }
                if let currentConfidenceIssueIndex = parent.currentConfidenceIssueIndex,
                   ranges.indices.contains(currentConfidenceIssueIndex) {
                    textView.scrollRangeToVisible(
                        NSRange(ranges[currentConfidenceIssueIndex], in: textView.string)
                    )
                }
            }

            let searchRanges = TranscriptSearch.matchRanges(
                in: textView.string,
                query: parent.searchText
            )
            for (index, range) in searchRanges.enumerated() {
                layoutManager.addTemporaryAttribute(
                    .backgroundColor,
                    value: NSColor.controlAccentColor.withAlphaComponent(
                        index == parent.currentSearchMatchIndex ? 0.42 : 0.20
                    ),
                    forCharacterRange: NSRange(range, in: textView.string)
                )
            }
            if let currentSearchMatchIndex = parent.currentSearchMatchIndex,
               searchRanges.indices.contains(currentSearchMatchIndex) {
                textView.scrollRangeToVisible(
                    NSRange(searchRanges[currentSearchMatchIndex], in: textView.string)
                )
            }
        }

        func publishUndoAvailability(from textView: NSTextView) {
            let newValue = textView.undoManager?.canUndo ?? false
            guard parent.canUndo != newValue else { return }
            DispatchQueue.main.async {
                self.parent.canUndo = newValue
            }
        }

        func textDidEndEditing(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            flushRichTextPublication(from: textView)
        }

        private func defaultAttributes(paragraphStyle: NSParagraphStyle) -> [NSAttributedString.Key: Any] {
            [
                .font: NSFont.systemFont(ofSize: 15 * parent.interfaceZoom),
                .foregroundColor: NSColor.textColor,
                .paragraphStyle: paragraphStyle
            ]
        }
    }
}
