import SwiftUI

struct StatusBadge: View {
    @Environment(\.interfaceZoom) private var interfaceZoom

    let isReady: Bool
    let isWorking: Bool
    let hasError: Bool
    var recordingState: RecordingStatus = .idle

    enum RecordingStatus: Equatable {
        case idle
        case recording
        case paused
        case finishing
    }

    private var label: String {
        if hasError { return "Setup required" }
        switch recordingState {
        case .recording: return "Recording"
        case .paused: return "Recording paused"
        case .finishing: return "Finishing recording"
        case .idle: break
        }
        if isWorking { return "Working" }
        return isReady ? "Ready" : "Loading"
    }

    private var color: Color {
        if hasError { return .orange }
        if recordingState == .paused { return .orange }
        if recordingState == .recording { return .red }
        if recordingState == .finishing { return .accentColor }
        if isWorking { return .accentColor }
        return isReady ? .green : .secondary
    }

    private var showsProgress: Bool {
        isWorking || recordingState == .finishing
    }

    var body: some View {
        HStack(spacing: 7) {
            if showsProgress {
                ProgressView()
                    .controlSize(.small)
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 7 * interfaceZoom, height: 7 * interfaceZoom)
            }

            Text(label)
                .font(.system(size: 11 * interfaceZoom, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(label)")
    }
}

struct SetupRequiredView: View {
    let message: String
    var onRetry: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.title3)

            VStack(alignment: .leading, spacing: 4) {
                Text("Transcription engine unavailable")
                    .font(.headline)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if let onRetry {
                        Button("Retry", action: onRetry)
                            .buttonStyle(.bordered)
                            .accessibilityHint("Checks again for the bundled transcription engine.")
                    }
                    Text("Reinstall the app or contact the person who shared it with you.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()
        }
        .padding(16)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.orange.opacity(0.22)))
        .accessibilityElement(children: .contain)
    }
}

struct ModelSetupView: View {
    @ObservedObject var installer: ModelInstaller

    private var percentage: String {
        "\(Int(installer.progress * 100))%"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Color.accentColor)
                .font(.title2)

            VStack(alignment: .leading, spacing: 7) {
                Text("Download the speech model")
                    .font(.headline)
                Text("Parrocchettami needs an approximately 707 MB speech model once. After setup, transcription works entirely offline.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if installer.isDownloading {
                    HStack(spacing: 10) {
                        ProgressView(value: installer.progress)
                            .accessibilityLabel("Model download progress")
                            .accessibilityValue(percentage)
                        Text(percentage)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                        Button("Cancel", action: installer.cancelDownload)
                            .buttonStyle(.borderless)
                            .accessibilityHint("Stops the model download.")
                    }
                } else {
                    HStack(spacing: 10) {
                        Button("Download Model", action: installer.startDownload)
                            .buttonStyle(.borderedProminent)
                            .accessibilityHint("Downloads the offline speech model needed for transcription.")
                        Text("Requires about 1 GB of free disk space")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                if let error = installer.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Spacer()
        }
        .padding(16)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.accentColor.opacity(0.18)))
        .accessibilityElement(children: .contain)
    }
}

struct TranscriptionProgressView: View {
    let fileName: String
    let audioDuration: TimeInterval?
    let phase: TranscriptionPhase
    var progress: Double? = nil
    var onCancel: (() -> Void)?

    @State private var startedAt = Date()
    @State private var isStopping = false

    private var durationText: String {
        guard let dur = audioDuration else { return "" }
        return Self.compactDuration(dur)
    }

    private var percentageText: String {
        guard let progress else { return "" }
        return "\(Int((progress * 100).rounded()))%"
    }

    private var progressDetail: String? {
        switch phase {
        case .transcribingSection(let current, let total):
            return "Section \(current) of \(total) · \(percentageText) complete"
        case .transcribing where progress != nil:
            return "\(percentageText) complete"
        default:
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.12))
                    Image(systemName: "waveform")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(phase.title)
                        .font(.callout.weight(.semibold))
                    HStack(spacing: 6) {
                        Text(fileName.isEmpty ? "Preparing your recording" : fileName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if !durationText.isEmpty {
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text(durationText)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                Spacer()
                if let onCancel {
                    Button(isStopping ? "Stopping…" : "Cancel") {
                        guard !isStopping else { return }
                        isStopping = true
                        onCancel()
                    }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .font(.caption)
                        .disabled(isStopping)
                        .accessibilityHint("Stops the current transcription.")
                }
            }

            if let progress {
                LiveProgressTrack(progress: progress)
                    .frame(height: 7)
                    .accessibilityLabel("Transcription progress")
                    .accessibilityValue("\(Int((progress * 100).rounded())) percent")
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .accessibilityLabel(phase.title)
                    .accessibilityValue("In progress")
            }

            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 8) {
                    if let progressDetail {
                        Text(progressDetail)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text("Elapsed \(Self.compactDuration(context.date.timeIntervalSince(startedAt)))")
                        .monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.secondary.opacity(0.14)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(phase.title), \(fileName.isEmpty ? "preparing your recording" : fileName)")
    }

    private static func compactDuration(_ duration: TimeInterval) -> String {
        let seconds = max(0, Int(duration))
        let minutes = seconds / 60
        let remainder = seconds % 60
        return minutes > 0 ? "\(minutes)m \(remainder)s" : "\(remainder)s"
    }
}

private struct LiveProgressTrack: View {
    let progress: Double

    private var normalizedProgress: Double {
        min(max(progress, 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.secondary.opacity(0.12))

                Capsule(style: .continuous)
                    .fill(Color.accentColor)
                    .frame(width: max(width * normalizedProgress, normalizedProgress > 0 ? 7 : 0))
                    .animation(.easeOut(duration: 0.24), value: normalizedProgress)
            }
            .clipShape(Capsule(style: .continuous))
        }
    }
}
