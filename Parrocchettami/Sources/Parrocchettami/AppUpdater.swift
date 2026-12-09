import Combine
import Foundation

final class AppUpdater: ObservableObject {
    @Published private(set) var canCheckForUpdates = false

    func checkForUpdates() {
        // Experimental builds must never install a release from the regular app's feed.
    }
}
