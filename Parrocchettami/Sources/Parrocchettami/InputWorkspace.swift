import SwiftUI
import UniformTypeIdentifiers

enum AudioFileType {
    private static let extensions = ["wav", "wave", "mp3", "m4a", "flac", "ogg", "opus", "aif", "aiff", "aac"]
    static let contentTypes = Array(Set(extensions.compactMap { UTType(filenameExtension: $0) }))

    static func supports(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }
}

struct InputWorkspace: View {
    @Environment(\.interfaceZoom) private var interfaceZoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject var recorder: AudioRecorder

    let isReady: Bool
    let isTranscribing: Bool
    let isBatchRunning: Bool
    let elapsedTime: TimeInterval
    let onChooseFile: () -> Void
    let onToggleRecording: () -> Void
    let onStopRecording: () -> Void
    let onDiscardRecording: () -> Void
    let onDropFiles: ([URL]) -> Void
    let onDropError: (String) -> Void

    @State private var isDropTargeted = false

    var body: some View {
        Group {
            if recorder.isFinishingRecording {
                finishingRecordingCard
            } else if recorder.isRecording {
                recordingCard
            } else {
                GroupBox {
                    VStack(spacing: 0) {
                        fileDropTarget
                        Divider().padding(.leading, 28 + 32 * interfaceZoom)
                        microphoneTarget
                    }
                }
                .tutorialTarget(.input)
            }
        }
        .frame(minHeight: recorder.isRecording || recorder.isFinishingRecording ? 194 * interfaceZoom : 0)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !recorder.isRecording { recorder.refreshMics() }
        }
    }

    private var fileDropTarget: some View {
        let canImport = isReady && (!isTranscribing || isBatchRunning)
        let targeted = isDropTargeted && canImport
        return sourceRow(
            symbol: targeted ? "arrow.down.doc.fill" : "folder.fill",
            tint: .accentColor,
            title: targeted ? "Release to Import" : "Audio Files",
            buttonTitle: isBatchRunning ? "Add Files…" : "Choose Files…",
            enabled: canImport, rowAction: canImport ? onChooseFile : nil, action: onChooseFile
        ) {
            Text(isBatchRunning ? "Drop files to queue" : "Drop audio here")
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
        }
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.accentColor.opacity(targeted ? 0.1 : 0))
                .strokeBorder(Color.accentColor.opacity(targeted ? 1 : 0), lineWidth: 2)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: targeted)
        }
        .contentShape(Rectangle())
        .help("Choose one or more audio files (⌘O)")
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
    }

    private var microphoneTarget: some View {
        sourceRow(
            symbol: "mic.fill", tint: .red, title: "Microphone", buttonTitle: "Record",
            enabled: isReady && !isTranscribing && !isBatchRunning && recorder.selectedMic != nil,
            action: onToggleRecording
        ) {
            if isBatchRunning {
                Text("Available after the queue finishes")
                    .foregroundStyle(.secondary)
            } else {
                microphonePicker
            }
        }
        .help("Start recording (⌘R)")
    }

    private func sourceRow(
        symbol: String, tint: Color, title: String, buttonTitle: String,
        enabled: Bool, rowAction: (() -> Void)? = nil, action: @escaping () -> Void,
        @ViewBuilder detail: () -> some View
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 26 * interfaceZoom))
                .foregroundStyle(tint.gradient)
                .frame(width: 32 * interfaceZoom)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2 * interfaceZoom) {
                Text(title)
                    .font(.system(size: 14 * interfaceZoom, weight: .semibold))
                    .allowsHitTesting(false)
                detail()
                    .font(.system(size: 12 * interfaceZoom))
                    .frame(minHeight: 20 * interfaceZoom, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: action) {
                Text(buttonTitle)
                    .frame(minWidth: 94)
            }
            .controlSize(.large)
            .modifier(AdaptiveGlassButtonStyle())
            .fixedSize()
            .disabled(!enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14 * interfaceZoom)
        .background {
            if let rowAction {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: rowAction)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var recordingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label(recorder.isPaused ? "Recording paused" : "Recording", systemImage: "record.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.red)
                RollingTimerView(elapsedTime: elapsedTime)
                    .foregroundStyle(.red)
                Spacer()
            }

            VStack(spacing: 8) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 28 * interfaceZoom, weight: .medium))
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse, isActive: !recorder.isPaused && !reduceMotion)

                LiveWaveform(meter: recorder.levelMeter)
                    .frame(height: 28)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 8) {
                Button(recorder.isPaused ? "Resume" : "Pause", action: onToggleRecording)
                    .buttonStyle(.bordered)
                    .help("Pause or resume recording (⌘R)")

                Button("Finish", action: onStopRecording)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .help("Finish and transcribe (⌘↩)")

                Button("Discard", action: onDiscardRecording)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.red.opacity(0.22), lineWidth: 1)
        }
    }

    private var finishingRecordingCard: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.regular)

            VStack(spacing: 4) {
                Text("Finishing recording")
                    .font(.headline)
                Text("Preparing your audio for transcription…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Finishing recording. Preparing your audio for transcription.")
    }

    @ViewBuilder
    private var microphonePicker: some View {
        if recorder.availableMics.isEmpty {
            Text("No microphone found")
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            Picker("Microphone", selection: $recorder.selectedMic) {
                ForEach(recorder.availableMics) { microphone in
                    Text(microphone.name).tag(Optional(microphone))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .buttonStyle(.borderless)
            .controlSize(.small)
            .padding(.leading, -3)
            .frame(maxWidth: 260 * interfaceZoom, alignment: .leading)
            .help(recorder.selectedMic?.name ?? "Select microphone")
            .accessibilityLabel("Microphone")
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard isReady, (!isTranscribing || isBatchRunning),
              !recorder.isRecording, !recorder.isFinishingRecording,
              !providers.isEmpty else { return false }

        let accumulator = DropAccumulator(expectedCount: providers.count)
        for (index, provider) in providers.enumerated() {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                accumulator.append(index: index, item: item, error: error) { urls, firstError in
                    DispatchQueue.main.async {
                        if !urls.isEmpty {
                            onDropFiles(urls)
                        }
                        if let firstError { onDropError(firstError) }
                    }
                }
            }
        }
        return true
    }

}

private final class DropAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: Int
    private var urls: [Int: URL] = [:]
    private var firstError: String?

    init(expectedCount: Int) {
        remaining = expectedCount
    }

    func append(
        index: Int,
        item: NSSecureCoding?,
        error: Error?,
        completion: ([URL], String?) -> Void
    ) {
        lock.lock()
        defer { lock.unlock() }

        if let error, firstError == nil {
            firstError = "A dropped file could not be opened: \(error.localizedDescription)"
        } else if let url = Self.url(from: item) {
            if AudioFileType.supports(url) {
                urls[index] = url
            } else if firstError == nil {
                firstError = "“\(url.lastPathComponent)” is not a supported audio file."
            }
        } else if firstError == nil {
            firstError = "A dropped item is not a file that Parrocchettami can open."
        }

        remaining -= 1
        if remaining == 0 {
            completion(urls.sorted(by: { $0.key < $1.key }).map(\.value), firstError)
        }
    }

    private static func url(from item: NSSecureCoding?) -> URL? {
        if let data = item as? Data {
            return URL(dataRepresentation: data, relativeTo: nil)
        }
        if let url = item as? URL { return url }
        if let url = item as? NSURL { return url as URL }
        return nil
    }
}

private struct RollingTimerView: View {
    let elapsedTime: TimeInterval

    private var minutes: Int { Int(elapsedTime) / 60 }
    private var seconds: Int { Int(elapsedTime) % 60 }

    var body: some View {
        HStack(spacing: 1) {
            Text("\(minutes)")
                .contentTransition(.numericText())
            Text(":")
            Text(String(format: "%02d", seconds))
                .contentTransition(.numericText())
        }
        .font(.system(.callout, design: .monospaced))
    }
}

private struct LiveWaveform: View {
    @ObservedObject var meter: AudioLevelMeter

    private var levels: [Float] {
        meter.levels
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(Color.red.opacity(0.85))
                    .frame(width: 2.5, height: max(3, CGFloat(level) * 36))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int(((levels.max() ?? 0) * 100).rounded())) percent")
    }
}
