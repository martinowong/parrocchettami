import SwiftUI
import UniformTypeIdentifiers

struct InputWorkspace: View {
    @Environment(\.interfaceZoom) private var interfaceZoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject var recorder: AudioRecorder

    let isReady: Bool
    let isTranscribing: Bool
    let elapsedTime: TimeInterval
    let onChooseFile: () -> Void
    let onToggleRecording: () -> Void
    let onStopRecording: () -> Void
    let onDiscardRecording: () -> Void
    let onDropFile: (URL) -> Void
    let onDropError: (String) -> Void

    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            sourceActions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var sourceActions: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8 * interfaceZoom) {
                sourceActionLayout
            }
        } else {
            sourceActionLayout
        }
    }

    private var sourceActionLayout: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16 * interfaceZoom) {
                fileDropTarget
                recordingAction
            }

            VStack(spacing: 16 * interfaceZoom) {
                fileDropTarget
                recordingAction
            }
        }
        .frame(minHeight: 226 * interfaceZoom)
    }

    private var fileDropTarget: some View {
        Button(action: onChooseFile) {
            SourceActionTile(tint: .blue,
                             symbol: isDropTargeted ? "arrow.down.doc.fill" : "waveform.badge.plus",
                             title: isDropTargeted ? "Drop to transcribe" : "Choose an audio file",
                             subtitle: isDropTargeted ? "Release to start transcription" : "or drag and drop it here",
                             detail: isDropTargeted ? nil : "All common audio formats") {
                Label("Drop a file here", systemImage: "arrow.down.doc")
                    .lineLimit(1)
                Spacer(minLength: 12)
                ShortcutHint("⌘O", tint: .blue)
            }
        }
        .buttonStyle(SourceActionButtonStyle(tint: .blue, isEmphasized: isDropTargeted))
        .frame(maxWidth: .infinity, minHeight: 226 * interfaceZoom)
        .keyboardShortcut("o", modifiers: .command)
        .disabled(recorder.isRecording || recorder.isFinishingRecording || !isReady || isTranscribing)
        .help("Choose audio to transcribe (⌘O)")
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Choose an audio file")
        .accessibilityHint("Choose a file or drag audio into this area.")
        .tutorialTarget(.input)
    }

    private var recordingAction: some View {
        Group {
            if recorder.isFinishingRecording {
                finishingRecordingCard
            } else if recorder.isRecording {
                recordingCard
            } else {
                idleRecordingAction
            }
        }
        .frame(maxWidth: .infinity, minHeight: 226 * interfaceZoom)
    }

    private var idleRecordingAction: some View {
        SourceActionTile(
            tint: .red,
            symbol: "mic.fill",
            title: "Record from microphone",
            subtitle: "Capture a new recording"
        ) {
            HStack(spacing: 12) {
                microphonePicker
                    .frame(width: 170 * interfaceZoom, alignment: .leading)

                Button(action: onToggleRecording) {
                    Label("Record", systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!isReady || isTranscribing || recorder.isFinishingRecording)
                .fixedSize()
                .layoutPriority(1)
                .help("Start recording (⌘R)")
                .accessibilityHint("Starts recording from the selected microphone.")
            }
        }
        .background(Color.clear)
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
                    .appIcon(.feature, weight: .semibold)
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse, isActive: !recorder.isPaused && !reduceMotion)

                LiveWaveform(meter: recorder.levelMeter)
                    .frame(height: 28)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 8) {
                Button(recorder.isPaused ? "Resume" : "Pause", action: onToggleRecording)
                    .buttonStyle(.bordered)
                    .keyboardShortcut("r", modifiers: .command)

                Button("Finish", action: onStopRecording)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .keyboardShortcut(.return, modifiers: .command)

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
            .frame(maxWidth: 200)
            .accessibilityLabel("Microphone")
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard isReady, !isTranscribing, !recorder.isRecording, !recorder.isFinishingRecording,
              let provider = providers.first else { return false }

        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            if let error {
                DispatchQueue.main.async {
                    onDropError("The dropped file could not be opened: \(error.localizedDescription)")
                }
                return
            }
            let droppedURL: URL?
            if let data = item as? Data {
                droppedURL = URL(dataRepresentation: data, relativeTo: nil)
            } else if let url = item as? URL {
                droppedURL = url
            } else if let url = item as? NSURL {
                droppedURL = url as URL
            } else {
                droppedURL = nil
            }

            guard let url = droppedURL else {
                DispatchQueue.main.async {
                    onDropError("The dropped item is not a file that Parrocchettami can open.")
                }
                return
            }
            guard SupportedAudioFormats.contains(url) else {
                DispatchQueue.main.async {
                    onDropError(SupportedAudioFormats.unsupportedFileMessage(for: url))
                }
                return
            }
            DispatchQueue.main.async {
                onDropFile(url)
            }
        }
        return true
    }

}

