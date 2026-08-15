#if DEBUG
import AppKit
import SwiftUI

struct DesignGraphEditorStates: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            DesignGraphEditorNode(
                id: "markdown-rendered",
                title: "Rendered Markdown",
                subtitle: "Syntax is source-backed but visually suppressed; use the live controls.",
                initialText: "# Interview notes\n\nA **decisive moment** with _useful context_, `inline code`, and [a source](https://example.com)."
            )

            DesignGraphEditorNode(
                id: "markdown-malformed",
                title: "Malformed Markdown",
                subtitle: "Unmatched syntax remains literal instead of guessing and damaging the source.",
                initialText: "The valid **emphasis** renders. This unmatched **marker remains visible."
            )

            DesignGraphEditorNode(
                id: "markdown-repairable",
                title: "Repairable Markdown",
                subtitle: "The production toolbar flags duplicated markers and repairs only the unambiguous corruption.",
                initialText: "An old editor produced ****duplicated bold markers**** without changing these words."
            )

            DesignGraphNodeCard(
                id: "speaker-contextual",
                title: "Contextual speaker assignment",
                subtitle: "No reserved row: the menu occupies the existing toolbar only while text is selected.",
                tags: ["selection", "speaker", "toolbar"]
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    productionToolbar(speakerAssignment: nil)
                    productionToolbar(speakerAssignment: speakerAssignmentState)
                }
            }

            DesignGraphNodeCard(
                id: "editor-scrolled",
                title: "Scrolled editor",
                subtitle: "The toolbar stays pinned while the native text scroller owns document movement.",
                tags: ["scroll", "fixed-toolbar"]
            ) {
                VStack(spacing: 0) {
                    productionToolbar(speakerAssignment: nil)
                    Divider()
                    ScrollView {
                        Text(Array(repeating: "Editing remains stable while scrolling through a long transcript.", count: 18).joined(separator: "\n\n"))
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                    .frame(height: 180)
                }
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.1)))
            }

            DesignGraphNodeCard(
                id: "confidence-review",
                title: "Editing with confidence review",
                subtitle: "The fixed production editor toolbar and uncertainty controls coexist without moving the document.",
                tags: ["editor", "confidence", "combined-state"]
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    productionToolbar(speakerAssignment: speakerAssignmentState)
                    TranscriptConfidenceReviewBar(
                        currentIssueIndex: 1,
                        issueCount: 4,
                        currentWord: TimedWord(w: "fifteen", start: 1.7, end: 2.1, conf: 0.61),
                        onPrevious: {},
                        onNext: {},
                        onDone: {}
                    )
                }
            }
        }
    }

    private var speakerAssignmentState: SpeakerAssignmentToolbarState {
        SpeakerAssignmentToolbarState(
            availableSpeakerIDs: [1, 2],
            selectedSpeakerIDs: [2],
            selectedWordCount: 7,
            nextSpeakerID: 3,
            actionsAreUnavailable: false,
            prompt: "Applies to the selected transcript words",
            help: "Assign the selected words to a speaker"
        )
    }

    private func productionToolbar(
        speakerAssignment: SpeakerAssignmentToolbarState?
    ) -> some View {
        TranscriptEditingToolbar(
            outputFormat: .markdown,
            speakerAssignment: speakerAssignment,
            canUndo: true,
            hasEdits: true,
            hasMarkdownIssues: false,
            onFormat: { _ in },
            onUndo: {},
            onReset: {},
            onRepairMarkdown: {},
            onAssignSpeaker: { _ in }
        )
        .padding(10)
        .background(.bar, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct DesignGraphEditorNode: View {
    let id: String
    let title: String
    let subtitle: String
    let initialText: String

    @State private var text: String
    @State private var action: RichTextAction?
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var canUndo = false

    init(id: String, title: String, subtitle: String, initialText: String) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.initialText = initialText
        _text = State(initialValue: initialText)
    }

    var body: some View {
        DesignGraphNodeCard(id: id, title: title, subtitle: subtitle, tags: ["editor", "interactive"]) {
            VStack(spacing: 0) {
                TranscriptEditingToolbar(
                    outputFormat: .markdown,
                    speakerAssignment: selection.length > 0 ? speakerAssignment : nil,
                    canUndo: canUndo,
                    hasEdits: text != initialText,
                    hasMarkdownIssues: MarkdownRepair.plan(for: text).hasIssues,
                    onFormat: { style in
                        action = .format(style, selection: selection)
                    },
                    onUndo: { action = .undo },
                    onReset: { action = .replaceAll(initialText) },
                    onRepairMarkdown: {
                        let plan = MarkdownRepair.plan(for: text)
                        if plan.hasAutomaticRepairs {
                            action = .replaceAll(plan.repairedText)
                        }
                    },
                    onAssignSpeaker: { _ in }
                )
                .padding(10)
                .background(.bar)

                Divider()

                RichTextEditor(
                    text: $text,
                    action: $action,
                    selectedRange: $selection,
                    canUndo: $canUndo,
                    isEditable: true,
                    searchText: "",
                    currentSearchMatchIndex: nil,
                    allowsRichText: false,
                    initialRTFData: nil,
                    showsConfidenceReview: false,
                    currentConfidenceIssueIndex: nil,
                    confidenceWords: [],
                    speakerAssignmentFallbackText: initialText,
                    onFormattingChange: {},
                    onRichTextChange: { _ in },
                    onSpeakerAssignmentChange: { _, _ in }
                )
                .padding(14)
                .frame(height: 190)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.1)))
        }
    }

    private var speakerAssignment: SpeakerAssignmentToolbarState {
        SpeakerAssignmentToolbarState(
            availableSpeakerIDs: [1, 2],
            selectedSpeakerIDs: [1],
            selectedWordCount: 3,
            nextSpeakerID: 3,
            actionsAreUnavailable: false,
            prompt: "Applies to the selected transcript words",
            help: "Assign the selected words to a speaker"
        )
    }
}

#endif
