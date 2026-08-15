import XCTest
@testable import Parrocchettami

final class TemporaryRecordingStoreTests: XCTestCase {
    func testGeneratedRecordingURLsAreOwnedAndRemoved() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("recording-store-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TemporaryRecordingStore(directory: directory)
        let rawURL = try store.makeRawRecordingURL()
        let wavURL = store.convertedURL(for: rawURL)
        try Data("audio".utf8).write(to: wavURL)

        XCTAssertTrue(store.owns(rawURL))
        XCTAssertTrue(store.owns(wavURL))
        XCTAssertTrue(store.removeIfOwned(wavURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: wavURL.path))
    }

    func testStoreWillNotRemoveUnownedFiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("recording-store-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TemporaryRecordingStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let unrelated = directory.appendingPathComponent("recording.wav")
        try Data("keep".utf8).write(to: unrelated)

        XCTAssertFalse(store.owns(unrelated))
        XCTAssertFalse(store.removeIfOwned(unrelated))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testStaleOwnedRecordingsAreCleaned() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("recording-store-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TemporaryRecordingStore(directory: directory)
        let rawURL = try store.makeRawRecordingURL()
        try Data("audio".utf8).write(to: rawURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 0)],
            ofItemAtPath: rawURL.path
        )

        store.removeStaleRecordings(olderThan: 60, now: Date(timeIntervalSince1970: 120))

        XCTAssertFalse(FileManager.default.fileExists(atPath: rawURL.path))
    }
}
