import SwiftUI

struct SettingsView: View {
    @AppStorage("historyRetentionLimit") private var historyRetentionLimit = 0
    @AppStorage("speakerDiarizationEnabled") private var speakerDiarizationEnabled = false
    @AppStorage("speakerDiarizationExpectedCount") private var speakerDiarizationExpectedCount =
        SpeakerCountPreference.defaultCount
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

                Section("Experimental") {
                    Toggle("Identify speakers", isOn: $speakerDiarizationEnabled)

                    Picker("Number of speakers", selection: speakerCountSelection) {
                        ForEach(SpeakerCountPreference.supportedCounts, id: \.self) { count in
                            Text("\(count) speakers").tag(count)
                        }
                    }
                    .disabled(!speakerDiarizationEnabled)

                    Text("Choose how many people are speaking for reliable separation. The first use downloads approximately 25 MB; audio remains on this Mac.")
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
            minWidth: 560,
            idealWidth: 600,
            minHeight: 520,
            idealHeight: 620
        )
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

    private var speakerCountSelection: Binding<Int> {
        Binding(
            get: { SpeakerCountPreference.normalized(speakerDiarizationExpectedCount) },
            set: { speakerDiarizationExpectedCount = $0 }
        )
    }
}
