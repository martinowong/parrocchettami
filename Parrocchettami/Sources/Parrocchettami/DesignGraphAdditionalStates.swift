#if DEBUG
import SwiftUI

@MainActor
struct DesignGraphScreenStates: View {
    @StateObject private var recorder = AudioRecorder.designGraphFixture(.idle)
    @State private var outputFormat = OutputFormat.markdown
    @State private var grouping = 0.5

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            inputScreenNode(
                id: "screen-input-wide",
                title: "New transcription — wide",
                width: 920
            )
            inputScreenNode(
                id: "screen-input-compact",
                title: "New transcription — compact",
                width: 500
            )

            DesignGraphNodeCard(
                id: "screen-progress",
                title: "Transcription screen",
                subtitle: "Full detail-area composition during a long transcription.",
                tags: ["screen", "progress"]
            ) {
                screenFrame(width: 720) {
                    TranscriptionProgressView(
                        fileName: "Customer interview — August.m4a",
                        audioDuration: 2_733,
                        phase: .transcribingSection(3, 8),
                        progress: 0.375,
                        onCancel: {}
                    )
                    .padding(30)
                }
            }

            DesignGraphNodeCard(
                id: "screen-result",
                title: "Transcript result screen",
                subtitle: "Production result view at a realistic document size.",
                tags: ["screen", "result", "production-view"]
            ) {
                screenFrame(width: 920) {
                    TranscriptView(
                        result: Self.result,
                        originalText: Self.result.text,
                        originalWords: Self.result.words,
                        title: "Customer interview",
                        durationText: "12m 18s",
                        languageName: "English",
                        initialRichTextData: nil,
                        outputFormat: $outputFormat,
                        grouping: $grouping,
                        onCopy: { _ in },
                        onSave: { _, _, _ in },
                        onRename: { _ in },
                        onPersistEdits: { _, _, _ in nil },
                        onPersistSpeakerAssignments: { _, _ in nil },
                        onPresentationChange: { _, _ in }
                    )
                    .frame(height: 440)
                }
            }
        }
    }

    private func inputScreenNode(
        id: String,
        title: String,
        width: CGFloat
    ) -> some View {
        DesignGraphNodeCard(
            id: id,
            title: title,
            subtitle: "The production input workspace inside its real page hierarchy.",
            tags: ["screen", width < 600 ? "compact" : "wide"]
        ) {
            screenFrame(width: width) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("New transcription")
                                .font(.largeTitle.bold())
                            Label("All processing stays on this Mac", systemImage: "lock")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        InputWorkspace(
                            recorder: recorder,
                            isReady: true,
                            isTranscribing: false,
                            elapsedTime: 0,
                            onChooseFile: {},
                            onToggleRecording: {},
                            onStopRecording: {},
                            onDiscardRecording: {},
                            onDropFile: { _ in },
                            onDropError: { _ in }
                        )
                    }
                    .padding(30)
                }
                .frame(height: width < 600 ? 610 : 380)
            }
        }
    }

    private func screenFrame<Content: View>(
        width: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(width: width, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.12))
            }
    }

    private static let result = TranscriptionResult(
        text: "**Speaker 1**\n\nWe should test the full document, not only isolated controls.\n\n**Speaker 2**\n\nAgreed. The compact window matters too.",
        words: [
            TimedWord(w: "We", start: 0, end: 0.2, conf: 0.98, speaker: 1),
            TimedWord(w: "should", start: 0.2, end: 0.4, conf: 0.97, speaker: 1),
            TimedWord(w: "test", start: 0.4, end: 0.7, conf: 0.64, speaker: 1),
            TimedWord(w: "Agreed.", start: 1.2, end: 1.6, conf: 0.92, speaker: 2)
        ],
        frameSec: 0.08
    )
}

struct DesignGraphHistoryStates: View {
    @State private var query = "roadmap"

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            DesignGraphNodeCard(
                id: "history-empty",
                title: "Empty history",
                subtitle: "The sidebar now explains the empty section instead of showing a blank region.",
                tags: ["history", "empty"]
            ) {
                historyPanel(query: "") {
                    HistorySidebarEmptyState(isSearching: false)
                }
            }

            DesignGraphNodeCard(
                id: "history-no-results",
                title: "No search results",
                subtitle: "Search has a distinct empty result state.",
                tags: ["history", "search", "empty"]
            ) {
                historyPanel(query: "not present") {
                    HistorySidebarEmptyState(isSearching: true)
                }
            }

            DesignGraphNodeCard(
                id: "history-search-results",
                title: "History search result",
                subtitle: "The production row exposes a matching transcript excerpt.",
                tags: ["history", "search", "result"]
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    SidebarSearchField(query: $query)
                    SidebarHistoryRow(entry: Self.activeEntry, searchQuery: query)
                }
                .frame(width: 300)
                .padding(12)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            }

            DesignGraphNodeCard(
                id: "history-archived",
                title: "Archived transcript",
                subtitle: "Archived content remains searchable and visually grouped under its production section label.",
                tags: ["history", "archive"]
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Archived (1)", systemImage: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    SidebarHistoryRow(entry: Self.archivedEntry, searchQuery: "")
                }
                .frame(width: 300)
                .padding(12)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func historyPanel<Content: View>(
        query: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SidebarSearchField(query: .constant(query))
            Text("Recent Transcriptions")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .frame(width: 300)
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private static let activeEntry = fixture(
        id: "1C2FE325-8E9A-45CD-AC1C-8F02BA7D821C",
        title: "Product roadmap interview",
        text: "The roadmap discussion starts with offline transcription and speaker editing.",
        archived: false
    )

    private static let archivedEntry = fixture(
        id: "769B6321-B503-4611-BA1A-3E8FEB64EB48",
        title: "Older research call",
        text: "This transcript has been archived but remains available.",
        archived: true
    )

    private static func fixture(
        id: String,
        title: String,
        text: String,
        archived: Bool
    ) -> HistoryEntry {
        HistoryEntry(
            id: UUID(uuidString: id)!,
            fileName: title,
            text: text,
            words: [],
            frameSec: 0.08,
            date: Date(timeIntervalSince1970: 1_721_606_400),
            audioDuration: 625,
            isArchived: archived,
            languageCode: "en",
            languageName: "English"
        )
    }
}
#endif
