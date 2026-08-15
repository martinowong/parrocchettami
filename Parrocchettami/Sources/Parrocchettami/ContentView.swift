import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

enum HistorySelectionDestination: Equatable {
    case entry(UUID)
    case newTranscription
}

enum HistorySelectionRouter {
    static func destination(afterRemoving entry: HistoryEntry, from entries: [HistoryEntry]) -> HistorySelectionDestination {
        let peers = entries.filter { $0.isArchived == entry.isArchived }
        guard let removedIndex = peers.firstIndex(where: { $0.id == entry.id }) else {
            return .newTranscription
        }

        let remainingPeers = peers.filter { $0.id != entry.id }
        if !remainingPeers.isEmpty {
            return .entry(remainingPeers[min(removedIndex, remainingPeers.count - 1)].id)
        }

        if let remainingEntry = entries.first(where: { $0.id != entry.id }) {
            return .entry(remainingEntry.id)
        }
        return .newTranscription
    }
}

struct ContentView: View {
    private enum SidebarSelection: Hashable {
        case newTranscription
        case history(UUID)
    }

    private struct ErrorDetails: Identifiable {
        let id = UUID()
        let message: String
    }

    @EnvironmentObject private var transcriber: Transcriber
    @EnvironmentObject private var appUpdater: AppUpdater
    @EnvironmentObject private var interfaceZoom: InterfaceZoomController
    @EnvironmentObject private var history: HistoryManager
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var modelInstaller = ModelInstaller()
    @AppStorage("historyRetentionLimit") private var historyRetentionLimit = 0
    @AppStorage("hasCompletedTutorialV1") private var hasCompletedTutorial = false
    @AppStorage("speakerDiarizationEnabled") private var speakerDiarizationEnabled = false
    @AppStorage("speakerDiarizationExpectedCount") private var speakerDiarizationExpectedCount =
        SpeakerCountPreference.defaultCount

    @State private var selectedFile: URL?
    @State private var fileName = ""
    @State private var errorDetails: ErrorDetails?
    @State private var elapsedTime: TimeInterval = 0
    @State private var timer: Timer?
    @State private var outputFormat: OutputFormat = .markdown
    @State private var grouping: Double = 0.5
    @State private var showDiagnostics = false
    @State private var audioDuration: TimeInterval?
    @State private var showCredits = false
    @State private var retryFileURL: URL?
    @State private var retryFileDisplayName: String?
    @State private var isStartingTranscription = false
    @State private var lastRecordingConversionError: String?
    @State private var showClearHistoryConfirmation = false
    @State private var showDeleteEntryConfirmation: HistoryEntry?
    @State private var renameEntry: HistoryEntry?
    @State private var renameText = ""
    @State private var currentHistoryEntryID: UUID?
    @State private var showDiscardRecordingConfirmation = false
    @State private var historySearchText = ""
    @State private var debouncedHistorySearchText = ""
    @State private var sidebarSelection: SidebarSelection? = .newTranscription
    @State private var showArchived = false
    @State private var currentTranscriptLanguageName = "Auto-detect"
    @State private var showTutorial = !UserDefaults.standard.bool(forKey: "hasCompletedTutorialV1")
    @State private var tutorialStep: TutorialStep = .splash
    @State private var tutorialOutputFormat: OutputFormat = .markdown
    @State private var tutorialGrouping: Double = 0.5
    @FocusState private var isSidebarRenameFocused: Bool

    private static let recordingNameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private var isBusy: Bool {
        recorder.isRecording || recorder.isFinishingRecording
            || isStartingTranscription || transcriber.isTranscribing
    }

    private var recordingStatus: StatusBadge.RecordingStatus {
        if recorder.isFinishingRecording { return .finishing }
        if recorder.isPaused { return .paused }
        if recorder.isRecording { return .recording }
        return .idle
    }

    private var sidebarListSelection: Binding<SidebarSelection?> {
        Binding(
            get: { showTutorial ? .newTranscription : sidebarSelection },
            set: { selection in
                guard !showTutorial else { return }
                if selection == .newTranscription, isBusy { return }
                sidebarSelection = selection
            }
        )
    }

    private var interfaceControlSize: ControlSize {
        switch interfaceZoom.scale {
        case ..<0.95: return .small
        case 1.05...: return .large
        default: return .regular
        }
    }

    var body: some View {
        content
            .environment(\.interfaceZoom, interfaceZoom.scale)
            .controlSize(interfaceControlSize)
            .allowsHitTesting(!showTutorial)
            .accessibilityHidden(showTutorial)
            .overlayPreferenceValue(TutorialTargetPreferenceKey.self) { anchors in
                GeometryReader { proxy in
                    if showTutorial {
                        TutorialView(
                            step: $tutorialStep,
                            targetFrame: tutorialStep.target.flatMap { target in
                                anchors[target].map { proxy[$0] }
                            },
                            canvasSize: proxy.size,
                            onFinish: completeTutorial,
                            onSkip: completeTutorial
                        )
                        .zIndex(100)
                    }
                }
            }
    }

    private var content: some View {
        NavigationSplitView {
            sidebar
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .navigation) {
                    sidebarToolbarButton
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .navigation) {
                    sidebarToolbarButton
                }
            }

