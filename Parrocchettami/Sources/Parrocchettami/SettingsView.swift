import SwiftUI

struct SettingsView: View {
    @AppStorage("historyRetentionLimit") private var historyRetentionLimit = 0
    @AppStorage("defaultTranscriptionLanguage") private var defaultTranscriptionLanguage = ""
    @EnvironmentObject private var appUpdater: AppUpdater
    @EnvironmentObject private var transcriber: Transcriber

    var body: some View {
        TabView {
            Form {
                Section {
                    Toggle("Beta transcription engines", isOn: Binding(
                        get: { transcriber.betaEnabled },
                        set: { enabled in Task { await transcriber.setBetaEnabled(enabled) } }
                    ))
                    .disabled(transcriber.engineLocked)
                    if transcriber.betaEnabled {
                        Picker("Engine", selection: Binding(get: { transcriber.engine }, set: { value in
                            Task { await transcriber.selectEngine(value) }
                        })) {
                            ForEach(TranscriptionEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .disabled(transcriber.engineLocked)
                        if transcriber.recordingActive {
                            Text("Finish recording before switching engines.").font(.caption)
                        } else if transcriber.isTranscribing || transcriber.batchActive {
                            Text("You can switch after this transcription or queue finishes.").font(.caption)
                        } else if transcriber.isInstalling {
                            HStack { ProgressView().controlSize(.small); Text("Preparing the speech model…") }
                        } else if let error = transcriber.cliError {
                            Label(error, systemImage: "exclamationmark.triangle")
                            if transcriber.engine != .gguf, error.localizedCaseInsensitiveContains("model") {
                                Button(transcriber.engine == .cohere ? "Download Cohere Model (871 MiB)…" : "Set Up Shared Model…") {
                                    Task { await transcriber.installSelectedModel() }
                                }
                            }
                            Button("Check Again") { Task { await transcriber.locateCLI() } }
                        } else if transcriber.cliReady {
                            Label("Ready on this Mac", systemImage: "checkmark.circle")
                        } else {
                            HStack { ProgressView().controlSize(.small); Text("Checking engine…") }
                        }
                    }
                } header: {
                    Text("Transcription engine")
                } footer: {
                    Text(transcriber.betaEnabled ? transcriber.engine.detail : "Use Parakeet by default. Turn this on to try FluidAudio or Cohere. Models download only when requested.")
                }
                Section {
                    Picker("Default language", selection: Binding(
                        get: { transcriber.engine.language(for: defaultTranscriptionLanguage).code },
                        set: { defaultTranscriptionLanguage = $0 }
                    )) {
                        ForEach(transcriber.engine.languages) { language in
                            Text(language.name).tag(language.code)
                        }
                    }

                    .disabled(transcriber.engine.languages.count == 1)
                } header: {
                    Text("Language")
                } footer: {
                    Text(transcriber.engine.language(for: defaultTranscriptionLanguage).code == defaultTranscriptionLanguage
                         ? "Applies to new files and recordings."
                         : "This engine uses Auto-detect. Your saved language is still available with compatible engines.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section {
                    Picker("Keep recent transcripts", selection: $historyRetentionLimit) {
                        Text("All transcripts").tag(0)
                        Text("50 transcripts").tag(50)
                        Text("100 transcripts").tag(100)
                        Text("250 transcripts").tag(250)
                        Text("500 transcripts").tag(500)
                    }

                } header: {
                    Text("History")
                } footer: {
                    Text(historyRetentionLimit == 0
                         ? "Transcripts are kept until you delete them."
                         : "Archived transcripts are always kept. When this limit is reached, the oldest unarchived transcripts are permanently removed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section {
                    HStack {
                        Text("Version " + appVersion)
                        Spacer()
                        Button("Check for Updates…") { appUpdater.checkForUpdates() }
                            .disabled(!appUpdater.canCheckForUpdates)
                    }
                } header: {
                    Text("Updates")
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
