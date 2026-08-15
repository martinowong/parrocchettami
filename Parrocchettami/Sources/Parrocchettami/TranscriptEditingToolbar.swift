import SwiftUI

struct SpeakerAssignmentToolbarState: Equatable {
    let availableSpeakerIDs: [Int]
    let selectedSpeakerIDs: Set<Int>
    let selectedWordCount: Int
    let nextSpeakerID: Int
    let actionsAreUnavailable: Bool
    let prompt: String
    let help: String

    var label: String {
        if selectedSpeakerIDs.count == 1, let speaker = selectedSpeakerIDs.first {
            return "Speaker \(speaker)"
        }
        return "Assign speaker"
    }
}

struct TranscriptEditingToolbar: View {
    @Environment(\.interfaceZoom) private var interfaceZoom

    let outputFormat: OutputFormat
    let speakerAssignment: SpeakerAssignmentToolbarState?
    let canUndo: Bool
    let hasEdits: Bool
    let hasMarkdownIssues: Bool
    let onFormat: (EditorFormattingStyle) -> Void
    let onUndo: () -> Void
    let onReset: () -> Void
    let onRepairMarkdown: () -> Void
    let onAssignSpeaker: (Int?) -> Void

    var body: some View {
        HStack(spacing: 10 * interfaceZoom) {
            Label(
                outputFormat == .markdown ? "Editing Markdown" : "Editing Rich Text",
                systemImage: outputFormat == .markdown
                    ? "chevron.left.forwardslash.chevron.right"
                    : "textformat"
            )
            .font(.system(size: 12 * interfaceZoom, weight: .medium))
            .foregroundStyle(.secondary)
            .fixedSize()

            Spacer(minLength: 8 * interfaceZoom)

            if let speakerAssignment {
                speakerMenu(speakerAssignment)
            }

            HStack(spacing: 8) {
                formattingButtons

                Divider()
                    .frame(height: 22)

                if hasMarkdownIssues {
                    toolbarButton(
                        symbol: "wrench.and.screwdriver",
                        label: "Review Markdown issues",
                        action: onRepairMarkdown
                    )
                }

                toolbarButton(symbol: "arrow.uturn.backward", label: "Undo transcript edit", action: onUndo)
                    .disabled(!canUndo)

                toolbarButton(symbol: "arrow.counterclockwise", label: "Reset transcript to original", action: onReset)
                    .disabled(!hasEdits)
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 2 * interfaceZoom)
        .padding(.vertical, 2 * interfaceZoom)
    }

    private var formattingButtons: some View {
        HStack(spacing: 4) {
            formatButton("bold", label: "Bold", style: .bold)
            formatButton("italic", label: "Italic", style: .italic)
            if outputFormat == .rtf {
                formatButton("underline", label: "Underline", style: .underline)
            }
        }
    }

    private func formatButton(
        _ symbol: String,
        label: String,
        style: EditorFormattingStyle
    ) -> some View {
        toolbarButton(symbol: symbol, label: label) {
            onFormat(style)
        }
        .buttonBorderShape(.roundedRectangle(radius: 7))
    }

    private func toolbarButton(
        symbol: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .appIcon(.control, weight: .semibold)
                .frame(width: 28 * interfaceZoom, height: 28 * interfaceZoom)
        }
        .modifier(AdaptiveGlassButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    private func speakerMenu(_ state: SpeakerAssignmentToolbarState) -> some View {
        Menu {
            Button(action: {}) {
                Label(state.prompt, systemImage: "info.circle")
            }
            .disabled(true)

            Divider()

            ForEach(state.availableSpeakerIDs, id: \.self) { speakerID in
                Button {
                    onAssignSpeaker(speakerID)
                } label: {
                    if state.selectedSpeakerIDs.count == 1,
                       state.selectedSpeakerIDs.contains(speakerID) {
                        Label("Speaker \(speakerID)", systemImage: "checkmark")
                    } else {
                        Text("Speaker \(speakerID)")
                    }
                }
                .disabled(state.actionsAreUnavailable)
            }

            if !state.availableSpeakerIDs.isEmpty {
                Divider()
            }

            Button {
                onAssignSpeaker(state.nextSpeakerID)
            } label: {
                Label("Create Speaker \(state.nextSpeakerID)", systemImage: "person.badge.plus")
            }
            .disabled(state.actionsAreUnavailable)

            Button {
                onAssignSpeaker(nil)
            } label: {
                Label("Remove Speaker Assignment", systemImage: "person.crop.circle.badge.minus")
            }
            .disabled(state.actionsAreUnavailable)
        } label: {
            Label(state.label, systemImage: "person.2")
                .font(.system(size: 12 * interfaceZoom, weight: .medium))
        }
        .modifier(AdaptiveGlassButtonStyle())
        .fixedSize()
        .help(state.help)
        .accessibilityLabel("Assign selected text to a speaker")
        .accessibilityValue("\(state.selectedWordCount) selected words")
        .accessibilityHint(state.help)
    }
}

struct TranscriptConfidenceReviewBar: View {
    @Environment(\.interfaceZoom) private var interfaceZoom

    let currentIssueIndex: Int
    let issueCount: Int
    let currentWord: TimedWord?
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onDone: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10 * interfaceZoom) {
                summary
                Spacer(minLength: 8 * interfaceZoom)
                navigation
            }
            VStack(alignment: .leading, spacing: 8 * interfaceZoom) {
                summary
                navigation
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

    private var summary: some View {
        HStack(spacing: 8 * interfaceZoom) {
            Label("Review uncertain words", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12 * interfaceZoom, weight: .semibold))
                .foregroundStyle(.orange)

            Text("\(min(currentIssueIndex + 1, issueCount)) of \(issueCount)")
                .font(.system(size: 11 * interfaceZoom).monospacedDigit())
                .foregroundStyle(.secondary)

            if let currentWord {
                Text("“\(currentWord.w.trimmingCharacters(in: .whitespacesAndNewlines))”")
                    .font(.system(size: 12 * interfaceZoom, weight: .medium))
                    .lineLimit(1)
                Text("\(Int((currentWord.conf * 100).rounded()))% confidence")
                    .font(.system(size: 11 * interfaceZoom).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    private var navigation: some View {
        HStack(spacing: 8 * interfaceZoom) {
            ControlGroup {
                Button(action: onPrevious) {
                    Image(systemName: "chevron.left")
                        .appIcon(.control, weight: .semibold)
                }
                .accessibilityLabel("Previous uncertain word")
                .help("Previous uncertain word")

                Button(action: onNext) {
                    Image(systemName: "chevron.right")
                        .appIcon(.control, weight: .semibold)
                }
                .accessibilityLabel("Next uncertain word")
                .help("Next uncertain word")
            }

            Button("Done", action: onDone)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Finish confidence review")
        }
    }
}
