import AppKit
import SwiftUI

struct TranscriptView: View {
    @Environment(\.interfaceZoom) private var interfaceZoom

    let result: TranscriptionResult
    let originalText: String
    let originalWords: [TimedWord]
    let title: String
    let durationText: String?
    let languageName: String
    let initialRichTextData: Data?
    @Binding var outputFormat: OutputFormat
    @Binding var grouping: Double
    let onCopy: (String) -> Void
    let onSave: (String, OutputFormat, Data?) -> Void
    let onRename: (String) -> Void
    let onPersistEdits: (String, Data?) -> Void
    let onPersistSpeakerAssignments: (String, [TimedWord]) -> Void
    let onPresentationChange: (OutputFormat, Double) -> Void
    var tutorialStep: TutorialStep? = nil

    @State private var editedText: String = ""
    @State private var markdownDraft: String = ""
    @State private var richTextDraft: String = ""
    @State private var hasEdits = false
    @State private var didCopy = false
    @State private var searchText = ""
    @State private var showSearch = false
    @State private var searchNavigation = TranscriptSearchNavigation()
    @State private var isEditing = false
    @State private var canUndo = false
    @State private var pendingRichTextAction: RichTextAction?
    @State private var editorSelection = NSRange(location: 0, length: 0)
    @State private var speakerWords: [TimedWord] = []
    @State private var richTextData: Data?
    @State private var isRenamingTitle = false
    @State private var titleDraft = ""
    @State private var showsCharacterCount = false
    @State private var showConfidenceReview = false
    @State private var currentConfidenceIssueIndex = 0
    @State private var renderedTranscript = AttributedString()
    @State private var isSaving = false
    @State private var lastSavedText = ""
    @State private var lastSavedRichTextData: Data?
    @State private var autosaveTask: Task<Void, Never>?
    @FocusState private var isFocused: Bool
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isTitleFocused: Bool

    private var displayText: String {
        isEditableFormat ? editedText : formattedText
    }

    private var formattedText: String {
        TranscriptionResult(
            text: editedText.isEmpty ? result.text : editedText,
            words: activeSpeakerWords,
            frameSec: result.frameSec
        )
        .formatted(as: outputFormat, grouping: grouping)
    }

    private var isEditableFormat: Bool {
        outputFormat == .markdown || outputFormat == .rtf
    }

    private var trimmedSearchText: String {
        TranscriptSearch.normalizedQuery(searchText)
    }

    private var searchTargetText: String {
        isEditableFormat ? displayText : formattedText
    }

    private var searchMatchCount: Int {
        TranscriptSearch.matchCount(in: searchTargetText, query: searchText)
    }

    private var lowConfidenceCount: Int {
        ConfidenceReview.lowConfidenceWords(in: result.words).count
    }

    private var speakerCount: Int {
        Set(activeSpeakerWords.compactMap(\.speaker)).count
    }

    private var activeSpeakerWords: [TimedWord] {
        if !speakerWords.isEmpty { return speakerWords }
        if !result.words.isEmpty { return result.words }
        return originalWords
    }

    private var speakerLayoutIsIntact: Bool {
        richTextData == nil && editedText == SpeakerAssignmentEditing.canonicalText(
            words: activeSpeakerWords,
            fallback: result.text,
            markdown: outputFormat == .markdown
        )
    }

    private var selectedSpeakerWordIndices: [Int] {
        guard speakerLayoutIsIntact else { return [] }
        return SpeakerAssignmentEditing.selectedWordIndices(
            in: editedText,
            selection: editorSelection,
            words: activeSpeakerWords
        )
    }

    private var selectedSpeakerIDs: Set<Int> {
        Set(selectedSpeakerWordIndices.compactMap { activeSpeakerWords[$0].speaker })
    }

    private var availableSpeakerIDs: [Int] {
        Array(Set(activeSpeakerWords.compactMap(\.speaker))).sorted()
    }

    private var nextSpeakerID: Int {
        (activeSpeakerWords.compactMap(\.speaker).max() ?? 0) + 1
    }

    private var confidenceReviewIsVisible: Bool {
        showConfidenceReview || tutorialStep == .review
    }

