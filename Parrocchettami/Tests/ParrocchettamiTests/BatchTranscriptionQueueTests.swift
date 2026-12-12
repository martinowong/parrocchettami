import XCTest
@testable import Parrocchettami

@MainActor
final class BatchTranscriptionQueueTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "BatchTranscriptionQueueTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testEngineChangeRepairsOnlyUnsupportedWaitingFiles() throws {
        let queue = BatchTranscriptionQueue(defaults: defaults, persistenceKey: "queue")
        queue.enqueue([try temporaryAudio(named: "one.wav")], languageCode: "it", languageName: "Italian")
        queue.enqueue([try temporaryAudio(named: "two.wav")], languageCode: "sv", languageName: "Swedish")
        queue.useAutoDetectForUnsupportedLanguages(in: .cohere)
        XCTAssertEqual(queue.jobs.map(\.languageCode), ["it", ""])
        let restored = BatchTranscriptionQueue(defaults: defaults, persistenceKey: "queue")
        XCTAssertEqual(restored.jobs.map(\.languageCode), ["it", ""])
        XCTAssertTrue(restored.jobs.allSatisfy { $0.isCompatible(with: TranscriptionEngine.cohere.languages) })
    }

    func testEnqueueStagesInInputOrderWithoutStarting() throws {
        let first = try temporaryAudio(named: "first.wav")
        let second = try temporaryAudio(named: "second.wav")
        let queue = BatchTranscriptionQueue(defaults: defaults, persistenceKey: "queue")

        queue.enqueue([first, second], languageCode: "en", languageName: "English")

        XCTAssertEqual(queue.jobs.map(\.displayName), ["first.wav", "second.wav"])
        XCTAssertFalse(queue.isRunning)
        XCTAssertEqual(queue.pendingCount, 2)
    }

    func testWaitingJobsCanBeReorderedAndCustomized() throws {
        let first = try temporaryAudio(named: "alpha.wav")
        let second = try temporaryAudio(named: "beta.wav")
        let queue = BatchTranscriptionQueue(defaults: defaults, persistenceKey: "queue")
        queue.enqueue([first, second], languageCode: "", languageName: "Auto-detect")

        let secondID = try XCTUnwrap(queue.jobs.last?.id)
        queue.moveWaitingJob(secondID, earlier: true)
        queue.updateLanguage(code: "it", name: "Italian", for: secondID)

        XCTAssertEqual(queue.jobs.first?.displayName, "beta.wav")
        XCTAssertEqual(queue.jobs.first?.languageCode, "it")
    }

    func testPendingQueueRestoresAcrossLaunches() throws {
        let file = try temporaryAudio(named: "restore.wav")
        let firstQueue = BatchTranscriptionQueue(defaults: defaults, persistenceKey: "queue")
        firstQueue.enqueue([file], languageCode: "fr", languageName: "French")

        let restored = BatchTranscriptionQueue(defaults: defaults, persistenceKey: "queue")

        XCTAssertEqual(restored.jobs.count, 1)
        XCTAssertEqual(restored.jobs.first?.displayName, "restore.wav")
        XCTAssertEqual(restored.jobs.first?.languageName, "French")
        XCTAssertEqual(restored.jobs.first?.status, .waiting)
    }

    func testStartProcessesEveryWaitingJobInOrder() async throws {
        let first = try temporaryAudio(named: "one.wav")
        let second = try temporaryAudio(named: "two.wav")
        let queue = BatchTranscriptionQueue(defaults: defaults, persistenceKey: "queue")
        queue.enqueue([first, second], languageCode: "", languageName: "Auto-detect")
        var processedNames: [String] = []
        let completed = expectation(description: "Both queued files complete")
        completed.expectedFulfillmentCount = 2

        queue.start(
            transcribe: { url, _ in
                processedNames.append(url.lastPathComponent)
                return TranscriptionResult(text: url.lastPathComponent, words: [], frameSec: 0.08)
            },
            onComplete: { _, _ in
                completed.fulfill()
                return UUID()
            }
        )

        await fulfillment(of: [completed], timeout: 1)
        await Task.yield()

        XCTAssertEqual(processedNames, ["one.wav", "two.wav"])
        XCTAssertEqual(queue.completedCount, 2)
        XCTAssertEqual(queue.pendingCount, 0)
    }

    private func temporaryAudio(named name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParrocchettamiQueueTests", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try Data([0]).write(to: url)
        return url
    }
}
