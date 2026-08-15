#if DEBUG
import AppKit
import SwiftUI

enum DesignGraphSurface: String, CaseIterable, Identifiable {
    case overview
    case screens
    case input
    case progress
    case editor
    case history
    case components

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .screens: return "Product Screens"
        case .input: return "Audio Input"
        case .progress: return "Progress & Errors"
        case .editor: return "Transcript Editor"
        case .history: return "History"
        case .components: return "Core Components"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "point.3.connected.trianglepath.dotted"
        case .screens: return "macwindow.on.rectangle"
        case .input: return "waveform.badge.plus"
        case .progress: return "clock.arrow.trianglehead.counterclockwise.rotate.90"
        case .editor: return "text.cursor"
        case .history: return "clock.arrow.circlepath"
        case .components: return "square.grid.2x2"
        }
    }
}

enum DesignGraphCatalog {
    static let nodeIDs: [DesignGraphSurface: [String]] = [
        .overview: ["primary-flow", "state-axes", "coverage-rules"],
        .screens: ["screen-input-wide", "screen-input-compact", "screen-progress", "screen-result"],
        .input: ["input-ready", "input-unavailable", "input-no-microphone", "microphone-permission-denied", "recording-active", "recording-paused", "recording-finishing"],
        .progress: ["status-badges", "setup-error", "model-download-ready", "model-downloading", "model-download-failed", "transcribing", "diarizing", "diarization-unavailable", "diarization-failed", "chunked-progress"],
        .editor: ["markdown-rendered", "markdown-malformed", "markdown-repairable", "speaker-contextual", "editor-scrolled", "confidence-review"],
        .history: ["history-empty", "history-no-results", "history-search-results", "history-archived"],
        .components: ["icon-scale", "button-states", "menu-states", "window-widths"]
    ]

    static var totalNodeCount: Int {
        nodeIDs.values.reduce(0) { $0 + $1.count }
    }

    static func count(for surface: DesignGraphSurface) -> Int {
        nodeIDs[surface]?.count ?? 0
    }
}

struct DesignGraphView: View {
    private enum Appearance: String, CaseIterable, Identifiable {
        case system = "System"
        case light = "Light"
        case dark = "Dark"

        var id: String { rawValue }

        var colorScheme: ColorScheme? {
            switch self {
            case .system: return nil
            case .light: return .light
            case .dark: return .dark
            }
        }
    }

    private enum CanvasWidth: String, CaseIterable, Identifiable {
        case compact = "Compact"
        case standard = "Standard"
        case wide = "Wide"

        var id: String { rawValue }

        var width: CGFloat {
            switch self {
            case .compact: return 560
            case .standard: return 780
            case .wide: return 1040
            }
        }
    }

    @SceneStorage("designGraph.surface") private var selectedSurfaceRaw = DesignGraphSurface.overview.rawValue
    @State private var appearance: Appearance = .system
    @State private var canvasWidth: CanvasWidth = .wide
    @State private var zoom = 1.0

    private var selectedSurface: Binding<DesignGraphSurface?> {
        Binding(
            get: { DesignGraphSurface(rawValue: selectedSurfaceRaw) ?? .overview },
            set: { selectedSurfaceRaw = ($0 ?? .overview).rawValue }
        )
    }

    var body: some View {
        NavigationSplitView {
            List(DesignGraphSurface.allCases, selection: selectedSurface) { surface in
                Label {
                    HStack {
                        Text(surface.title)
                        Spacer()
                        Text("\(DesignGraphCatalog.count(for: surface))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                } icon: {
                    Image(systemName: surface.symbol)
                }
                .tag(surface)
            }
            .navigationTitle("Design Graph")
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 260)
        } detail: {
            VStack(spacing: 0) {
                graphToolbar
                Divider()
                graphCanvas
            }
            .navigationTitle(currentSurface.title)
        }
        .frame(minWidth: 900, minHeight: 640)
        .preferredColorScheme(appearance.colorScheme)
        .environment(\.interfaceZoom, zoom)
    }

    private var currentSurface: DesignGraphSurface {
        DesignGraphSurface(rawValue: selectedSurfaceRaw) ?? .overview
    }

    private var graphToolbar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(currentSurface.title)
                    .font(.headline)
                Text("Deterministic, interactive development states")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("Canvas", selection: $canvasWidth) {
                ForEach(CanvasWidth.allCases) { width in
                    Text(width.rawValue).tag(width)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 230)

            Picker("Zoom", selection: $zoom) {
                Text("80%").tag(0.8)
                Text("100%").tag(1.0)
                Text("140%").tag(1.4)
            }
            .labelsHidden()
            .frame(width: 92)

            Picker("Appearance", selection: $appearance) {
                ForEach(Appearance.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .labelsHidden()
            .frame(width: 100)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var graphCanvas: some View {
        ScrollView([.horizontal, .vertical]) {
            Group {
                switch currentSurface {
                case .overview:
                    DesignGraphOverview()
                case .screens:
                    DesignGraphScreenStates()
                case .input:
                    DesignGraphInputStates()
                case .progress:
                    DesignGraphProgressStates()
                case .editor:
                    DesignGraphEditorStates()
                case .history:
                    DesignGraphHistoryStates()
                case .components:
                    DesignGraphComponentStates()
                }
            }
            .frame(width: canvasWidth.width, alignment: .topLeading)
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct DesignGraphNodeCard<Content: View>: View {
    let id: String
    let title: String
    let subtitle: String
    let tags: [String]
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        Text(tag)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.quaternary.opacity(0.7), in: Capsule())
                    }
                }
            }

            content
        }
        .padding(18)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.primary.opacity(0.10)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("design-graph-node-\(id)")
    }
}

#Preview("Parrocchettami Design Graph") {
    DesignGraphView()
        .frame(width: 1_220, height: 820)
}
#endif
