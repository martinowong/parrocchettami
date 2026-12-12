import Foundation

struct BatchTranscriptionJob: Identifiable, Equatable {
    enum Status: Equatable {
        case waiting
        case transcribing
        case completed(historyEntryID: UUID)
        case failed(message: String)
        case cancelled

        var isTerminal: Bool {
            switch self {
            case .completed, .failed, .cancelled: true
            case .waiting, .transcribing: false
            }
        }
    }

    let id: UUID
    let sourceURL: URL
    let displayName: String
    var languageCode: String
    var languageName: String
    var audioDuration: TimeInterval?
    var status: Status

    func isCompatible(with languages: [TranscriptionLanguage]) -> Bool {
        languages.contains { $0.code == languageCode }
    }

    init(
        id: UUID = UUID(),
        sourceURL: URL,
        displayName: String? = nil,
        languageCode: String,
        languageName: String,
        audioDuration: TimeInterval? = nil,
        status: Status = .waiting
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.displayName = displayName ?? sourceURL.lastPathComponent
        self.languageCode = languageCode
        self.languageName = languageName
        self.audioDuration = audioDuration
        self.status = status
    }
}

@MainActor
final class BatchTranscriptionQueue: ObservableObject {
    @Published private(set) var jobs: [BatchTranscriptionJob] = []
    @Published private(set) var activeJobID: UUID?
    @Published private(set) var isRunning = false
    @Published private(set) var isPaused = false

    private var onStop: (() -> Void)?
    private var runnerTask: Task<Void, Never>?
    private var completedResults: [UUID: TranscriptionResult] = [:]
    private var bookmarks: [UUID: Data] = [:]
    private let defaults: UserDefaults
    private let persistenceKey: String

    init(defaults: UserDefaults = .standard, persistenceKey: String = "pendingTranscriptionQueueV1") {
        self.defaults = defaults
        self.persistenceKey = persistenceKey
        jobs = Self.restoreJobs(from: defaults.data(forKey: persistenceKey))
    }

    var pendingCount: Int {
        jobs.filter { $0.status == .waiting }.count
    }

    var completedCount: Int {
        jobs.filter {
            if case .completed = $0.status { return true }
            return false
        }.count
    }

    var failedCount: Int {
        jobs.filter {
            if case .failed = $0.status { return true }
            return false
        }.count
    }

    var cancelledCount: Int { jobs.filter { $0.status == .cancelled }.count }

    func result(forHistoryEntryID historyEntryID: UUID) -> TranscriptionResult? {
        guard let job = jobs.first(where: {
            if case let .completed(historyEntryID: id) = $0.status { return id == historyEntryID }
            return false
        }) else { return nil }
        return completedResults[job.id]
    }

    var hasJobs: Bool { !jobs.isEmpty }

    var isFinished: Bool {
        hasJobs && !isRunning && jobs.allSatisfy { $0.status.isTerminal }
    }

    func enqueue(
        _ urls: [URL],
        languageCode: String,
        languageName: String
    ) {
        let existingURLs = Set(
            jobs
                .filter { !$0.status.isTerminal }
                .map { $0.sourceURL.standardizedFileURL }
        )
        var seenURLs = existingURLs
        let newJobs = urls
            .filter { seenURLs.insert($0.standardizedFileURL).inserted }
            .map {
                BatchTranscriptionJob(
                    sourceURL: $0,
                    languageCode: languageCode,
                    languageName: languageName
                )
            }
        jobs.append(contentsOf: newJobs)
        persist()
    }

    func start(
        transcriber: Transcriber,
        onComplete: @escaping @MainActor (BatchTranscriptionJob, TranscriptionResult) -> UUID
    ) {
        guard !isRunning, jobs.contains(where: { $0.status == .waiting }) else { return }
        guard jobs.allSatisfy({ $0.status != .waiting || $0.isCompatible(with: transcriber.engine.languages) }) else { return }
        transcriber.batchActive = true
        onStop = { transcriber.batchActive = false }
        start(
            transcribe: { url, language in
                try await transcriber.transcribe(fileURL: url, language: language)
            },
            onComplete: onComplete
        )
    }

    func start(
        transcribe: @escaping @MainActor (URL, String) async throws -> TranscriptionResult,
        onComplete: @escaping @MainActor (BatchTranscriptionJob, TranscriptionResult) -> UUID
    ) {
        guard runnerTask == nil, jobs.contains(where: { $0.status == .waiting }) else { return }
        isPaused = false
        isRunning = true
        runnerTask = Task { [weak self] in
            await self?.run(transcribe: transcribe, onComplete: onComplete)
        }
    }

    func updateDuration(_ duration: TimeInterval?, for jobID: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        jobs[index].audioDuration = duration
        persist()
    }

