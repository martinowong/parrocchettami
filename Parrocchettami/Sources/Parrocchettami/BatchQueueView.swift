import SwiftUI

struct BatchQueueView: View {
    let engineName: String
    let engineReady: Bool
    let jobs: [BatchTranscriptionJob]
    let activeJobID: UUID?
    let isRunning: Bool
    let isPaused: Bool
    let phase: TranscriptionPhase
    let activeProgress: Double?
    let languages: [TranscriptionLanguage]
    let notice: String?
    let canShowExport: Bool
    let onAddFiles: () -> Void
    let onStart: () -> Void
    let onResolveLanguages: () -> Void
    let onPauseAfterCurrent: () -> Void
    let onCancel: (UUID) -> Void
    let onRetry: (UUID) -> Void
    let onRemove: (UUID) -> Void
    let onMove: (UUID, Bool) -> Void
    let onLanguage: (UUID, TranscriptionLanguage) -> Void
    let onReview: (UUID) -> Void
    let onReviewResults: () -> Void
    let onExportAll: () -> Void
    let onShowExport: () -> Void
    let onClearFinished: () -> Void
    let onCancelRemaining: () -> Void

    private var completedCount: Int { jobs.count(where: { if case .completed = $0.status { true } else { false } }) }
    private var failedCount: Int { jobs.count(where: { if case .failed = $0.status { true } else { false } }) }
    private var cancelledCount: Int { jobs.count(where: { $0.status == .cancelled }) }
    private var processedCount: Int { jobs.count(where: { $0.status.isTerminal }) }
    private var waitingJobs: [BatchTranscriptionJob] { jobs.filter { $0.status == .waiting } }

    private var incompatibleCount: Int {
        jobs.count { $0.status == .waiting && !$0.isCompatible(with: languages) }
    }

