import SwiftUI

/// A clearly labeled, non-interactive queue example used only by the guided tour.
struct TutorialQueuePreview: View {
    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            queueRow(
                name: "Team interview.m4a",
                status: "Transcribing · about 30 seconds left",
                systemImage: nil,
                progress: 0.62
            )
            Divider().padding(.leading, 62)
            queueRow(
                name: "Research notes.wav",
                status: "Next · English",
                systemImage: "clock",
                progress: nil
            )
            Divider().padding(.leading, 62)
            queueRow(
                name: "Customer call.mp3",
                status: "Waiting · Auto-detect",
                systemImage: "clock",
                progress: nil
            )

            Divider()

            HStack {
                Label("Files run one at a time", systemImage: "memorychip")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Pause After Current") {}
                    .buttonStyle(.borderless)
                    .disabled(true)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: 760)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .tutorialTarget(.queue)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Example transcription queue. One file is transcribing and two are waiting.")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 40, height: 40)
                    .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Transcription queue")
                            .font(.title2.weight(.semibold))
                        Text("EXAMPLE")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: Capsule())
                    }
                    Text("1 active · 2 waiting")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Add Audio…") {}
                    .buttonStyle(.bordered)
                    .disabled(true)
                    .accessibilityHidden(true)
            }

            ProgressView(value: 0.21)
                .progressViewStyle(.linear)
                .accessibilityLabel("Example queue progress")
                .accessibilityValue("21 percent")
        }
        .padding(20)
    }

    private func queueRow(
        name: String,
        status: String,
        systemImage: String?,
        progress: Double?
    ) -> some View {
        HStack(spacing: 13) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(width: 28)

            VStack(alignment: .leading, spacing: 5) {
                Text(name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let progress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 330)
                        .accessibilityLabel("Example file progress")
                        .accessibilityValue("62 percent")
                }
            }

            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }
}