    func updateLanguage(code: String, name: String, for jobID: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }),
              jobs[index].status == .waiting else { return }
        jobs[index].languageCode = code
        jobs[index].languageName = name
        persist()
    }

    func useAutoDetectForUnsupportedLanguages(in engine: TranscriptionEngine) {
        let supported = Set(engine.languages.map(\.code))
        for index in jobs.indices where jobs[index].status == .waiting && !supported.contains(jobs[index].languageCode) {
            jobs[index].languageCode = TranscriptionLanguage.auto.code
            jobs[index].languageName = TranscriptionLanguage.auto.name
        }
        persist()
    }

    func cancel(_ jobID: UUID, transcriber: Transcriber) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        if activeJobID == jobID {
            jobs[index].status = .cancelled
            transcriber.cancel()
        } else if jobs[index].status == .waiting {
            jobs[index].status = .cancelled
        }
        persist()
    }

    func retry(_ jobID: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }),
              jobs[index].status.isTerminal else { return }
        jobs[index].status = .waiting
        persist()
    }

    func remove(_ jobID: UUID) {
        guard activeJobID != jobID else { return }
        jobs.removeAll { $0.id == jobID }
        completedResults.removeValue(forKey: jobID)
        persist()
    }

    func clearFinished() {
        let removedIDs = jobs.filter { $0.status.isTerminal }.map(\.id)
        jobs.removeAll { $0.status.isTerminal }
        for id in removedIDs { completedResults.removeValue(forKey: id) }
        persist()
    }

    func cancelRemaining(transcriber: Transcriber) {
        for index in jobs.indices where jobs[index].status == .waiting {
            jobs[index].status = .cancelled
        }
        if let activeJobID {
            cancel(activeJobID, transcriber: transcriber)
        }
        persist()
    }

    func pauseAfterCurrent() {
        guard isRunning else { return }
        isPaused = true
        persist()
    }

    func moveWaitingJob(_ jobID: UUID, earlier: Bool) {
        guard let currentIndex = jobs.firstIndex(where: { $0.id == jobID && $0.status == .waiting }) else { return }
        let candidateIndices = jobs.indices.filter {
            jobs[$0].status == .waiting && (earlier ? $0 < currentIndex : $0 > currentIndex)
        }
        guard let destinationIndex = earlier ? candidateIndices.last : candidateIndices.first else { return }
        jobs.swapAt(currentIndex, destinationIndex)
        persist()
    }

    private func run(
        transcribe: @escaping @MainActor (URL, String) async throws -> TranscriptionResult,
        onComplete: @escaping @MainActor (BatchTranscriptionJob, TranscriptionResult) -> UUID
    ) async {
        defer {
            activeJobID = nil
            isRunning = false
            runnerTask = nil
            onStop?()
            onStop = nil
            persist()
        }

        while let index = jobs.firstIndex(where: { $0.status == .waiting }) {
            if isPaused { break }
            let job = jobs[index]
            activeJobID = job.id
            jobs[index].status = .transcribing
            persist()

            do {
                let result = try await transcribe(job.sourceURL, job.languageCode)
                guard let currentIndex = jobs.firstIndex(where: { $0.id == job.id }) else { continue }
                if jobs[currentIndex].status == .cancelled { continue }
                completedResults[job.id] = result
                let entryID = onComplete(jobs[currentIndex], result)
                jobs[currentIndex].status = .completed(historyEntryID: entryID)
                persist()
            } catch {
                guard let currentIndex = jobs.firstIndex(where: { $0.id == job.id }) else { continue }
                if case .some(.cancelled) = error as? TranscriberError {
                    jobs[currentIndex].status = .cancelled
                } else {
                    jobs[currentIndex].status = .failed(
                        message: error.localizedDescription.isEmpty
                            ? "Transcription failed."
                            : error.localizedDescription
                    )
                }
                persist()
            }
        }
    }

    private func persist() {
        let persistedJobs = jobs.compactMap { PersistedJob($0, bookmark: bookmarks[$0.id]) }
        bookmarks = Dictionary(uniqueKeysWithValues: persistedJobs.compactMap { job in
            job.bookmarkData.map { (job.id, $0) }
        })
        let data = try? JSONEncoder().encode(persistedJobs)
        defaults.set(data, forKey: persistenceKey)
    }

    private static func restoreJobs(from data: Data?) -> [BatchTranscriptionJob] {
        guard let data,
              let persisted = try? JSONDecoder().decode([PersistedJob].self, from: data) else { return [] }
        return persisted.compactMap(\.job)
    }
}

private struct PersistedJob: Codable {
    enum SavedStatus: String, Codable {
        case waiting
        case failed
        case cancelled
    }

    let id: UUID
    let bookmarkData: Data?
    let fallbackPath: String
    let displayName: String
    let languageCode: String
    let languageName: String
    let audioDuration: TimeInterval?
    let status: SavedStatus
    let errorMessage: String?

    init?(_ job: BatchTranscriptionJob, bookmark: Data?) {
        if case .completed = job.status { return nil }
        id = job.id
        bookmarkData = bookmark ?? (try? job.sourceURL.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ))
        fallbackPath = job.sourceURL.path
        displayName = job.displayName
        languageCode = job.languageCode
        languageName = job.languageName
        audioDuration = job.audioDuration
        switch job.status {
        case .waiting, .transcribing:
            status = .waiting
            errorMessage = nil
        case let .failed(message):
            status = .failed
            errorMessage = message
        case .cancelled:
            status = .cancelled
            errorMessage = nil
        case .completed:
            return nil
        }
    }

    var job: BatchTranscriptionJob? {
        let url: URL
        if let bookmarkData {
            var isStale = false
            url = (try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )) ?? URL(fileURLWithPath: fallbackPath)
        } else {
            url = URL(fileURLWithPath: fallbackPath)
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        let restoredStatus: BatchTranscriptionJob.Status = switch status {
        case .waiting: .waiting
        case .failed: .failed(message: errorMessage ?? "Transcription failed.")
        case .cancelled: .cancelled
        }
        return BatchTranscriptionJob(
            id: id,
            sourceURL: url,
            displayName: displayName,
            languageCode: languageCode,
            languageName: languageName,
            audioDuration: audioDuration,
            status: restoredStatus
        )
    }
}
