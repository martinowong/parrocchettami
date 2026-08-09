import SwiftUI

struct SettingsView: View {
    @AppStorage("historyRetentionLimit") private var historyRetentionLimit = 0
    @AppStorage("defaultTranscriptionLanguage") private var defaultTranscriptionLanguage = ""
    @EnvironmentObject private var appUpdater: AppUpdater

    var body: some View {
        TabView {
            Form {
                Section("Transcription") {
                    Picker("Default language", selection: $defaultTranscriptionLanguage) {
                        ForEach(TranscriptionLanguage.supported) { language in
                            Text(language.name).tag(language.code)
                        }
                    }

                    Text("Used when you start a new transcription. You can still change the language from the main window.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section("History") {
                    Picker("Keep recent transcripts", selection: $historyRetentionLimit) {
                        Text("All transcripts").tag(0)
                        Text("50 transcripts").tag(50)
                        Text("100 transcripts").tag(100)
                        Text("250 transcripts").tag(250)
                        Text("500 transcripts").tag(500)
                    }

                    Text(historyRetentionLimit == 0
                         ? "Transcripts are kept until you delete them."
                         : "Archived transcripts are always kept. When this limit is reached, the oldest unarchived transcripts are permanently removed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section("Updates") {
                    LabeledContent("Version", value: appVersion)

                    Button("Check for Updates…") {
                        appUpdater.checkForUpdates()
                    }
                    .disabled(!appUpdater.canCheckForUpdates)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .tabItem {
                Label("General", systemImage: "gearshape")
            }

            AnalyticsSettingsView()
                .tabItem {
                    Label("Activity", systemImage: "chart.bar.xaxis")
                }
        }
        .frame(
            minWidth: 520,
            idealWidth: 620,
            maxWidth: .infinity,
            minHeight: 440,
            idealHeight: 560,
            maxHeight: .infinity
        )
        .background(SettingsWindowConfigurator())
    }

    private var appVersion: String {
        let shortVersion = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "Development"
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String

        guard let build, build != shortVersion else {
            return shortVersion
        }
        return "\(shortVersion) (\(build))"
    }
}

private struct SettingsWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        scheduleConfiguration(for: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        scheduleConfiguration(for: nsView)
    }

    private func scheduleConfiguration(for view: NSView) {
        for delay in [0.0, 0.15, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                configure(view.window)
            }
        }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.styleMask.insert(.resizable)
        window.contentMinSize = NSSize(width: 520, height: 440)
        window.contentMaxSize = NSSize(width: 10_000, height: 10_000)
        window.maxSize = NSSize(width: 10_000, height: 10_000)
        window.standardWindowButton(.zoomButton)?.isEnabled = true
    }
}
