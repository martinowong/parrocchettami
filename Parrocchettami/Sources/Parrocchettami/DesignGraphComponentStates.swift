#if DEBUG
import SwiftUI

struct DesignGraphComponentStates: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            DesignGraphNodeCard(
                id: "icon-scale",
                title: "Icon scale",
                subtitle: "A single production sizing vocabulary across context levels.",
                tags: ["icons", "consistency"]
            ) {
                HStack(spacing: 30) {
                    iconSample("Inline", role: .inline)
                    iconSample("Control", role: .control)
                    iconSample("Section", role: .section)
                    iconSample("Feature", role: .feature)
                }
            }

            DesignGraphNodeCard(
                id: "button-states",
                title: "Button states",
                subtitle: "Enabled, destructive, selected and unavailable geometry.",
                tags: ["buttons", "states"]
            ) {
                HStack(spacing: 12) {
                    Button("Choose File") {}
                        .buttonStyle(.borderedProminent)
                    Button("Record") {}
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    Button("Selected") {}
                        .buttonStyle(.bordered)
                        .tint(.accentColor)
                    Button("Unavailable") {}
                        .buttonStyle(.bordered)
                        .disabled(true)
                }
            }

            DesignGraphNodeCard(
                id: "menu-states",
                title: "Menu states",
                subtitle: "Short labels, clear selection and disabled recovery states.",
                tags: ["menus", "selection"]
            ) {
                HStack(spacing: 16) {
                    Menu("Markdown") {
                        Button("Markdown") {}
                        Button("Rich Text") {}
                        Button("Timestamped") {}
                        Button("SRT") {}
                    }
                    Menu("Speaker 2") {
                        Button("Speaker 1") {}
                        Button("Speaker 2") {}
                        Divider()
                        Button("Create Speaker 3") {}
                    }
                    Menu("Assign speaker") {
                        Button("Reset transcript edits first") {}
                            .disabled(true)
                    }
                    .disabled(true)
                }
            }

            DesignGraphNodeCard(
                id: "window-widths",
                title: "Window-width boundary",
                subtitle: "The same action hierarchy at compact and wide widths.",
                tags: ["responsive", "window"]
            ) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        widthTile("Compact", width: 240)
                        widthTile("Standard", width: 340)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        widthTile("Compact", width: 240)
                        widthTile("Standard", width: 340)
                    }
                }
            }
        }
    }

    private func iconSample(_ title: String, role: AppIconRole) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform")
                .appIcon(role, weight: .semibold)
                .foregroundStyle(.tint)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(width: 90, height: 76)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func widthTile(_ title: String, width: CGFloat) -> some View {
        HStack {
            Label(title, systemImage: "waveform")
                .font(.callout.weight(.medium))
            Spacer()
            Button("Edit") {}
                .buttonStyle(.bordered)
            Button("Export") {}
                .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .frame(width: width)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

#endif
