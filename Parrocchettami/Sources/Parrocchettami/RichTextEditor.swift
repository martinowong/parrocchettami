import AppKit
import SwiftUI

final class TranscriptTextView: NSTextView {
    private var suppressesAutomaticSelectionScrolling = false

    func preservingViewport(_ body: () -> Void) {
        suppressesAutomaticSelectionScrolling = true
        body()
        DispatchQueue.main.async { [weak self] in
            self?.suppressesAutomaticSelectionScrolling = false
        }
    }

    func viewportRestorationIfSelectionIsVisible() -> (() -> Void)? {
        guard let targetRect = targetRect(for: selectedRange()),
              Self.targetIsComfortablyVisible(targetRect, in: visibleRect),
              let restoration = viewportRestoration() else { return nil }
        return restoration
    }

    override func mouseDown(with event: NSEvent) {
        let originalVisibleRect = visibleRect
        let restoreViewport = viewportRestoration()
        super.mouseDown(with: event)
        guard let targetRect = targetRect(for: selectedRange()),
              Self.targetIsComfortablyVisible(targetRect, in: originalVisibleRect) else { return }
        restoreViewportAcrossLayout(restoreViewport)
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let restoreViewport = viewportRestorationIfSelectionIsVisible()
        super.insertText(insertString, replacementRange: replacementRange)
        restoreViewportAcrossLayout(restoreViewport)
    }

    override func deleteBackward(_ sender: Any?) {
        let restoreViewport = viewportRestorationIfSelectionIsVisible()
        super.deleteBackward(sender)
        restoreViewportAcrossLayout(restoreViewport)
    }

    override func deleteForward(_ sender: Any?) {
        let restoreViewport = viewportRestorationIfSelectionIsVisible()
        super.deleteForward(sender)
        restoreViewportAcrossLayout(restoreViewport)
    }

    private func viewportRestoration() -> (() -> Void)? {
        guard let clipView = ancestorClipView else { return nil }
        let origin = clipView.bounds.origin
        return { [weak clipView] in
            guard let clipView else { return }
            clipView.setBoundsOrigin(origin)
            clipView.enclosingScrollView?.reflectScrolledClipView(clipView)
        }
    }

    private func restoreViewportAcrossLayout(_ restoration: (() -> Void)?) {
        guard let restoration else { return }
        restoration()
        DispatchQueue.main.async {
            restoration()
            DispatchQueue.main.async {
                restoration()
            }
        }
    }

    override func scrollRangeToVisible(_ range: NSRange) {
        guard !suppressesAutomaticSelectionScrolling else { return }
        if let targetRect = targetRect(for: range),
           Self.targetIsComfortablyVisible(targetRect, in: visibleRect) {
            return
        }
        super.scrollRangeToVisible(range)
    }

    static func targetIsComfortablyVisible(
        _ targetRect: NSRect,
        in visibleRect: NSRect,
        margin: CGFloat = 10
    ) -> Bool {
        guard !visibleRect.isEmpty else { return false }
        let comfortableRect = visibleRect.insetBy(dx: 0, dy: margin)
        return targetRect.minY >= comfortableRect.minY
            && targetRect.maxY <= comfortableRect.maxY
    }

    private func targetRect(for range: NSRange) -> NSRect? {
        guard range.location != NSNotFound,
              let layoutManager,
              let textContainer,
              range.location <= string.utf16.count else { return nil }

        layoutManager.ensureLayout(for: textContainer)
        let rect: NSRect
        if range.location == string.utf16.count {
            rect = layoutManager.extraLineFragmentRect
        } else {
            let characterRange = NSRange(
                location: range.location,
                length: max(1, min(range.length, string.utf16.count - range.location))
            )
            let glyphRange = layoutManager.glyphRange(
                forCharacterRange: characterRange,
                actualCharacterRange: nil
            )
            rect = layoutManager.boundingRect(
                forGlyphRange: glyphRange,
                in: textContainer
            )
        }

        var targetRect = rect.offsetBy(
            dx: textContainerOrigin.x,
            dy: textContainerOrigin.y
        )
        if targetRect.height == 0 {
            targetRect.size.height = font?.boundingRectForFont.height ?? 16
        }
        return targetRect
    }