            if isBusy || transcriber.cliError != nil || !transcriber.cliReady {
                ToolbarItem(placement: .status) {
                    StatusBadge(
                        isReady: transcriber.cliReady,
                        isWorking: isStartingTranscription || transcriber.isTranscribing,
                        hasError: transcriber.cliError != nil,
                        recordingState: recordingStatus
                    )
                }
            }

            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .primaryAction) {
                    settingsToolbarLink
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) {
                    settingsToolbarLink
                }
            }
        }
        .modifier(FocusedSceneValuesModifier(
            openFileAction: openFilePicker,
            toggleRecordingAction: toggleRecording,
            stopRecordingAction: stopRecording,
            clearFileAction: startNewTranscription,
            toggleDiagnosticsAction: { showDiagnostics.toggle() },
            showTutorialAction: startTutorial,
            isRecording: recorder.isRecording,
            isPaused: recorder.isPaused,
            isTranscribing: isStartingTranscription || transcriber.isTranscribing || recorder.isFinishingRecording,
            isReady: transcriber.cliReady,
            hasResult: transcriber.transcriptionResult != nil,
            hasFile: selectedFile != nil
        ))
        .background(WindowFocusResetter())
        .sheet(item: $errorDetails) { details in
            ErrorDetailsSheet(
                message: details.message,
                canRetry: retryFileURL != nil || recorder.canRetryFailedConversion,
                retry: retryFailedOperation,
                dismiss: dismissErrorDetails
            )
        }
        .confirmationDialog(
            "Clear transcription history?",
            isPresented: $showClearHistoryConfirmation,
            titleVisibility: .visible
        ) {
                Button("Clear History", role: .destructive) {
                    history.clearAll()
                    historySearchText = ""
                    startNewTranscription()
                }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all saved transcription history from this Mac.")
        }
        .confirmationDialog(
            "Discard current recording?",
            isPresented: $showDiscardRecordingConfirmation,
            titleVisibility: .visible
        ) {
            Button("Discard Recording", role: .destructive) {
                discardRecording()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This stops recording and deletes the current take.")
        }
        .confirmationDialog(
            "Delete transcription?",
            isPresented: Binding(
                get: { showDeleteEntryConfirmation != nil },
                set: { if !$0 { showDeleteEntryConfirmation = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let entry = showDeleteEntryConfirmation {
                Button("Delete", role: .destructive) {
                    let destination = historyDestination(afterRemoving: entry)
                    history.delete(entry)
                    if sidebarSelection == .history(entry.id) || currentHistoryEntryID == entry.id {
                        selectHistoryDestination(destination)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let entry = showDeleteEntryConfirmation {
                Text("The transcription of \"\(entry.fileName)\" will be permanently removed.")
            }
        }
        .onChange(of: modelInstaller.isInstalled) { _, installed in
            if installed { Task { await transcriber.locateCLI() } }
        }
        .onChange(of: sidebarSelection) { _, selection in
            switch selection {
            case let .history(id):
                guard let entry = history.entries.first(where: { $0.id == id }) else { return }
                openHistoryEntry(entry)
            case .newTranscription, .none:
                if transcriber.transcriptionResult != nil || selectedFile != nil {
                    clearFile()
                }
            }
        }
        .onChange(of: historyRetentionLimit) { _, newLimit in
            history.updateRetentionLimit(newLimit)
        }
        .task(id: historySearchText) {
            let query = historySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if query.isEmpty {
                debouncedHistorySearchText = ""
                return
            }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            debouncedHistorySearchText = historySearchText
        }
    }

    private func startTutorial() {
        tutorialStep = .splash
        tutorialOutputFormat = .markdown
        tutorialGrouping = 0.5
        withAnimation(.easeOut(duration: 0.22)) {
            showTutorial = true
        }
    }

    private func completeTutorial() {
        hasCompletedTutorial = true
        withAnimation(.easeOut(duration: 0.2)) {
            showTutorial = false
        }
    }

    private var creditsButton: some View {
        Button {
            showCredits.toggle()
        } label: {
            Image(systemName: "info.circle")
                .appIcon(.control, weight: .medium)
                .frame(width: 28 * interfaceZoom.scale, height: 28 * interfaceZoom.scale)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("Credits and licenses")
        .accessibilityLabel("Credits and licenses")
        .popover(isPresented: $showCredits, arrowEdge: .bottom) {
            CreditsView(
                parakeetVersion: transcriber.parakeetVersion,
                canCheckForUpdates: appUpdater.canCheckForUpdates,
                onCheckForUpdates: appUpdater.checkForUpdates,
                onShowTutorial: {
                    showCredits = false
                    startTutorial()
                }
            )
        }
    }

    private var settingsToolbarLink: some View {
        SettingsLink {
            Image(systemName: "gearshape")
                .font(.system(size: 17 * interfaceZoom.scale, weight: .medium))
                .frame(width: 30 * interfaceZoom.scale, height: 30 * interfaceZoom.scale)
        }
        .modifier(CircularToolbarButtonStyle())
        .buttonBorderShape(.circle)
        .controlSize(.regular)
        .help("Settings")
        .accessibilityLabel("Settings")
    }

    private var sidebarToolbarButton: some View {
        Button(action: toggleSidebar) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 17 * interfaceZoom.scale, weight: .medium))
                .frame(width: 30 * interfaceZoom.scale, height: 30 * interfaceZoom.scale)
        }
        .modifier(CircularToolbarButtonStyle())
        .buttonBorderShape(.circle)
        .controlSize(.regular)
        .help("Toggle Sidebar")
        .accessibilityLabel("Toggle Sidebar")
    }

    private func toggleSidebar() {
        NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil)
    }

    private var newTranscriptionRow: some View {
        Label("New Transcription", systemImage: "plus")
            .font(.system(size: 13 * interfaceZoom.scale, weight: .medium))
            .frame(maxWidth: .infinity, minHeight: 24 * interfaceZoom.scale, alignment: .leading)
            .contentShape(Rectangle())
        .disabled(isBusy)
        .help(isBusy ? "Finish the current transcription first" : "Start a new transcription")
        .accessibilityHint("Clears the current result and opens a fresh transcription.")
    }

    private var sidebar: some View {
        List(selection: sidebarListSelection) {
            Section {
                sidebarSearchField
            }

            Section {
                newTranscriptionRow
                    .tag(SidebarSelection.newTranscription)
                    .listRowInsets(EdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10))
            }

            Section {
                if filteredHistoryEntries.isEmpty {
                    HistorySidebarEmptyState(isSearching: !historySearchText.isEmpty)
                        .listRowInsets(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
                } else {
                    ForEach(filteredHistoryEntries) { entry in
                        sidebarHistoryRow(entry, isArchived: false)
                    }
                }
            } header: {
                HStack(spacing: 8) {
                    Text("Recent Transcriptions")
                        .font(.system(size: 11 * interfaceZoom.scale, weight: .semibold))

                    Spacer(minLength: 4)

                    Menu {
                        Button("Clear History", role: .destructive) {
                            showClearHistoryConfirmation = true
                        }
                        .disabled(history.entries.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis")
                            .appIcon(.inline, weight: .semibold)
                            .frame(width: 18 * interfaceZoom.scale, height: 18 * interfaceZoom.scale)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("History options")
                    .accessibilityLabel("History options")
                }
                .padding(.leading, 8 * interfaceZoom.scale)
                .padding(.trailing, 4 * interfaceZoom.scale)
            }

            if !filteredArchivedEntries.isEmpty {
                Section {
                    if showArchived || !historySearchText.isEmpty {
                        ForEach(filteredArchivedEntries) { entry in
                            sidebarHistoryRow(entry, isArchived: true)
                        }
                    }
                } header: {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showArchived.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: showArchived ? "chevron.down" : "chevron.right")
                                .appIcon(.inline, weight: .semibold)
                            Text("Archived (\(filteredArchivedEntries.count))")
                                .font(.system(size: 11 * interfaceZoom.scale, weight: .semibold))
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(
            min: 210 * interfaceZoom.scale,
            ideal: 230 * interfaceZoom.scale,
            max: 300 * interfaceZoom.scale
        )
        .navigationTitle("Parrocchettami")
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                creditsButton
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func sidebarHistoryRow(_ entry: HistoryEntry, isArchived: Bool) -> some View {
        Group {
            if renameEntry?.id == entry.id {
                TextField("Transcript name", text: $renameText)
                    .textFieldStyle(.roundedBorder)
                    .focused($isSidebarRenameFocused)
                    .onSubmit { commitSidebarRename(entry) }
                    .onExitCommand { cancelSidebarRename() }
            } else {
                SidebarHistoryRow(entry: entry, searchQuery: historySearchText)
            }
        }
        .listRowInsets(EdgeInsets(
            top: 4 * interfaceZoom.scale,
            leading: 10 * interfaceZoom.scale,
            bottom: 4 * interfaceZoom.scale,
            trailing: 10 * interfaceZoom.scale
        ))
        .tag(SidebarSelection.history(entry.id))
        .contextMenu {
            Button("Rename…") { beginSidebarRename(entry) }
            Button("Export") {
                exportResult(
                    entry.result.formatted(as: entry.outputFormat, grouping: entry.grouping),
                    format: entry.outputFormat,
                    rtfData: entry.richTextData
                )
            }
            if isArchived {
                Button("Restore") { history.restore(entry) }
            } else {
                Button("Archive") {
                    let destination = historyDestination(afterRemoving: entry)
                    history.archive(entry)
                    if sidebarSelection == .history(entry.id) || currentHistoryEntryID == entry.id {
                        selectHistoryDestination(destination)
                    }
                }
            }
            Divider()
            Button("Delete", role: .destructive) {
                showDeleteEntryConfirmation = entry
            }
        }
    }

    private var sidebarSearchField: some View {
        SidebarSearchField(query: $historySearchText)
    }

    @ViewBuilder
    private var detail: some View {
        if showTutorial, tutorialStep != .splash {
            tutorialDetail
        } else {
            regularDetail
        }
    }

    @ViewBuilder
    private var regularDetail: some View {
        switch sidebarSelection {
        case .history:
            if let result = transcriber.transcriptionResult {
                transcriptDetail(result)
            } else {
                ContentUnavailableView(
                    "Choose a transcript",
                    systemImage: "doc.text",
                    description: Text("Select a transcript from the sidebar to review it.")
                )
            }
        case .newTranscription, .none:
            if transcriber.isTranscribing {
                progressDetail
            } else if let result = transcriber.transcriptionResult {
                transcriptDetail(result)
            } else {
                newTranscriptionDetail
            }
        }
    }

    @ViewBuilder
    private var tutorialDetail: some View {
        switch tutorialStep {
        case .splash, .input:
            tutorialInputDetail
        case .processing:
            tutorialProgressDetail
        case .review, .finish:
            tutorialTranscriptDetail
        }
    }

    private var tutorialInputDetail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("New transcription")
                        .font(.largeTitle.bold())

                    Label("All processing stays on this Mac", systemImage: "lock")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                inputSection
            }
            .frame(maxWidth: 900, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var tutorialProgressDetail: some View {
        TranscriptionProgressView(
            fileName: "Interview.m4a",
            audioDuration: 83,
            phase: .transcribing,
            progress: 0.42,
            onCancel: nil
        )
        .tutorialTarget(.processing)
        .frame(maxWidth: 720, alignment: .leading)
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var tutorialTranscriptDetail: some View {
        TranscriptView(
            result: Self.tutorialResult,
            originalText: Self.tutorialResult.text,
            originalWords: Self.tutorialResult.words,
            title: "Interview.m4a",
            durationText: "1m 23s",
            languageName: "English",
            initialRichTextData: nil,
            outputFormat: $tutorialOutputFormat,
            grouping: $tutorialGrouping,
            onCopy: { _ in },
            onSave: { _, _, _ in },
            onRename: { _ in },
            onPersistEdits: { _, _, _ in nil },
            onPersistSpeakerAssignments: { _, _ in nil },
            onPresentationChange: { _, _ in },
            tutorialStep: tutorialStep
        )
        .id("tutorial-transcript")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private static let tutorialResult = TranscriptionResult(
        text: "The quarterly review starts at three fifteen tomorrow. Export the transcript when you are ready.",
        words: [
            TimedWord(w: "The", start: 0.00, end: 0.20, conf: 0.99),
            TimedWord(w: "quarterly", start: 0.21, end: 0.62, conf: 0.97),
            TimedWord(w: "review", start: 0.63, end: 0.98, conf: 0.96),
            TimedWord(w: "starts", start: 1.02, end: 1.30, conf: 0.94),
            TimedWord(w: "at", start: 1.31, end: 1.43, conf: 0.98),
            TimedWord(w: "three", start: 1.44, end: 1.70, conf: 0.48),
            TimedWord(w: "fifteen", start: 1.71, end: 2.08, conf: 0.61),
            TimedWord(w: "tomorrow.", start: 2.09, end: 2.56, conf: 0.95),
            TimedWord(w: "Export", start: 2.72, end: 3.02, conf: 0.98),
            TimedWord(w: "the", start: 3.03, end: 3.16, conf: 0.99),
            TimedWord(w: "transcript", start: 3.17, end: 3.58, conf: 0.96),
            TimedWord(w: "when", start: 3.59, end: 3.78, conf: 0.97),
            TimedWord(w: "you", start: 3.79, end: 3.94, conf: 0.99),
            TimedWord(w: "are", start: 3.95, end: 4.08, conf: 0.98),
            TimedWord(w: "ready.", start: 4.09, end: 4.42, conf: 0.97)
        ],
        frameSec: 0.08
    )

    private var newTranscriptionDetail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("New transcription")
                        .font(.largeTitle.bold())

                    Label("All processing stays on this Mac", systemImage: "lock")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if let error = transcriber.cliError {
                    if error.localizedCaseInsensitiveContains("model") {
                        ModelSetupView(installer: modelInstaller)
                    } else {
                        SetupRequiredView(message: error, onRetry: { Task { await transcriber.locateCLI() } })
                    }
                } else if !transcriber.cliReady {
                    PreparationStateView()
                } else {
                    inputSection
                }

                if showDiagnostics {
                    diagnostics
                }
            }
            .frame(maxWidth: 900, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var progressDetail: some View {
        TranscriptionProgressView(
            fileName: fileName,
            audioDuration: audioDuration,
            phase: transcriber.transcriptionPhase,
            progress: transcriber.transcriptionProgress,
            onCancel: { transcriber.cancel() }
        )
        .frame(maxWidth: 720, alignment: .leading)
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func transcriptDetail(_ result: TranscriptionResult) -> some View {
        let entryID = currentHistoryEntryID
        let entry = entryID.flatMap { id in history.entries.first(where: { $0.id == id }) }
        let title = entry?.fileName ?? fileName

        return TranscriptView(
            result: result,
            originalText: entry?.originalText ?? result.text,
            originalWords: entry.map {
                $0.originalWords.isEmpty ? $0.words : $0.originalWords
            } ?? result.words,
            title: title,
            durationText: audioDuration.map(formattedDuration),
            languageName: entry?.languageName ?? currentTranscriptLanguageName,
            initialRichTextData: entry?.richTextData,
            outputFormat: $outputFormat,
            grouping: $grouping,
            onCopy: copyToClipboard,
            onSave: exportResult,
            onRename: { newName in
                renameTranscript(id: entryID, to: newName)
            },
            onPersistEdits: { text, richTextData, format in
                persistTranscriptEdits(
                    id: entryID,
                    text: text,
                    richTextData: richTextData,
                    format: format
                )
            },
            onPersistSpeakerAssignments: { text, words in
                persistSpeakerAssignments(id: entryID, text: text, words: words)
            },
            onPresentationChange: { format, grouping in
                persistPresentation(id: entryID, format: format, grouping: grouping)
            }
        )
        .id(entryID)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var inputSection: some View {
        InputWorkspace(
            recorder: recorder,
            isReady: transcriber.cliReady,
            isTranscribing: isStartingTranscription || transcriber.isTranscribing,
            elapsedTime: elapsedTime,
            onChooseFile: openFilePicker,
            onToggleRecording: toggleRecording,
            onStopRecording: stopRecording,
            onDiscardRecording: { showDiscardRecordingConfirmation = true },
            onDropFile: { setFile($0) },
            onDropError: showError
        )
        .accessibilityElement(children: .contain)
    }

    private var filteredHistoryEntries: [HistoryEntry] {
        filteredEntries(isArchived: false)
    }

    private var filteredArchivedEntries: [HistoryEntry] {
        filteredEntries(isArchived: true)
    }

    private func filteredEntries(isArchived: Bool) -> [HistoryEntry] {
        let query = debouncedHistorySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchingArchiveState = history.entries.filter { $0.isArchived == isArchived }
        guard !query.isEmpty else { return matchingArchiveState }
        return matchingArchiveState.filter { entry in
            entry.fileName.localizedCaseInsensitiveContains(query)
                || entry.text.localizedCaseInsensitiveContains(query)
        }
    }

    private var diagnostics: some View {
        DisclosureGroup("Diagnostics", isExpanded: $showDiagnostics) {
            ScrollView([.vertical, .horizontal]) {
                Text(diagnosticText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: 96, maxHeight: 220)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.16)))
            .padding(.top, 8)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .accessibilityLabel("Diagnostics")
    }

    private var diagnosticText: String {
        var sections: [String] = []

        if !transcriber.debugLog.isEmpty {
            sections.append(transcriber.debugLog)
        }
        if let error = recorder.lastError {
            sections.append("Recorder: \(error)")
        }
        if let error = lastRecordingConversionError {
            sections.append("Recording conversion: \(error)")
        }
        if let error = history.lastError {
            sections.append("History: \(error)")
        }
        if let error = modelInstaller.errorMessage {
            sections.append("Model installer: \(error)")
        }

        return sections.isEmpty ? "No diagnostic information yet." : sections.joined(separator: "\n\n")
    }

    private func toggleRecording() {
        guard !recorder.isFinishingRecording,
              !isStartingTranscription,
              !transcriber.isTranscribing else { return }

        if recorder.isPaused {
            recorder.resumeRecording()
            startTimer(reset: false)
            return
        }
        if recorder.isRecording {
            recorder.pauseRecording()
            stopTimer()
            return
        }

        Task {
            guard await AudioRecorder.requestPermission() else {
                await MainActor.run {
                    showError("Microphone access is disabled. Enable it in System Settings › Privacy & Security › Microphone.")
                }
                return
            }

            await MainActor.run {
                if let error = recorder.startRecording() {
                    showError("Recording failed: \(error)")
                } else {
                    startTimer()
                }
            }
        }
    }

    private func stopRecording() {
        guard recorder.isRecording, !recorder.isFinishingRecording else { return }
        recorder.stopRecording(completion: handleRecordingConversion)
    }

    private func discardRecording() {
        recorder.discardRecording()
        stopTimer()
        elapsedTime = 0
    }

    private func openFilePicker() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose audio to transcribe"
        panel.prompt = "Choose"
        panel.message = "Choose an audio file. It will be processed locally on this Mac."
        panel.allowedContentTypes = SupportedAudioFormats.pickerTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        setFile(url)
    }

    private func setFile(_ url: URL, displayName: String? = nil) {
        guard !isStartingTranscription, !transcriber.isTranscribing else { return }
        guard SupportedAudioFormats.contains(url) else {
            showError(SupportedAudioFormats.unsupportedFileMessage(for: url))
            return
        }

        if selectedFile != url {
            _ = TemporaryRecordingStore.shared.removeIfOwned(selectedFile)
        }
        selectedFile = url
        fileName = displayName ?? url.lastPathComponent
        currentTranscriptLanguageName = "Auto-detect"
        grouping = 0.5
        outputFormat = .markdown
        transcriber.transcriptionResult = nil
        audioDuration = nil
        retryFileURL = nil
        retryFileDisplayName = nil
        lastRecordingConversionError = nil
        startTranscription(url, displayName: displayName)
    }

    private func getDuration(_ url: URL) async -> TimeInterval? {
        let needsScoped = url.startAccessingSecurityScopedResource()
        defer { if needsScoped { url.stopAccessingSecurityScopedResource() } }

        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return nil }
        let seconds = CMTimeGetSeconds(duration)
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }

    private func clearFile() {
        _ = TemporaryRecordingStore.shared.removeIfOwned(selectedFile)
        if retryFileURL != selectedFile {
            _ = TemporaryRecordingStore.shared.removeIfOwned(retryFileURL)
        }
        recorder.abandonFailedConversion()
        selectedFile = nil
        fileName = ""
        audioDuration = nil
        retryFileURL = nil
        retryFileDisplayName = nil
        lastRecordingConversionError = nil
        transcriber.transcriptionResult = nil
        currentHistoryEntryID = nil
        if transcriber.isTranscribing {
            transcriber.cancel()
        }
        outputFormat = .markdown
        grouping = 0.5
    }

    private func startNewTranscription() {
        guard !isBusy else { return }
        clearFile()
        currentTranscriptLanguageName = "Auto-detect"
        sidebarSelection = .newTranscription
    }

    private func selectHistoryDestination(_ destination: HistorySelectionDestination) {
        switch destination {
        case let .entry(id):
            sidebarSelection = .history(id)
        case .newTranscription:
            startNewTranscription()
        }
    }

    private func historyDestination(afterRemoving entry: HistoryEntry) -> HistorySelectionDestination {
        var visibleEntries = filteredHistoryEntries
        if showArchived || !historySearchText.isEmpty {
            visibleEntries.append(contentsOf: filteredArchivedEntries)
        }
        return HistorySelectionRouter.destination(afterRemoving: entry, from: visibleEntries)
    }

    private func beginSidebarRename(_ entry: HistoryEntry) {
        renameText = entry.fileName
        renameEntry = entry
        DispatchQueue.main.async {
            isSidebarRenameFocused = true
        }
    }

    private func commitSidebarRename(_ entry: HistoryEntry) {
        let trimmedName = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            cancelSidebarRename()
            return
        }
        history.rename(entry, to: trimmedName)
        if currentHistoryEntryID == entry.id {
            fileName = trimmedName
        }
        renameEntry = nil
    }

    private func cancelSidebarRename() {
        renameEntry = nil
        renameText = ""
    }

    private func renameTranscript(id: UUID?, to newName: String) {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        guard let id,
              let entry = history.entries.first(where: { $0.id == id }) else { return }
        history.rename(entry, to: trimmedName)
        if currentHistoryEntryID == id {
            fileName = trimmedName
        }
    }

    private func openHistoryEntry(_ entry: HistoryEntry) {
        transcriber.transcriptionResult = entry.result
        fileName = entry.fileName
        selectedFile = nil
        audioDuration = entry.audioDuration
        outputFormat = entry.outputFormat
        grouping = entry.grouping
        currentTranscriptLanguageName = entry.languageName
        currentHistoryEntryID = entry.id
    }

    private func persistTranscriptEdits(
        id: UUID?,
        text: String,
        richTextData: Data?,
        format: OutputFormat
    ) -> String? {
        guard let id,
              let entry = history.entries.first(where: { $0.id == id }) else {
            return "This transcript is not stored in history yet."
        }
        guard history.updateTranscript(
            entry,
            text: text,
            richTextData: richTextData,
            format: format
        ) else {
            return history.lastError ?? "The transcript could not be saved."
        }
        if currentHistoryEntryID == id, format == .markdown {
            transcriber.transcriptionResult = TranscriptionResult(
                text: text,
                words: entry.words,
                frameSec: entry.frameSec
            )
        }
        return nil
    }

    private func persistSpeakerAssignments(
        id: UUID?,
        text: String,
        words: [TimedWord]
    ) -> String? {
        guard let id,
              let entry = history.entries.first(where: { $0.id == id }) else {
            return "This transcript is not stored in history yet."
        }
        guard history.updateSpeakerAssignments(entry, text: text, words: words) else {
            return history.lastError ?? "The speaker corrections could not be saved."
        }
        if currentHistoryEntryID == id {
            transcriber.transcriptionResult = TranscriptionResult(
                text: text,
                words: words,
                frameSec: entry.frameSec
            )
        }
        return nil
    }

    private func persistPresentation(id: UUID?, format: OutputFormat, grouping: Double) {
        guard let id,
              let entry = history.entries.first(where: { $0.id == id }) else { return }
        history.updatePresentation(entry, format: format, grouping: grouping)
    }

    private func formattedDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return minutes > 0 ? "\(minutes)m \(seconds)s" : "\(seconds)s"
    }

    private func startTranscription(_ url: URL, displayName: String? = nil) {
        guard !isStartingTranscription, !transcriber.isTranscribing else { return }
        isStartingTranscription = true
        selectedFile = url
        fileName = displayName ?? url.lastPathComponent
        let durationTask = Task { await getDuration(url) }
        Task {
            let duration = await durationTask.value
            if selectedFile == url {
                audioDuration = duration
            }
        }
        Task {
            defer {
                Task { @MainActor in
                    isStartingTranscription = false
                }
            }
            do {
                let result = try await transcriber.transcribe(
                    fileURL: url,
                    language: "",
                    diarizationEnabled: speakerDiarizationEnabled,
                    expectedSpeakerCount: SpeakerCountPreference.normalized(
                        speakerDiarizationExpectedCount
                    )
                )
                let measuredDuration = await durationTask.value
                await MainActor.run {
                    if selectedFile == url, let measuredDuration {
                        audioDuration = measuredDuration
                    }
                    transcriber.transcriptionResult = result
                    let shouldSuggestTitle = displayName != nil || fileName.localizedCaseInsensitiveContains("recording")
                    let spokenText = result.words.isEmpty
                        ? result.text
                        : result.words.map(\.w).joined(separator: " ")
                    let storedName = shouldSuggestTitle
                        ? HistoryEntry.suggestedTitle(from: spokenText, fallback: fileName)
                        : fileName
                    guard let entry = history.add(
                        from: result,
                        fileName: storedName,
                        audioDuration: measuredDuration ?? audioDuration,
                        languageCode: "",
                        languageName: "Auto-detect",
                        outputFormat: outputFormat,
                        grouping: grouping,
                        sourceFileName: displayName == nil ? url.lastPathComponent : nil
                    ) else {
                        showError(history.lastError ?? "The transcript finished but could not be added to history. Export it before closing the app.")
                        return
                    }
                    fileName = storedName
                    currentTranscriptLanguageName = "Auto-detect"
                    currentHistoryEntryID = entry.id
                    if let sound = NSSound(named: NSSound.Name("Glass")) {
                        sound.volume = 0.28
                        sound.play()
                    }
                    if displayName != nil {
                        cleanupTemporaryRecording(at: url)
                    }
                }
            } catch {
                let isCancelled = (error as? TranscriberError).map {
                    if case .cancelled = $0 { return true }
                    return false
                } ?? false
                if !isCancelled {
                    await MainActor.run {
                        retryFileURL = url
                        retryFileDisplayName = fileName
                        showError(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func cleanupTemporaryRecording(at url: URL) {
        _ = TemporaryRecordingStore.shared.removeIfOwned(url)
    }

    private func startTimer(reset: Bool = true) {
        if reset { elapsedTime = 0 }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in
                elapsedTime += 0.1
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func showError(_ message: String) {
        errorDetails = ErrorDetails(message: message)
    }

    private func retryFailedOperation() {
        if recorder.canRetryFailedConversion {
            errorDetails = nil
            recorder.retryFailedConversion(completion: handleRecordingConversion)
            return
        }

        guard let retryURL = retryFileURL else { return }
        selectedFile = retryURL
        fileName = retryFileDisplayName ?? retryURL.lastPathComponent
        let retryDisplayName = retryFileDisplayName
        retryFileURL = nil
        retryFileDisplayName = nil
        errorDetails = nil
        startTranscription(retryURL, displayName: retryDisplayName)
    }

    private func dismissErrorDetails() {
        if let retryFileURL {
            _ = TemporaryRecordingStore.shared.removeIfOwned(retryFileURL)
        }
        recorder.abandonFailedConversion()
        retryFileURL = nil
        retryFileDisplayName = nil
        errorDetails = nil
    }

    private func handleRecordingConversion(_ url: URL?, _ errorMessage: String?) {
        stopTimer()
        lastRecordingConversionError = errorMessage
        guard let url else {
            showError(errorMessage ?? recorder.lastError ?? "The recording could not be converted to audio.")
            return
        }
        setFile(url, displayName: "Recording \(Self.recordingNameFormatter.string(from: Date()))")
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func exportResult(_ text: String, format: OutputFormat, rtfData: Data? = nil) {
        let panel = NSSavePanel()
        panel.title = "Export Transcription"
        panel.prompt = "Export"
        switch format {
        case .markdown:
            panel.nameFieldStringValue = "transcription.md"
            panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        case .rtf:
            panel.nameFieldStringValue = "transcription.rtf"
            panel.allowedContentTypes = [UTType(filenameExtension: "rtf") ?? .plainText]
        case .timestamped:
            panel.nameFieldStringValue = "transcription.txt"
            panel.allowedContentTypes = [.plainText]
        case .srt:
            panel.nameFieldStringValue = "transcription.srt"
            panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            if format == .rtf {
                let generatedData = NSAttributedString(string: text).rtf(
                        from: NSRange(location: 0, length: text.utf16.count),
                        documentAttributes: [:]
                    )
                guard let data = rtfData ?? generatedData else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try data.write(to: url, options: .atomic)
            } else {
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
        } catch {
            showError("The transcription could not be exported: \(error.localizedDescription)")
        }
    }
}

private struct CreditsView: View {
    let parakeetVersion: String
    let canCheckForUpdates: Bool
    let onCheckForUpdates: () -> Void
    let onShowTutorial: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Credits")
                    .font(.title2.bold())

                VStack(alignment: .leading, spacing: 6) {
                    Text("Parrocchettami")
                        .font(.headline)
                    Text(.init("parrocchettami is a project by [Martino Wong @oradecima](https://oradecima.com), developed with AI tools."))
                }

                Divider()

                credit(
                    title: "parakeet.cpp",
                    description: "Created by Ettore Di Giacinto (mudler) with contributions from the parakeet.cpp community. Parrocchettami uses its parakeet-cli transcription engine.",
                    links: [
                        ("Source", "https://github.com/mudler/parakeet.cpp"),
                        ("MIT License", "https://github.com/mudler/parakeet.cpp/blob/master/LICENSE")
                    ]
                )

                Text("Engine version: \(parakeetVersion)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                credit(
                    title: "NVIDIA Parakeet TDT 0.6B v3",
                    description: "Speech-recognition model by NVIDIA, distributed here as a Q5_K GGUF conversion by mudler.",
                    links: [
                        ("Original model", "https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3"),
                        ("GGUF conversion", "https://huggingface.co/mudler/parakeet-cpp-gguf"),
                        ("CC BY 4.0", "https://creativecommons.org/licenses/by/4.0/")
                    ]
                )

                Text("Parrocchettami is not endorsed by NVIDIA, the parakeet.cpp authors, or the GGUF distributor.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button {
                        onShowTutorial()
                    } label: {
                        Label("Show Tutorial", systemImage: "questionmark.circle")
                    }

                    Spacer()

                    Button("Check for Updates...", action: onCheckForUpdates)
                        .buttonStyle(.borderedProminent)
                        .disabled(!canCheckForUpdates)
                }
            }
            .padding(20)
        }
        .frame(width: 430, height: 440)
    }

    private func credit(
        title: String,
        description: String,
        links: [(label: String, url: String)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            Text(description)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                ForEach(links, id: \.url) { link in
                    if let url = URL(string: link.url) {
                        Link(link.label, destination: url)
                    }
                }
            }
            .font(.caption)
        }
    }
}

struct SidebarSearchField: View {
    @Environment(\.interfaceZoom) private var interfaceZoom
    @Binding var query: String

    var body: some View {
        HStack(spacing: 7 * interfaceZoom) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12 * interfaceZoom, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search transcripts", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13 * interfaceZoom))

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12 * interfaceZoom))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear transcript search")
            }
        }
        .padding(.horizontal, 9 * interfaceZoom)
        .padding(.vertical, 6 * interfaceZoom)
        .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: 8 * interfaceZoom, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

struct HistorySidebarEmptyState: View {
    let isSearching: Bool

    var body: some View {
        Label(
            isSearching ? "No matching transcripts" : "No recent transcripts",
            systemImage: isSearching ? "magnifyingglass" : "doc.text"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(isSearching ? "No matching transcripts" : "No recent transcripts")
    }
}

struct SidebarHistoryRow: View {
    @Environment(\.interfaceZoom) private var interfaceZoom
    let entry: HistoryEntry
    let searchQuery: String

    var body: some View {
        HStack(spacing: 10 * interfaceZoom) {
            Image(systemName: "doc.text")
                .appIcon(.sidebar)
                .frame(width: 18 * interfaceZoom)

            VStack(alignment: .leading, spacing: 2 * interfaceZoom) {
                Text(entry.fileName)
                    .font(.system(size: 13 * interfaceZoom))
                    .lineLimit(1)
                Text(detailText)
                    .font(.system(size: 11 * interfaceZoom))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var detailText: String {
        let preview = entry.searchPreview(for: searchQuery)
        guard !preview.isEmpty else { return entry.formattedDate }
        return "\(preview) · \(entry.formattedDate)"
    }
}

private struct CircularToolbarButtonStyle: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

private struct PreparationStateView: View {
    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 3) {
                Text("Preparing offline transcription")
                    .font(.headline)
                Text("Checking the local transcription engine on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct ErrorDetailsSheet: View {
    let message: String
    let canRetry: Bool
    let retry: () -> Void
    let dismiss: () -> Void
    @State private var showsTechnicalDetails = false

    private var presentation: (title: String, explanation: String) {
        let normalized = message.lowercased()
        if normalized.contains("out of memory") || normalized.contains("graphics memory") || normalized.contains("insufficient memory") {
            return (
                "Not enough memory to finish",
                "Parrocchettami already tried a lower-memory CPU fallback. Close memory-heavy apps, then try the transcription again."
            )
        }
        if normalized.contains("model") && (normalized.contains("missing") || normalized.contains("not found") || normalized.contains("corrupt")) {
            return (
                "Speech model unavailable",
                "The offline speech model is missing or could not be read. Return to setup and download it again."
            )
        }
        if normalized.contains("unsupported") || normalized.contains("audio file") || normalized.contains("afconvert") {
            return (
                "This audio could not be prepared",
                "The file may use an unsupported or damaged audio format. Try exporting it as WAV, M4A, or MP3."
            )
        }
        if normalized.contains("permission") || normalized.contains("microphone access") {
            return (
                "Microphone access is needed",
                "Allow microphone access in System Settings → Privacy & Security → Microphone, then try again."
            )
        }
        return (
            "Transcription could not finish",
            canRetry
                ? "Your audio is safe. Try again, or open the technical details if you need support."
                : "Your audio is safe. Open the technical details below if you need support."
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(presentation.title)
                    .font(.title3.weight(.semibold))
                Text(presentation.explanation)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DisclosureGroup("Technical Details", isExpanded: $showsTechnicalDetails) {
                VStack(alignment: .leading, spacing: 10) {
                    ScrollView {
                        Text(message)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .frame(maxHeight: 260)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(.quaternary)
                    }

                    Button("Copy Technical Details") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(message, forType: .string)
                    }
                    .controlSize(.small)
                }
                .padding(.top, 8)
            }

            HStack {
                Spacer()
                Button("Close", action: dismiss)
                    .keyboardShortcut(.cancelAction)
                if canRetry {
                    Button("Retry", action: retry)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 500, idealWidth: 580, maxWidth: 680, minHeight: 190)
    }
}
