import Foundation

struct TemporaryRecordingStore {
    static let shared = TemporaryRecordingStore()

    let directory: URL

    init(directory: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("parrocchettami", isDirectory: true)) {
        self.directory = directory.standardizedFileURL
    }

    func makeRawRecordingURL() throws -> URL {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory.appendingPathComponent("recording-\(UUID().uuidString).caf")
    }

    func convertedURL(for rawURL: URL) -> URL {
        rawURL.deletingPathExtension().appendingPathExtension("wav")
    }

    func owns(_ url: URL) -> Bool {
        let standardized = url.standardizedFileURL
        guard standardized.deletingLastPathComponent().path == directory.path else { return false }
        let name = standardized.deletingPathExtension().lastPathComponent
        return name.hasPrefix("recording-")
            && UUID(uuidString: String(name.dropFirst("recording-".count))) != nil
            && ["caf", "wav"].contains(standardized.pathExtension.lowercased())
    }

    @discardableResult
    func removeIfOwned(_ url: URL?) -> Bool {
        guard let url, owns(url) else { return false }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            return true
        } catch {
            return false
        }
    }

    func removeStaleRecordings(
        olderThan age: TimeInterval = 7 * 24 * 60 * 60,
        now: Date = Date()
    ) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in urls where owns(url) {
            let modified = try? url.resourceValues(
                forKeys: [.contentModificationDateKey]
            ).contentModificationDate
            if let modified, now.timeIntervalSince(modified) >= age {
                _ = removeIfOwned(url)
            }
        }
    }
}