    private var ancestorClipView: NSClipView? {
        var ancestor = superview
        while let view = ancestor {
            if let clipView = view as? NSClipView {
                return clipView
            }
            ancestor = view.superview
        }
        return nil
    }
}

enum EditorFormattingStyle: Equatable {
    case bold
    case italic
    case underline
}

enum RichTextAction: Equatable {
    case format(EditorFormattingStyle, selection: NSRange)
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

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = TranscriptTextView()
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
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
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
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        textView.isEditable = isEditable
        textView.isRichText = allowsRichText

        if textView.string != text {
            if context.coordinator.pendingAppKitText != textView.string {
                context.coordinator.isUpdatingFromSwiftUI = true
                textView.string = text
                context.coordinator.applyDefaultAttributes(to: textView)
                context.coordinator.noteTextReplacement()
                context.coordinator.isUpdatingFromSwiftUI = false
            }
        }

        if let action {
            if context.coordinator.handledAction != action {
                context.coordinator.handledAction = action
                context.coordinator.applyFromSwiftUI(action, to: textView)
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

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        coordinator.flushRichTextPublication(from: textView)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichTextEditor
        var isUpdatingFromSwiftUI = false
        var pendingAppKitText: String?
        private var isApplyingActionFromSwiftUI = false
        var handledAction: RichTextAction?
        private var lastSelectedRange = NSRange(location: NSNotFound, length: 0)
        private var textRevision = 0
        private var lastHighlightedRevision = -1
        private var lastSearchText = ""
        private var lastSearchMatchIndex: Int?
        private var lastShowsConfidenceReview = false
        private var lastConfidenceIssueIndex: Int?
        private var lastInterfaceZoom: CGFloat = -1
        private var richTextPublishWorkItem: DispatchWorkItem?
        private var pendingSelectionPublication: NSRange?

        init(_ parent: RichTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingFromSwiftUI,
                  let textView = notification.object as? NSTextView else { return }
            textRevision += 1
            let updatedText = textView.string
            let restoreViewport = (textView as? TranscriptTextView)?
                .viewportRestorationIfSelectionIsVisible()
            pendingAppKitText = updatedText
            DispatchQueue.main.async {
                guard self.pendingAppKitText == updatedText else { return }
                self.parent.text = updatedText
                self.pendingAppKitText = nil
                if let restoreViewport {
                    DispatchQueue.main.async {
                        restoreViewport()
                        DispatchQueue.main.async {
                            restoreViewport()
                        }
                    }
                }
            }
            if parent.allowsRichText {
                scheduleRichTextPublication(from: textView)
            }
            publishUndoAvailability(from: textView)
            updateTemporaryHighlights(in: textView)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let range = textView.selectedRange()
            let textViewHasFocus = textView.window?.firstResponder === textView
            lastSelectedRange = Self.rememberedSelection(
                after: range,
                textViewHasFocus: textViewHasFocus,
                previous: lastSelectedRange
            )
            let reportedRange = Self.selectionForSpeakerActions(
                current: range,
                textViewHasFocus: textViewHasFocus,
                lastNonEmpty: lastSelectedRange
            )
            guard parent.selectedRange != reportedRange else { return }
            pendingSelectionPublication = reportedRange
            DispatchQueue.main.async {
                guard self.pendingSelectionPublication == reportedRange else { return }
                self.parent.selectedRange = reportedRange
                self.pendingSelectionPublication = nil
            }
        }

        static func rememberedSelection(
            after current: NSRange,
            textViewHasFocus: Bool,
            previous: NSRange
        ) -> NSRange {
            if current.length > 0 {
                return current
            }
            if textViewHasFocus {
                return NSRange(location: NSNotFound, length: 0)
            }
            return previous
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

            guard case let .format(style, requestedSelection) = action else { return }
            let currentRange = textView.selectedRange()
            let textViewHasFocus = textView.window?.firstResponder === textView
            guard let selectedRange = Self.formattingSelection(
                requested: requestedSelection,
                current: currentRange,
                textViewHasFocus: textViewHasFocus,
                lastNonEmpty: lastSelectedRange,
                textLength: textView.string.utf16.count
            ) else { return }

            if !parent.allowsRichText {
                applyMarkdown(style, in: textView, selection: selectedRange)
                return
            }

            guard selectedRange.length > 0 else { return }

            guard let storage = textView.textStorage else { return }
            let previousFormatting = storage.attributedSubstring(from: selectedRange)

            switch style {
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
            }

            registerRichTextFormattingUndo(
                restoring: previousFormatting,
                range: selectedRange,
                in: textView
            )
            textView.undoManager?.setActionName(style.undoActionName)
            publishUndoAvailability(from: textView)
            DispatchQueue.main.async {
                self.parent.onFormattingChange()
            }
            scheduleRichTextPublication(from: textView)
            textView.setSelectedRange(selectedRange)
        }

        func applyFromSwiftUI(_ action: RichTextAction, to textView: NSTextView) {
            isApplyingActionFromSwiftUI = true
            if Self.actionShouldPreserveViewport(action),
               let transcriptTextView = textView as? TranscriptTextView {
                transcriptTextView.preservingViewport {
                    apply(action, to: textView)
                }
            } else {
                apply(action, to: textView)
            }
            isApplyingActionFromSwiftUI = false
        }

        static func actionShouldPreserveViewport(_ action: RichTextAction) -> Bool {
            switch action {
            case .format, .resetFormatting, .undo, .replaceAll:
                return true
            case .assignSelectedTextToSpeaker, .assignSpeaker:
                return false
            }
        }

        static func formattingSelection(
            requested: NSRange,
            current: NSRange,
            textViewHasFocus: Bool,
            lastNonEmpty: NSRange,
            textLength: Int
        ) -> NSRange? {
            let isValid: (NSRange) -> Bool = {
                $0.location != NSNotFound && $0.location >= 0 && NSMaxRange($0) <= textLength
            }

            if textViewHasFocus, isValid(current) {
                return current
            }
            if !textViewHasFocus, lastNonEmpty.length > 0, isValid(lastNonEmpty) {
                return lastNonEmpty
            }
            if requested.length > 0, isValid(requested) {
                return requested
            }
            if current.length > 0, isValid(current) {
                return current
            }
            if isValid(requested) {
                return requested
            }
            return isValid(current) ? current : nil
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
            _ style: EditorFormattingStyle,
            in textView: NSTextView,
            selection: NSRange
        ) {
            let markdownStyle: MarkdownStyle
            switch style {
            case .bold:
                markdownStyle = .bold
            case .italic:
                markdownStyle = .italic
            case .underline:
                return
            }

            guard let result = MarkdownFormatting.toggling(
                markdownStyle,
                in: textView.string,
                selection: selection
            ) else { return }

            textView.insertText(result.replacement, replacementRange: result.replacementRange)
            textView.setSelectedRange(result.selection)
            DispatchQueue.main.async {
                self.parent.onFormattingChange()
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
            publishSpeakerAssignmentChange(
                text: assignment.replacementText,
                words: assignment.replacementWords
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
                textView.scrollRangeToVisible(assignment.replacementSelection)
            }
        }

        private func publishSpeakerAssignmentChange(text: String, words: [TimedWord]) {
            if isApplyingActionFromSwiftUI {
                DispatchQueue.main.async {
                    self.parent.onSpeakerAssignmentChange(text, words)
                }
            } else {
                parent.onSpeakerAssignmentChange(text, words)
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
                coordinator.publishSpeakerAssignmentChange(
                    text: restoreText,
                    words: restoreWords
                )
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

        private func registerRichTextFormattingUndo(
            restoring attributedText: NSAttributedString,
            range: NSRange,
            in textView: NSTextView
        ) {
            textView.undoManager?.registerUndo(withTarget: self) { [weak textView] coordinator in
                guard let textView,
                      let storage = textView.textStorage,
                      NSMaxRange(range) <= storage.length else { return }
                let inverseFormatting = storage.attributedSubstring(from: range)
                storage.replaceCharacters(in: range, with: attributedText)
                textView.setSelectedRange(range)
                coordinator.registerRichTextFormattingUndo(
                    restoring: inverseFormatting,
                    range: range,
                    in: textView
                )
                coordinator.scheduleRichTextPublication(from: textView)
                coordinator.publishUndoAvailability(from: textView)
                DispatchQueue.main.async {
                    coordinator.parent.onFormattingChange()
                }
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
                    || lastConfidenceIssueIndex != parent.currentConfidenceIssueIndex
                    || lastInterfaceZoom != parent.interfaceZoom,
                  let layoutManager = textView.layoutManager else { return }

            let shouldScrollToSearch = lastSearchText != parent.searchText
                || lastSearchMatchIndex != parent.currentSearchMatchIndex
            let shouldScrollToConfidence = lastShowsConfidenceReview != parent.showsConfidenceReview
                || lastConfidenceIssueIndex != parent.currentConfidenceIssueIndex

            lastHighlightedRevision = textRevision
            lastSearchText = parent.searchText
            lastSearchMatchIndex = parent.currentSearchMatchIndex
            lastShowsConfidenceReview = parent.showsConfidenceReview
            lastConfidenceIssueIndex = parent.currentConfidenceIssueIndex
            lastInterfaceZoom = parent.interfaceZoom

            let fullRange = NSRange(location: 0, length: textView.string.utf16.count)
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: fullRange)
            applyMarkdownPresentation(in: textView, layoutManager: layoutManager, range: fullRange)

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
                if shouldScrollToConfidence,
                   let currentConfidenceIssueIndex = parent.currentConfidenceIssueIndex,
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
            if shouldScrollToSearch,
               let currentSearchMatchIndex = parent.currentSearchMatchIndex,
               searchRanges.indices.contains(currentSearchMatchIndex) {
                textView.scrollRangeToVisible(
                    NSRange(searchRanges[currentSearchMatchIndex], in: textView.string)
                )
            }
        }

        private func applyMarkdownPresentation(
            in textView: NSTextView,
            layoutManager: NSLayoutManager,
            range: NSRange
        ) {
            layoutManager.removeTemporaryAttribute(.font, forCharacterRange: range)
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            layoutManager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: range)
            guard !parent.allowsRichText,
                  range.length > 0,
                  let storage = textView.textStorage else { return }

            let baseFont = NSFont.systemFont(ofSize: 15 * parent.interfaceZoom)
            let paragraphStyle = textView.defaultParagraphStyle ?? NSParagraphStyle()
            let undoManager = textView.undoManager
            let undoRegistrationWasEnabled = undoManager?.isUndoRegistrationEnabled == true
            if undoRegistrationWasEnabled {
                undoManager?.disableUndoRegistration()
            }
            storage.beginEditing()
            storage.setAttributes(
                defaultAttributes(paragraphStyle: paragraphStyle),
                range: range
            )

            for span in MarkdownEditorPresentation.spans(in: textView.string) {
                guard span.range.length > 0, NSMaxRange(span.range) <= range.length else { continue }
                switch span.kind {
                case .syntax:
                    storage.addAttributes(
                        [
                            .font: NSFont.systemFont(ofSize: 0.1),
                            .foregroundColor: NSColor.clear
                        ],
                        range: span.range
                    )
                case .bold, .heading:
                    storage.addAttribute(
                        .font,
                        value: font(baseFont, adding: .bold),
                        range: span.range
                    )
                case .italic:
                    storage.addAttribute(
                        .font,
                        value: font(baseFont, adding: .italic),
                        range: span.range
                    )
                case .code:
                    storage.addAttribute(
                        .font,
                        value: NSFont.monospacedSystemFont(
                            ofSize: baseFont.pointSize,
                            weight: .regular
                        ),
                        range: span.range
                    )
                    storage.addAttribute(
                        .foregroundColor,
                        value: NSColor.systemPurple,
                        range: span.range
                    )
                case .link:
                    storage.addAttribute(
                        .foregroundColor,
                        value: NSColor.linkColor,
                        range: span.range
                    )
                    storage.addAttribute(
                        .underlineStyle,
                        value: NSUnderlineStyle.single.rawValue,
                        range: span.range
                    )
                }
            }
            storage.endEditing()
            if undoRegistrationWasEnabled {
                undoManager?.enableUndoRegistration()
            }
            textView.typingAttributes = defaultAttributes(paragraphStyle: paragraphStyle)
        }

        private func font(
            _ font: NSFont,
            adding trait: NSFontDescriptor.SymbolicTraits
        ) -> NSFont {
            var traits = font.fontDescriptor.symbolicTraits
            traits.insert(trait)
            let descriptor = font.fontDescriptor.withSymbolicTraits(traits)
            return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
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

private extension EditorFormattingStyle {
    var undoActionName: String {
        switch self {
        case .bold: return "Bold"
        case .italic: return "Italic"
        case .underline: return "Underline"
        }
    }
}