    private var currentConfidenceWord: TimedWord? {
        let words = ConfidenceReview.lowConfidenceWords(in: result.words)
        guard words.indices.contains(currentConfidenceIssueIndex) else { return nil }
        return words[currentConfidenceIssueIndex]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            documentControls
                .padding(.horizontal, 30)
                .padding(.top, 18)

            if outputFormat == .timestamped || outputFormat == .srt {
                phraseLengthControl
                    .padding(.horizontal, 30)
                    .padding(.top, 12)
            }

            textArea
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .focusedSceneValue(\.findInTranscriptAction, openSearch)
        .onExitCommand {
            if showSearch {
                closeSearch()
            } else if showConfidenceReview {
                showConfidenceReview = false
            }
        }
        .onAppear {
            speakerWords = result.words
            markdownDraft = result.text
            richTextDraft = TranscriptDraftPreservation.richTextString(
                from: initialRichTextData,
                fallback: result.formatted(as: .rtf, grouping: grouping)
            )
            editedText = TranscriptDraftPreservation.text(
                for: outputFormat,
                markdownDraft: markdownDraft,
                richTextDraft: richTextDraft,
                currentText: result.text
            )
            if richTextData == nil { richTextData = initialRichTextData }
            titleDraft = title
            lastSavedText = editedText
            lastSavedRichTextData = richTextData
            refreshHasEdits()
            updateSearchNavigation()
            refreshRenderedTranscript()
        }
        .onChange(of: title) { _, newTitle in
            if !isRenamingTitle {
                titleDraft = newTitle
            }
        }
        .onChange(of: showSearch) { _, isShown in
            if isShown {
                DispatchQueue.main.async { isSearchFocused = true }
            } else {
                searchText = ""
            }
        }
        .onChange(of: searchText) { _, _ in
            updateSearchNavigation(resetPosition: true)
            refreshRenderedTranscript()
        }
        .onChange(of: searchNavigation.currentIndex) { _, _ in
            refreshRenderedTranscript()
        }
        .onChange(of: editedText) { old, new in
            guard old != new else { return }
            if outputFormat == .markdown {
                markdownDraft = new
            } else if outputFormat == .rtf {
                richTextDraft = new
            }
            refreshHasEdits()
            scheduleAutosave()
            updateSearchNavigation()
            refreshRenderedTranscript()
        }
        .onChange(of: richTextData) { _, _ in
            refreshHasEdits()
            refreshRenderedTranscript()
        }
        .onChange(of: showConfidenceReview) { _, isShown in
            if isShown {
                currentConfidenceIssueIndex = min(
                    currentConfidenceIssueIndex,
                    max(0, lowConfidenceCount - 1)
                )
            }
            refreshRenderedTranscript()
        }
        .onChange(of: currentConfidenceIssueIndex) { _, _ in
            refreshRenderedTranscript()
        }
        .onChange(of: outputFormat) { oldFormat, newFormat in
            resetForFormat(from: oldFormat, to: newFormat)
        }
        .onChange(of: grouping) { _, newGrouping in
            onPresentationChange(outputFormat, newGrouping)
            if !isEditableFormat {
                updateSearchNavigation()
                refreshRenderedTranscript()
            }
        }
        .onDisappear {
            autosaveTask?.cancel()
            persistEditsIfNeeded()
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8 * interfaceZoom) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13 * interfaceZoom, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Find in transcript", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12 * interfaceZoom))
                .focused($isSearchFocused)
                .onSubmit { moveSearch(.next) }
                .onExitCommand(perform: closeSearch)
                .accessibilityLabel("Find in transcript")
            if !trimmedSearchText.isEmpty {
                Text(searchNavigation.positionLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(searchMatchCount == 0 ? .red : .secondary)
                    .fixedSize()
                    .accessibilityLabel(searchNavigation.positionLabel)
            }
            ControlGroup {
                Button { moveSearch(.previous) } label: {
                    Image(systemName: "chevron.up")
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(searchMatchCount == 0)
                .accessibilityLabel("Previous transcript match")
                .help("Previous match")

                Button { moveSearch(.next) } label: {
                    Image(systemName: "chevron.down")
                }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(searchMatchCount == 0)
                .accessibilityLabel("Next transcript match")
                .help("Next match")
            }
            if !searchText.isEmpty {
                Button(action: { searchText = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            Button(action: closeSearch) {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close transcript search")
            .help("Close search (Esc)")
        }
        .padding(.horizontal, 12 * interfaceZoom)
        .padding(.vertical, 8 * interfaceZoom)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var textArea: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    documentHeader
                    Divider()
                        .padding(.top, 18)
                        .padding(.bottom, (isEditing || confidenceReviewIsVisible) ? 12 : 22)

                    if isEditing || confidenceReviewIsVisible {
                        documentContextTools
                            .padding(.bottom, 14)
                    }

                    Group {
                        if isEditableFormat && isEditing {
                            RichTextEditor(
                                text: $editedText,
                                action: $pendingRichTextAction,
                                selectedRange: $editorSelection,
                                canUndo: $canUndo,
                                isEditable: isEditing,
                                searchText: searchText,
                                currentSearchMatchIndex: searchNavigation.currentIndex,
                                allowsRichText: outputFormat == .rtf,
                                initialRTFData: richTextData ?? initialRichTextData,
                                showsConfidenceReview: confidenceReviewIsVisible,
                                currentConfidenceIssueIndex: currentConfidenceIssueIndex,
                                confidenceWords: activeSpeakerWords,
                                speakerAssignmentFallbackText: result.text,
                                onFormattingChange: {
                                    hasEdits = true
                                    scheduleAutosave()
                                },
                                onRichTextChange: {
                                    richTextData = $0
                                    scheduleAutosave()
                                },
                                onSpeakerAssignmentChange: { text, words in
                                    applyPersistedSpeakerAssignment(text: text, words: words)
                                }
                            )
                                .focused($isFocused)
                                .accessibilityLabel(isEditing ? "Transcript editor" : "Transcript")
                                .frame(minHeight: 280)
                        } else {
                            transcriptText(isEditableFormat ? displayText : formattedText)
                        }
                    }
                    .textSelection(.enabled)
                    .accessibilityLabel("Transcript")
                }
                .padding(24)
                .frame(maxWidth: 860, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(0.11), lineWidth: 1)
                }
                .padding(.horizontal, 30)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .onChange(of: readOnlyScrollTargetID) { _, targetID in
                guard !isEditing, let targetID else { return }
                DispatchQueue.main.async {
                    scrollProxy.scrollTo(targetID, anchor: .center)
                }
            }
        }
        .frame(minHeight: 320, maxHeight: .infinity)
    }

    private var documentHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: outputFormat == .srt ? "captions.bubble" : "text.quote")
                .font(.system(size: 18 * interfaceZoom, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 34 * interfaceZoom, height: 34 * interfaceZoom)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                if isRenamingTitle {
                    TextField("Transcript title", text: $titleDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13 * interfaceZoom, weight: .semibold))
                        .focused($isTitleFocused)
                        .onSubmit(completeTitleRename)
                        .onExitCommand(perform: cancelTitleRename)
                        .frame(maxWidth: 420)
                } else {
                    Button(action: beginTitleRename) {
                        Text(title.isEmpty ? "Transcript" : title)
                            .font(.system(size: 13 * interfaceZoom, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .buttonStyle(.plain)
                    .help("Click to rename")
                }
                documentMetadata
            }

            Spacer()

            if hasEdits {
                Label(isSaving ? "Saving…" : "Saved", systemImage: isSaving ? "arrow.triangle.2.circlepath" : "checkmark.circle")
                    .font(.system(size: 11 * interfaceZoom, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.quaternary.opacity(0.7), in: Capsule())
            }
        }
    }

    private var documentMetadata: some View {
        HStack(spacing: 5 * interfaceZoom) {
            Button(action: toggleCountMetric) {
                Text(showsCharacterCount ? characterCountLabel : wordCountLabel)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(showsCharacterCount ? "Show word count" : "Show character count")
            .accessibilityLabel(showsCharacterCount ? "Character count" : "Word count")
            .accessibilityValue(showsCharacterCount ? characterCountLabel : wordCountLabel)

            if let durationText {
                metadataSeparator
                Text(durationText)
            }

            metadataSeparator
            Text(languageName)

            if speakerCount > 0 {
                metadataSeparator
                Text(speakerCount == 1 ? "1 speaker" : "\(speakerCount) speakers")
            }

            metadataSeparator
            Text(outputFormat.rawValue)
        }
        .font(.system(size: 11 * interfaceZoom))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var metadataSeparator: some View {
        Text("·")
            .accessibilityHidden(true)
    }

    private func transcriptText(_ text: String) -> some View {
        Text(renderedTranscript)
            .font(outputFormat == .srt
                  ? .system(size: 12 * interfaceZoom, design: .monospaced)
                  : .system(size: 15 * interfaceZoom))
            .lineSpacing((outputFormat == .srt ? 2 : 5) * interfaceZoom)
            .foregroundStyle(text.isEmpty ? .secondary : .primary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading)
            .overlay(alignment: .topLeading) {
                GeometryReader { proxy in
                    if let targetID = readOnlyScrollTargetID,
                       let offset = readOnlyScrollTargetOffset(forWidth: proxy.size.width) {
                        Color.clear
                            .frame(width: 1, height: 1)
                            .offset(y: offset)
                            .id(targetID)
                            .accessibilityHidden(true)
                    }
                }
            }
    }

    private var readOnlyScrollTargetID: String? {
        guard !isEditing else { return nil }
        if !trimmedSearchText.isEmpty, let index = searchNavigation.currentIndex {
            return "search-\(index)-\(trimmedSearchText)"
        }
        if confidenceReviewIsVisible, lowConfidenceCount > 0 {
            return "confidence-\(currentConfidenceIssueIndex)"
        }
        return nil
    }

    private func readOnlyScrollTargetOffset(forWidth width: CGFloat) -> CGFloat? {
        guard width > 1 else { return nil }
        let renderedText = String(renderedTranscript.characters)

        let targetRange: NSRange?
        if !trimmedSearchText.isEmpty, let index = searchNavigation.currentIndex {
            let ranges = TranscriptSearch.matchRanges(in: renderedText, query: searchText)
            targetRange = ranges.indices.contains(index)
                ? NSRange(ranges[index], in: renderedText)
                : nil
        } else if confidenceReviewIsVisible {
            let ranges = ConfidenceReview.ranges(in: renderedText, words: result.words)
            targetRange = ranges.indices.contains(currentConfidenceIssueIndex)
                ? NSRange(ranges[currentConfidenceIssueIndex], in: renderedText)
                : nil
        } else {
            targetRange = nil
        }

        guard let targetRange else { return nil }
        let fontSize = (outputFormat == .srt ? 12 : 15) * interfaceZoom
        let font = outputFormat == .srt
            ? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            : NSFont.systemFont(ofSize: fontSize)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = (outputFormat == .srt ? 2 : 5) * interfaceZoom

        let storage = NSTextStorage(
            string: renderedText,
            attributes: [
                .font: font,
                .paragraphStyle: paragraphStyle
            ]
        )
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(
            size: NSSize(width: width, height: .greatestFiniteMagnitude)
        )
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)

        let glyphRange = layoutManager.glyphRange(
            forCharacterRange: targetRange,
            actualCharacterRange: nil
        )
        return layoutManager.boundingRect(
            forGlyphRange: glyphRange,
            in: container
        ).midY
    }

    private var copyButton: some View {
        Button(action: copyTranscript) {
            Label(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                .font(.system(size: 13 * interfaceZoom, weight: .medium))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.regular)
        .tint(didCopy ? .green : .accentColor)
        .fixedSize()
        .accessibilityLabel(didCopy ? "Transcript copied" : "Copy transcript to clipboard")
        .accessibilityHint("Copies the current transcript text to the clipboard.")
        .help("Copy transcript to clipboard")
    }

    private var formattingButtons: some View {
        HStack(spacing: 4) {
            formatButton("bold", label: "Bold", action: .bold)
            formatButton("italic", label: "Italic", action: .italic)
            if outputFormat == .rtf {
                formatButton("underline", label: "Underline", action: .underline)
            }
        }
    }

    private func formatButton(_ symbol: String, label: String, action: RichTextAction) -> some View {
        Button {
            applyFormatting(action)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13 * interfaceZoom, weight: .semibold))
                .frame(width: 26 * interfaceZoom, height: 26 * interfaceZoom)
        }
        .modifier(AdaptiveGlassButtonStyle())
        .buttonBorderShape(.roundedRectangle(radius: 7))
        .popButtonPressEffect()
        .accessibilityLabel(label)
        .help(label)
    }

    private func applyFormatting(_ action: RichTextAction) {
        pendingRichTextAction = action
    }

    private func highlightedTranscript(_ text: String) -> AttributedString {
        var attributed: AttributedString
        if outputFormat == .markdown {
            attributed = (try? AttributedString(
                markdown: text,
                options: .init(
                    interpretedSyntax: .full,
                    failurePolicy: .returnPartiallyParsedIfPossible
                )
            )) ?? AttributedString(text)
        } else if outputFormat == .rtf,
                  let data = richTextData ?? initialRichTextData,
                  let richText = NSAttributedString(rtf: data, documentAttributes: nil),
                  let bridged = try? AttributedString(richText, including: \.appKit) {
            attributed = bridged
        } else {
            attributed = AttributedString(text)
        }
        if confidenceReviewIsVisible {
            ConfidenceReview.applyHighlights(
                to: &attributed,
                words: result.words,
                currentIssueIndex: currentConfidenceIssueIndex
            )
        }
        TranscriptSearch.applyHighlights(
            to: &attributed,
            query: searchText,
            currentMatchIndex: searchNavigation.currentIndex
        )
        return attributed
    }

    @ViewBuilder
    private var documentControls: some View {
        if #available(macOS 26.0, *) {
            documentControlsContent
        } else {
            documentControlsContent
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.07), radius: 12, y: 5)
        }
    }

    private var documentControlsContent: some View {
        VStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                wideDocumentToolbar
                compactDocumentToolbar
            }

            if showSearch {
                Divider()

                HStack {
                    Spacer(minLength: 0)
                    searchBar
                        .frame(minWidth: 260 * interfaceZoom, maxWidth: 430 * interfaceZoom)
                }
            }
        }
        .padding(10 * interfaceZoom)
    }

    private var wideDocumentToolbar: some View {
        HStack(spacing: 8 * interfaceZoom) {
            formatSelector
                .layoutPriority(1)
            exportButton

            Spacer(minLength: 4 * interfaceZoom)

            if lowConfidenceCount > 0 {
                reviewButton
            }

            if isEditableFormat {
                editButton
            }

            searchButton
            copyButton
        }
    }

    private var compactDocumentToolbar: some View {
        HStack(spacing: 8 * interfaceZoom) {
            formatMenu
            exportButton

            Spacer(minLength: 4 * interfaceZoom)

            copyButton

            Menu {
                if isEditableFormat {
                    Button(isEditing ? "Done Editing" : "Edit Transcript") {
                        toggleEditing()
                    }
                }
                Button("Find in Transcript…") {
                    openSearch()
                }
                if lowConfidenceCount > 0 {
                    Button(
                        confidenceReviewIsVisible
                            ? "Finish Confidence Review"
                            : "Review \(lowConfidenceCount) Uncertain Words"
                    ) {
                        toggleConfidenceReview()
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 18 * interfaceZoom, height: 18 * interfaceZoom)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .help("More transcript actions")
            .accessibilityLabel("More transcript actions")
        }
    }

    private var exportButton: some View {
        Button {
            onSave(displayText, outputFormat, richTextData)
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
                .font(.system(size: 13 * interfaceZoom))
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .help("Export in the selected format")
        .accessibilityHint("Exports the current transcript in the selected format.")
        .tutorialTarget(.export)
    }

    private var editButton: some View {
        Button(action: toggleEditing) {
            Image(systemName: isEditing ? "checkmark" : "pencil")
                .font(.system(size: 13 * interfaceZoom, weight: .medium))
                .frame(width: 18 * interfaceZoom, height: 18 * interfaceZoom)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .help(isEditing ? "Done editing" : "Edit transcript")
        .accessibilityLabel(isEditing ? "Done editing transcript" : "Edit transcript")
    }

    private var reviewButton: some View {
        Button(action: toggleConfidenceReview) {
            Label("Review \(lowConfidenceCount)", systemImage: "exclamationmark.triangle")
                .font(.system(size: 12 * interfaceZoom, weight: .medium))
                .monospacedDigit()
        }
        .buttonStyle(.bordered)
        .tint(confidenceReviewIsVisible ? .orange : .accentColor)
        .fixedSize()
        .help("Review words below 72% confidence")
        .accessibilityLabel(
            confidenceReviewIsVisible
                ? "Finish confidence review"
                : "Review \(lowConfidenceCount) uncertain words"
        )
    }

    private var searchButton: some View {
        Button(action: showSearch ? closeSearch : openSearch) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13 * interfaceZoom, weight: .medium))
                .frame(width: 18 * interfaceZoom, height: 18 * interfaceZoom)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .help("Find in transcript (⌘F)")
        .accessibilityLabel(showSearch ? "Close transcript search" : "Find in transcript")
    }

    private var editingTools: some View {
        HStack(spacing: 8) {
            if isEditableFormat {
                formattingButtons

                Divider()
                    .frame(height: 22)
            }

            Button(action: undo) {
                Image(systemName: "arrow.uturn.backward")
            }
            .modifier(AdaptiveGlassButtonStyle())
            .popButtonPressEffect()
            .disabled(!canUndo)
            .help("Undo edit")
            .accessibilityLabel("Undo transcript edit")

            Button(action: resetEdits) {
                Image(systemName: "arrow.counterclockwise")
            }
            .modifier(AdaptiveGlassButtonStyle())
            .popButtonPressEffect()
            .disabled(!hasEdits)
            .help("Reset to original")
            .accessibilityLabel("Reset transcript to original")
        }
    }

    private var speakerAssignmentMenu: some View {
        Menu {
            Button(action: {}) {
                Label(speakerAssignmentPrompt, systemImage: "info.circle")
            }
            .disabled(true)

            Divider()

            ForEach(availableSpeakerIDs, id: \.self) { speakerID in
                Button {
                    assignSelectedText(to: speakerID)
                } label: {
                    if selectedSpeakerIDs == [speakerID] {
                        Label("Speaker \(speakerID)", systemImage: "checkmark")
                    } else {
                        Text("Speaker \(speakerID)")
                    }
                }
                .disabled(speakerActionsUnavailable)
            }

            if !availableSpeakerIDs.isEmpty {
                Divider()
            }

            Button {
                assignSelectedText(to: nextSpeakerID)
            } label: {
                Label("Create Speaker \(nextSpeakerID)", systemImage: "person.badge.plus")
            }
            .disabled(speakerActionsUnavailable)

            Button {
                assignSelectedText(to: nil)
            } label: {
                Label("Remove Speaker Assignment", systemImage: "person.crop.circle.badge.minus")
            }
            .disabled(speakerActionsUnavailable)
        } label: {
            Label(speakerAssignmentLabel, systemImage: "person.2")
                .font(.system(size: 12 * interfaceZoom, weight: .medium))
        }
        .modifier(AdaptiveGlassButtonStyle())
        .fixedSize()
        .help(speakerAssignmentHelp)
        .accessibilityLabel("Assign selected text to a speaker")
        .accessibilityValue("\(selectedSpeakerWordIndices.count) selected words")
        .accessibilityHint(speakerAssignmentHelp)
    }

    private var speakerAssignmentLabel: String {
        if selectedSpeakerIDs.count == 1, let speaker = selectedSpeakerIDs.first {
            return "Speaker \(speaker)"
        }
        return "Assign speaker"
    }

    private var speakerAssignmentHelp: String {
        if !speakerLayoutIsIntact {
            return "Reset transcript edits before changing speaker assignments"
        }
        if editorSelection.length == 0 {
            return "Select transcript words, then choose their speaker"
        }
        if selectedSpeakerWordIndices.isEmpty {
            return "The selection does not contain timed transcript words"
        }
        return "Assign the selected words to a speaker"
    }

    private var speakerAssignmentPrompt: String {
        if activeSpeakerWords.isEmpty {
            return "This transcript has no word timings"
        }
        if !speakerLayoutIsIntact {
            return "Reset transcript edits before assigning speakers"
        }
        return "Applies to the selected transcript words"
    }

    private var speakerActionsUnavailable: Bool {
        activeSpeakerWords.isEmpty || !speakerLayoutIsIntact
    }

    private var documentContextTools: some View {
        VStack(alignment: .leading, spacing: 8 * interfaceZoom) {
            if isEditing {
                HStack(spacing: 10 * interfaceZoom) {
                    Label(
                        outputFormat == .markdown ? "Editing Markdown source" : "Editing Rich Text",
                        systemImage: outputFormat == .markdown ? "chevron.left.forwardslash.chevron.right" : "textformat"
                    )
                    .font(.system(size: 12 * interfaceZoom, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()

                    Spacer(minLength: 8 * interfaceZoom)
                    editingTools
                        .layoutPriority(1)
                }
                .padding(.horizontal, 2 * interfaceZoom)
                .padding(.vertical, 2 * interfaceZoom)

                speakerCorrectionBar
            }

            if confidenceReviewIsVisible, lowConfidenceCount > 0 {
                confidenceReviewBar
            }
        }
    }

    private var speakerCorrectionBar: some View {
        HStack(spacing: 10 * interfaceZoom) {
            Label("Speaker correction", systemImage: "person.2")
                .font(.system(size: 12 * interfaceZoom, weight: .semibold))
                .foregroundStyle(.secondary)

            Text(speakerLayoutIsIntact
                 ? "Select transcript words, then assign their speaker."
                 : "Reset transcript edits before changing speaker assignments.")
                .font(.system(size: 11 * interfaceZoom))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 8 * interfaceZoom)

            speakerAssignmentMenu
        }
        .padding(.horizontal, 10 * interfaceZoom)
        .padding(.vertical, 8 * interfaceZoom)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.accentColor.opacity(0.16), lineWidth: 1)
        }
    }

    private var confidenceReviewBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10 * interfaceZoom) {
                confidenceReviewSummary
                Spacer(minLength: 8 * interfaceZoom)
                confidenceReviewNavigation
            }
            VStack(alignment: .leading, spacing: 8 * interfaceZoom) {
                confidenceReviewSummary
                confidenceReviewNavigation
            }
        }
        .padding(.horizontal, 10 * interfaceZoom)
        .padding(.vertical, 8 * interfaceZoom)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.orange.opacity(0.22), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .tutorialTarget(.confidence)
    }

    private var confidenceReviewSummary: some View {
        HStack(spacing: 8 * interfaceZoom) {
            Label("Review uncertain words", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12 * interfaceZoom, weight: .semibold))
                .foregroundStyle(.orange)

            Text("\(currentConfidenceIssueIndex + 1) of \(lowConfidenceCount)")
                .font(.system(size: 11 * interfaceZoom).monospacedDigit())
                .foregroundStyle(.secondary)

            if let currentConfidenceWord {
                Text("“\(currentConfidenceWord.w.trimmingCharacters(in: .whitespacesAndNewlines))”")
                    .font(.system(size: 12 * interfaceZoom, weight: .medium))
                    .lineLimit(1)
                Text("\(Int((currentConfidenceWord.conf * 100).rounded()))% confidence")
                    .font(.system(size: 11 * interfaceZoom).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    private var confidenceReviewNavigation: some View {
        HStack(spacing: 8 * interfaceZoom) {
            ControlGroup {
                Button { moveConfidenceReview(.previous) } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("Previous uncertain word")
                .help("Previous uncertain word")

                Button { moveConfidenceReview(.next) } label: {
                    Image(systemName: "chevron.right")
                }
                .accessibilityLabel("Next uncertain word")
                .help("Next uncertain word")
            }

            Button("Done") {
                showConfidenceReview = false
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Finish confidence review")
        }
    }

    @ViewBuilder
    private var formatSelector: some View {
        Picker("Format", selection: $outputFormat) {
            ForEach(OutputFormat.allCases, id: \.self) { format in
                Text(format.rawValue).tag(format)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
        .font(.system(size: 13 * interfaceZoom))
        .frame(
            minWidth: 300 * interfaceZoom,
            idealWidth: 340 * interfaceZoom,
            maxWidth: 360 * interfaceZoom
        )
        .accessibilityLabel("Transcript format")
    }

    private var formatMenu: some View {
        Menu {
            ForEach(OutputFormat.allCases, id: \.self) { format in
                Button {
                    outputFormat = format
                } label: {
                    if outputFormat == format {
                        Label(format.rawValue, systemImage: "checkmark")
                    } else {
                        Text(format.rawValue)
                    }
                }
            }
        } label: {
            Label(outputFormat.rawValue, systemImage: "textformat")
                .font(.system(size: 13 * interfaceZoom))
        }
        .modifier(AdaptiveGlassButtonStyle())
        .fixedSize()
        .accessibilityLabel("Transcript format")
        .accessibilityValue(outputFormat.rawValue)
    }

    private var phraseLengthControl: some View {
        HStack(spacing: 10) {
            Label("Phrase length", systemImage: "text.word.spacing")
                .font(.system(size: 11 * interfaceZoom))
                .foregroundStyle(.secondary)
                .fixedSize()

            Slider(value: $grouping, in: 0...1)
                .accessibilityLabel("Phrase length")
                .accessibilityValue(phraseLengthLabel)

            Text(phraseLengthLabel)
                .font(.system(size: 11 * interfaceZoom))
                .foregroundStyle(.secondary)
                .frame(width: 58 * interfaceZoom, alignment: .trailing)
        }
        .frame(maxWidth: 620, alignment: .leading)
    }

    private var wordCount: Int {
        displayText.split(whereSeparator: { $0.isWhitespace }).count
    }

    private var characterCount: Int {
        displayText.count
    }

    private var wordCountLabel: String {
        wordCount == 1 ? "1 word" : "\(wordCount) words"
    }

    private var characterCountLabel: String {
        characterCount == 1 ? "1 character" : "\(characterCount) characters"
    }

    private var phraseLengthLabel: String {
        switch grouping {
        case ..<0.34: return "Short"
        case 0.67...: return "Long"
        default: return "Medium"
        }
    }

    private func openSearch() {
        showSearch = true
        DispatchQueue.main.async {
            isSearchFocused = true
        }
    }

    private func closeSearch() {
        showSearch = false
        isSearchFocused = false
    }

    private func moveSearch(_ direction: TranscriptSearchDirection) {
        searchNavigation.move(direction)
    }

    private func updateSearchNavigation(resetPosition: Bool = false) {
        if resetPosition {
            searchNavigation = TranscriptSearchNavigation()
        }
        searchNavigation.updateMatchCount(searchMatchCount)
    }

    private func toggleCountMetric() {
        showsCharacterCount.toggle()
    }

    private func toggleConfidenceReview() {
        showConfidenceReview.toggle()
        if showConfidenceReview {
            currentConfidenceIssueIndex = min(
                currentConfidenceIssueIndex,
                max(0, lowConfidenceCount - 1)
            )
        }
    }

    private func moveConfidenceReview(_ direction: TranscriptSearchDirection) {
        guard lowConfidenceCount > 0 else { return }
        switch direction {
        case .previous:
            currentConfidenceIssueIndex =
                (currentConfidenceIssueIndex - 1 + lowConfidenceCount) % lowConfidenceCount
        case .next:
            currentConfidenceIssueIndex =
                (currentConfidenceIssueIndex + 1) % lowConfidenceCount
        }
    }

    private func resetForFormat(from oldFormat: OutputFormat, to newFormat: OutputFormat) {
        guard oldFormat != newFormat else { return }
        autosaveTask?.cancel()
        persistEditsIfNeeded()
        if oldFormat == .markdown {
            markdownDraft = editedText
        } else if oldFormat == .rtf {
            richTextDraft = editedText
        }
        isEditing = false
        let preservedDraft = TranscriptDraftPreservation.preserve(
            text: editedText,
            richTextData: richTextData
        )
        richTextData = preservedDraft.richTextData
        editedText = TranscriptDraftPreservation.text(
            for: newFormat,
            markdownDraft: markdownDraft,
            richTextDraft: richTextDraft,
            currentText: preservedDraft.text
        )
        refreshHasEdits()
        canUndo = false
        onPresentationChange(newFormat, grouping)
        updateSearchNavigation(resetPosition: true)
        refreshRenderedTranscript()
    }

    private func toggleEditing() {
        isEditing.toggle()
        if isEditing && editedText.isEmpty {
            editedText = outputFormat == .rtf
                ? result.formatted(as: .rtf, grouping: grouping)
                : originalText
        }
        if isEditing {
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }

    private func beginTitleRename() {
        titleDraft = title
        isRenamingTitle = true
        DispatchQueue.main.async {
            isTitleFocused = true
        }
    }

    private func completeTitleRename() {
        let trimmedTitle = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            cancelTitleRename()
            return
        }
        onRename(trimmedTitle)
        isRenamingTitle = false
    }

    private func cancelTitleRename() {
        titleDraft = title
        isRenamingTitle = false
    }

    private func undo() {
        pendingRichTextAction = .undo
    }

    private func assignSelectedText(to speaker: Int?) {
        guard !speakerActionsUnavailable else { return }
        pendingRichTextAction = .assignSelectedTextToSpeaker(speaker)
    }

    private func applyPersistedSpeakerAssignment(text: String, words: [TimedWord]) {
        editedText = text
        speakerWords = words
        if outputFormat == .markdown {
            markdownDraft = text
        } else if outputFormat == .rtf {
            richTextDraft = text
        }
        richTextData = nil
        lastSavedText = text
        lastSavedRichTextData = nil
        onPersistSpeakerAssignments(text, words)
        refreshHasEdits()
        updateSearchNavigation()
        refreshRenderedTranscript()
    }

    private func resetEdits() {
        let resetText = outputFormat == .rtf
            ? TranscriptionResult(
                text: originalText,
                words: originalWords,
                frameSec: result.frameSec
            ).formatted(as: .rtf, grouping: grouping)
            : originalText
        if activeSpeakerWords != originalWords {
            pendingRichTextAction = .assignSpeaker(
                SpeakerTextAssignment(
                    previousText: editedText,
                    replacementText: resetText,
                    previousSelection: editorSelection,
                    replacementSelection: NSRange(location: resetText.utf16.count, length: 0),
                    previousWords: activeSpeakerWords,
                    replacementWords: originalWords
                )
            )
        } else {
            pendingRichTextAction = .replaceAll(resetText)
        }
        richTextData = nil
        refreshHasEdits()
    }

    private func copyTranscript() {
        onCopy(displayText)
        didCopy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            didCopy = false
        }
    }

    private func scheduleAutosave() {
        isSaving = true
        autosaveTask?.cancel()
        autosaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            persistEditsIfNeeded()
        }
    }

    private func persistEditsIfNeeded() {
        guard editedText != lastSavedText || richTextData != lastSavedRichTextData else {
            isSaving = false
            return
        }
        onPersistEdits(editedText, richTextData)
        lastSavedText = editedText
        lastSavedRichTextData = richTextData
        isSaving = false
    }

    private func refreshHasEdits() {
        hasEdits = editedText != originalText
            || richTextData != nil
            || activeSpeakerWords != originalWords
    }

    private func refreshRenderedTranscript() {
        let text = isEditableFormat ? editedText : formattedText
        renderedTranscript = highlightedTranscript(text)
    }
}

struct TranscriptEditableDraft: Equatable {
    let text: String
    let richTextData: Data?
}

enum TranscriptDraftPreservation {
    static func preserve(text: String, richTextData: Data?) -> TranscriptEditableDraft {
        TranscriptEditableDraft(text: text, richTextData: richTextData)
    }

    static func text(
        for format: OutputFormat,
        markdownDraft: String,
        richTextDraft: String,
        currentText: String
    ) -> String {
        switch format {
        case .markdown:
            return markdownDraft
        case .rtf:
            return richTextDraft
        case .timestamped, .srt:
            return currentText
        }
    }

    static func richTextString(from data: Data?, fallback: String) -> String {
        guard let data,
              let attributed = NSAttributedString(rtf: data, documentAttributes: nil) else {
            return fallback
        }
        return attributed.string
    }
}

private struct AdaptiveGlassButtonStyle: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}