private struct SourceIcon: View {
    @Environment(\.interfaceZoom) private var interfaceZoom

    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .appIcon(.feature, weight: .semibold)
            .foregroundStyle(color)
            .frame(width: 58 * interfaceZoom, height: 58 * interfaceZoom)
            .background(.regularMaterial, in: Circle())
            .background {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [color.opacity(0.18), color.opacity(0.04)],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: 42 * interfaceZoom
                        )
                    )
            }
            .overlay {
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.72), color.opacity(0.24)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
            .shadow(color: color.opacity(0.10), radius: 8, y: 3)
            .shadow(color: Color.black.opacity(0.04), radius: 3, y: 2)
    }
}

private struct SourceActionTile<Footer: View>: View {
    @Environment(\.interfaceZoom) private var interfaceZoom

    let tint: Color
    let symbol: String
    let title: String
    let subtitle: String
    let detail: String?
    @ViewBuilder let footer: () -> Footer

    init(tint: Color,
         symbol: String,
         title: String,
         subtitle: String,
         detail: String? = nil,
         @ViewBuilder footer: @escaping () -> Footer) {
        self.tint = tint
        self.symbol = symbol
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.footer = footer
    }

    var body: some View {
        VStack(spacing: 18 * interfaceZoom) {
            VStack(spacing: 9 * interfaceZoom) {
                SourceIcon(symbol: symbol, color: tint)

                Text(title)
                    .font(.system(size: 15 * interfaceZoom, weight: .semibold))

                Text(subtitle)
                    .font(.system(size: 13 * interfaceZoom))
                    .foregroundStyle(.secondary)

                Text(detail ?? " ")
                    .font(.system(size: 11 * interfaceZoom))
                    .foregroundStyle(.tertiary)
                    .opacity(detail == nil ? 0 : 1)
                    .accessibilityHidden(detail == nil)
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 10, content: footer)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(20 * interfaceZoom)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(SourceCardSurface(tint: tint, cornerRadius: 16 * interfaceZoom))
    }
}

private struct SourceCardSurface: ViewModifier {
    let tint: Color
    let cornerRadius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: shape)
                .overlay {
                    shape
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: tint.opacity(0.105), location: 0),
                                    .init(color: tint.opacity(0.025), location: 0.42),
                                    .init(color: Color.clear, location: 0.78)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .allowsHitTesting(false)
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.74),
                                Color.white.opacity(0.22),
                                tint.opacity(0.22)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                }
                .shadow(color: tint.opacity(0.05), radius: 14, y: 7)
                .shadow(color: Color.black.opacity(0.055), radius: 7, y: 4)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay {
                    shape
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.09), tint.opacity(0.015), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .allowsHitTesting(false)
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.65), tint.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                }
                .shadow(color: tint.opacity(0.045), radius: 13, y: 6)
                .shadow(color: Color.black.opacity(0.055), radius: 7, y: 4)
        }
    }
}

private struct ShortcutHint: View {
    let key: String
    let tint: Color

    init(_ key: String, tint: Color) {
        self.key = key
        self.tint = tint
    }

    var body: some View {
        Text(key)
            .font(.system(.callout, design: .rounded).weight(.medium))
            .foregroundStyle(tint)
            .fixedSize()
            .accessibilityLabel("Keyboard shortcut \(key)")
    }
}

private struct SourceActionButtonStyle: ButtonStyle {
    let tint: Color
    let isEmphasized: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(tint.opacity(isEmphasized ? 0.10 : (configuration.isPressed ? 0.055 : 0)))

                if isEmphasized {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(tint.opacity(0.65), lineWidth: 2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .brightness(configuration.isPressed ? -0.012 : 0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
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