    private var processedProgress: Double {
        guard !jobs.isEmpty else { return 0 }
        let activeFraction = jobs.contains(where: { $0.id == activeJobID && $0.status == .transcribing }) ? (activeProgress ?? 0) : 0
        return min((Double(processedCount) + activeFraction) / Double(jobs.count), 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .tutorialTarget(.queue)
            Divider()
            jobList
            Divider()
            footer
        }
        .frame(maxWidth: 900, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.primary.opacity(0.10)) }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    queueTitle
                    Spacer()
                    queueActions
                }
                VStack(alignment: .leading, spacing: 12) {
                    queueTitle
                    queueActions
                }
            }

            if !engineReady && !isRunning {
                HStack {
                    Label("Engine not ready", systemImage: "exclamationmark.circle")
                    SettingsLink { Text("Engine Settings…") }
                }.font(.callout)
            }
            if incompatibleCount > 0 {
                HStack {
                    Label(incompatibleCount == 1 ? "One file needs a different language." : "\(incompatibleCount) files need a different language.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Use Auto-detect", action: onResolveLanguages)
                        .help("Only changes files with unsupported languages.")
                }
                .font(.callout)
            }

            if isRunning || (processedCount > 0 && !waitingJobs.isEmpty) {
                ProgressView(value: processedProgress)
                    .progressViewStyle(.linear)
                    .accessibilityLabel("Queue progress")
                    .accessibilityValue("\(processedCount) of \(jobs.count) processed")
            }

            if let notice {
                HStack(spacing: 8) {
                    Label(notice, systemImage: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if canShowExport {
                        Button("Show in Finder", action: onShowExport).buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(20)
    }

    private var queueTitle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(headerTitle).font(.title2.weight(.semibold))
            Text(summaryText).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var queueActions: some View {
        HStack(spacing: 10) {
            Button("Add Audio…", action: onAddFiles)
            primaryButton
        }
        .fixedSize()
    }

    @ViewBuilder private var primaryButton: some View {
        if isRunning, !isPaused {
            Button("Pause After Current", action: onPauseAfterCurrent).buttonStyle(.bordered)
        } else if !isRunning, !waitingJobs.isEmpty {
            Button(isPaused ? "Resume Queue" : "Start Queue", action: onStart)
                .buttonStyle(.borderedProminent)
                .disabled(!engineReady || incompatibleCount > 0)
        }
    }

    private var headerTitle: String {
        if !isRunning && (!engineReady || incompatibleCount > 0) && !waitingJobs.isEmpty { return "Queue needs attention" }
        if isRunning && isPaused { return "Finishing current file" }
        if isRunning { return "Transcription queue" }
        if !waitingJobs.isEmpty { return isPaused ? "Queue paused" : "Ready to transcribe" }
        if failedCount + cancelledCount > 0 { return "Queue finished with issues" }
        return "Queue complete"
    }

    private var summaryText: String {
        var parts: [String] = []
        if isRunning { parts.append("1 active") }
        if !waitingJobs.isEmpty { parts.append("\(waitingJobs.count) waiting") }
        if completedCount > 0 { parts.append("\(completedCount) completed") }
        if failedCount > 0 { parts.append("\(failedCount) failed") }
        if cancelledCount > 0 { parts.append("\(cancelledCount) cancelled") }
        return parts.joined(separator: " · ")
    }

    private var jobList: some View {
        let waiting = waitingJobs
        let positions = Dictionary(uniqueKeysWithValues: waiting.enumerated().map { ($1.id, $0) })
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(jobs) { job in
                    let waitingIndex = positions[job.id]
                    BatchQueueRow(
                        job: job,
                        isActive: job.id == activeJobID,
                        phase: phase,
                        progress: job.id == activeJobID ? activeProgress : nil,
                        languages: languages,
                        canMoveEarlier: waitingIndex.map { $0 > 0 } ?? false,
                        canMoveLater: waitingIndex.map { $0 < waiting.count - 1 } ?? false,
                        onCancel: { onCancel(job.id) },
                        onRetry: { onRetry(job.id) },
                        onRemove: { onRemove(job.id) },
                        onMoveEarlier: { onMove(job.id, true) },
                        onMoveLater: { onMove(job.id, false) },
                        onLanguage: { onLanguage(job.id, $0) },
                        onReview: onReview
                    )
                    if job.id != jobs.last?.id { Divider().padding(.leading, 58) }
                }
            }
            .padding(.vertical, 4)
        }
        .frame(minHeight: 88)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if completedCount == 0 {
                Label(engineName, systemImage: "cpu")
                    .help("Files are transcribed one at a time using this engine.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if completedCount > 0 {
                Button("Review Results", action: onReviewResults).buttonStyle(.borderless)
                Button("Export All…", action: onExportAll).buttonStyle(.bordered)
            }
            if isRunning {
                Button("Cancel Remaining", role: .destructive, action: onCancelRemaining).buttonStyle(.borderless)
            } else if processedCount > 0 {
                Button("Clear Finished", action: onClearFinished).buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 13)
    }
}

private struct BatchQueueRow: View {
    let job: BatchTranscriptionJob
    let isActive: Bool
    let phase: TranscriptionPhase
    let progress: Double?
    let languages: [TranscriptionLanguage]
    let canMoveEarlier: Bool
    let canMoveLater: Bool
    let onCancel: () -> Void
    let onRetry: () -> Void
    let onRemove: () -> Void
    let onMoveEarlier: () -> Void
    let onMoveLater: () -> Void
    let onLanguage: (TranscriptionLanguage) -> Void
    let onReview: (UUID) -> Void

    var body: some View {
        HStack(spacing: 13) {
            statusIcon.frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(job.displayName).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(statusLabel)
                    if let duration = job.audioDuration { Text("·"); Text(Self.durationText(duration)) }
                    Text("·")
                    Text(job.languageName)
                        .foregroundStyle(job.status == .waiting && !job.isCompatible(with: languages) ? Color.orange : statusColor)
                }
                .font(.caption).foregroundStyle(statusColor)
                if isActive, let progress { ProgressView(value: progress).frame(maxWidth: 320) }
                if case let .failed(message) = job.status {
                    DisclosureGroup("Why it failed") {
                        Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    .font(.caption).foregroundStyle(.red)
                }
            }
            Spacer(minLength: 12)
            actions
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var statusIcon: some View {
        switch job.status {
        case .waiting:
            if job.isCompatible(with: languages) {
                Image(systemName: "clock").foregroundStyle(.secondary)
            } else {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityLabel("Unsupported language")
            }
        case .transcribing: ProgressView().controlSize(.small)
        case .completed: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        case .cancelled: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }

    private var statusLabel: String {
        switch job.status {
        case .waiting: "Waiting"
        case .transcribing: phase.title.isEmpty ? "Transcribing" : phase.title
        case .completed: "Completed"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        }
    }
    private var statusColor: Color { if case .failed = job.status { .red } else { .secondary } }

    private static func durationText(_ duration: TimeInterval) -> String {
        let seconds = max(0, Int(duration.rounded()))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    @ViewBuilder private var actions: some View {
        switch job.status {
        case .waiting:
            Menu {
                Menu("Language") {
                    ForEach(languages) { language in
                        Button { onLanguage(language) } label: {
                            if language.code == job.languageCode { Label(language.name, systemImage: "checkmark") }
                            else { Text(language.name) }
                        }
                    }
                }
                Divider()
                Button("Move Earlier", action: onMoveEarlier).disabled(!canMoveEarlier)
                Button("Move Later", action: onMoveLater).disabled(!canMoveLater)
                Divider()
                Button("Remove", role: .destructive, action: onRemove)
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Actions for \(job.displayName)")
        case .transcribing:
            Button("Cancel", action: onCancel).buttonStyle(.borderless)
        case let .completed(historyEntryID):
            Button("Review") { onReview(historyEntryID) }.buttonStyle(.bordered).controlSize(.small)
        case .failed, .cancelled:
            HStack(spacing: 8) {
                Button("Retry", action: onRetry).buttonStyle(.bordered).controlSize(.small)
                Button(action: onRemove) { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Remove job")
            }
        }
    }
}
