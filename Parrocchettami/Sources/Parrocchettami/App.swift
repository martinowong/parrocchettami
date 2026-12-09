import SwiftUI

@main
struct ParrocchettamiApp: App {
    @StateObject private var transcriber = Transcriber()
    @StateObject private var appUpdater = AppUpdater()
    @StateObject private var interfaceZoom = InterfaceZoomController()
    @StateObject private var history = HistoryManager()

    init() {
        NSApplication.shared.dockTile.badgeLabel = "Lab"
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(transcriber)
                .environmentObject(appUpdater)
                .environmentObject(interfaceZoom)
                .environmentObject(history)
                .frame(minWidth: 860, minHeight: 580)
                .onAppear { Task { await transcriber.locateCLI() } }
        }
        .commands {
            ParrocchettamiCommands(interfaceZoom: interfaceZoom)

            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    appUpdater.checkForUpdates()
                }
                .disabled(!appUpdater.canCheckForUpdates)
            }
        }
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environmentObject(transcriber)
                .environmentObject(appUpdater)
                .environmentObject(history)
        }
        .windowResizability(.automatic)
    }
}
