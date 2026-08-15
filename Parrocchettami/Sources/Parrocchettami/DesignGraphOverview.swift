#if DEBUG
import SwiftUI

struct DesignGraphOverview: View {
    private let axes = [
        ("Surface", "Screens · Input · Progress · Editor · History · Components"),
        ("State", "Resting · Selection · Disabled · Error · Recovery"),
        ("Content", "Empty · Typical · Long · Malformed · Search result"),
        ("Environment", "Compact · Wide · 80–140% zoom · Light · Dark")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            DesignGraphNodeCard(
                id: "primary-flow",
                title: "Primary product flow",
                subtitle: "Screens and stateful transitions represented by this graph.",
                tags: ["screen", "flow"]
            ) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { flow }
                    VStack(alignment: .leading, spacing: 10) { flow }
                }
            }

            DesignGraphNodeCard(
                id: "state-axes",
                title: "State axes",
                subtitle: "Combine meaningful boundaries instead of generating every permutation.",
                tags: ["coverage", "matrix"]
            ) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 12) {
                    ForEach(axes, id: \.0) { axis in
                        GridRow {
                            Text(axis.0)
                                .font(.callout.weight(.semibold))
                            Text(axis.1)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            DesignGraphNodeCard(
                id: "coverage-rules",
                title: "Coverage rules",
                subtitle: "The graph is a review surface, not a second implementation.",
                tags: ["policy"]
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    rule("Use real production views wherever their state can be injected.")
                    rule("Every regression-prone interaction gets a stable node identifier.")
                    rule("Release builds contain neither the graph nor its deterministic fixture hooks.")
                    rule("Add a node whenever a bug reveals a previously missing state.")
                    rule("Hover, focus, drag and native menu presentation are verified interactively; static nodes never claim to force them.")
                }
            }
        }
    }

    @ViewBuilder
    private var flow: some View {
        flowNode("Audio input", symbol: "waveform.badge.plus", tint: .blue)
        arrow
        flowNode("Transcription", symbol: "waveform", tint: .purple)
        arrow
        flowNode("Diarization", symbol: "person.2.wave.2", tint: .orange)
        arrow
        flowNode("Editor", symbol: "text.cursor", tint: .green)
        arrow
        flowNode("Export", symbol: "square.and.arrow.up", tint: .blue)
    }

    private var arrow: some View {
        Image(systemName: "arrow.right")
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func flowNode(_ title: String, symbol: String, tint: Color) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
            Text(title)
                .font(.caption.weight(.medium))
        }
        .frame(width: 112, height: 72)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(tint.opacity(0.18)))
    }

    private func rule(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.callout)
            .foregroundStyle(.secondary)
            .symbolRenderingMode(.hierarchical)
    }
}

#endif
