import Foundation

struct HistoryEntry: Identifiable, Codable {
    let id: UUID
    var fileName: String
    var text: String
    let originalText: String
    var words: [TimedWord]
    let originalWords: [TimedWord]
    let frameSec: Double
    let date: Date
    var audioDuration: TimeInterval?
    var isArchived: Bool
    var languageCode: String
    var languageName: String
    var outputFormat: OutputFormat
    var grouping: Double
    var richTextData: Data?
    let sourceFileName: String?

    init(
        id: UUID,
        fileName: String,
        text: String,
        originalText: String? = nil,
        words: [TimedWord],
        originalWords: [TimedWord]? = nil,
        frameSec: Double,
        date: Date,
        audioDuration: TimeInterval?,
        isArchived: Bool = false,
        languageCode: String = "",
        languageName: String = "Auto-detect",
        outputFormat: OutputFormat = .markdown,
        grouping: Double = 0.5,
        richTextData: Data? = nil,
        sourceFileName: String? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.text = text
        self.originalText = originalText ?? text
        self.words = words
        self.originalWords = originalWords ?? words
        self.frameSec = frameSec
        self.date = date
        self.audioDuration = audioDuration
        self.isArchived = isArchived
        self.languageCode = languageCode
        self.languageName = languageName
        self.outputFormat = outputFormat
        self.grouping = grouping
        self.richTextData = richTextData
        self.sourceFileName = sourceFileName
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case fileName
        case text
        case originalText
        case words
        case originalWords
        case frameSec
        case date
        case audioDuration
        case isArchived
        case languageCode
        case languageName
        case outputFormat
        case grouping
        case richTextData
        case sourceFileName
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        fileName = try container.decode(String.self, forKey: .fileName)
        text = try container.decode(String.self, forKey: .text)
        originalText = try container.decodeIfPresent(String.self, forKey: .originalText) ?? text
        words = try container.decode([TimedWord].self, forKey: .words)
        let decodedOriginalWords = try container.decodeIfPresent(
            [TimedWord].self,
            forKey: .originalWords
        )
        if let decodedOriginalWords, !decodedOriginalWords.isEmpty {
            originalWords = decodedOriginalWords
        } else {
            originalWords = words
        }
        frameSec = try container.decode(Double.self, forKey: .frameSec)
        date = try container.decode(Date.self, forKey: .date)
        audioDuration = try container.decodeIfPresent(TimeInterval.self, forKey: .audioDuration)
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        languageCode = try container.decodeIfPresent(String.self, forKey: .languageCode) ?? ""
        languageName = try container.decodeIfPresent(String.self, forKey: .languageName) ?? "Auto-detect"
        outputFormat = try container.decodeIfPresent(OutputFormat.self, forKey: .outputFormat) ?? .markdown
        grouping = try container.decodeIfPresent(Double.self, forKey: .grouping) ?? 0.5
        richTextData = try container.decodeIfPresent(Data.self, forKey: .richTextData)
        sourceFileName = try container.decodeIfPresent(String.self, forKey: .sourceFileName)
    }

    var result: TranscriptionResult {
        TranscriptionResult(text: text, words: words, frameSec: frameSec)
    }

    var formattedDate: String {
        Self.dateFormatter.string(from: date)
    }

    var preview: String {
        Self.preview(in: text)
    }

    func searchPreview(for query: String) -> String {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty,
              let range = text.range(of: trimmedQuery, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return preview
        }

        let prefixStart = text.index(range.lowerBound, offsetBy: -36, limitedBy: text.startIndex) ?? text.startIndex
        let suffixEnd = text.index(range.upperBound, offsetBy: 56, limitedBy: text.endIndex) ?? text.endIndex
        let excerpt = text[prefixStart..<suffixEnd]
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(prefixStart == text.startIndex ? "" : "…")\(excerpt)\(suffixEnd == text.endIndex ? "" : "…")"
    }

    static func suggestedTitle(from text: String, fallback: String) -> String {
        let words = text
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty else { return fallback }
        let title = words.prefix(8).joined(separator: " ")
        return words.count > 8 ? "\(title)…" : title
    }

    private static func preview(in text: String) -> String {
        let flattened = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard flattened.count > 72 else { return flattened }
        return "\(flattened.prefix(72))…"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
}

private struct HistoryArchive: Codable {
    let version: Int
    let entries: [HistoryEntry]
}

private struct HistoryIndex: Codable {
    static let currentVersion = 2

    let version: Int
    let entryIDs: [UUID]
}

class HistoryManager: ObservableObject {
    @Published var entries: [HistoryEntry] = []
    @Published private(set) var lastError: String?
    @Published private(set) var recoveryAvailable = false
    @Published private(set) var unreadableArchiveIsProtected = false

    private let storageURL: URL
    private var retentionLimit: Int

    private var backupURL: URL {
        storageURL.appendingPathExtension("bak")
    }

    private var entryDirectoryURL: URL {
        storageURL.deletingPathExtension().appendingPathExtension("entries")
    }

    private func entryURL(for id: UUID) -> URL {
        entryDirectoryURL.appendingPathComponent("\(id.uuidString).json")
    }

    init(storageURL: URL? = nil, retentionLimit: Int? = nil) {
        self.retentionLimit = retentionLimit
            ?? UserDefaults.standard.object(forKey: "historyRetentionLimit") as? Int
            ?? 0
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let dir = appSupport.appendingPathComponent("Parrocchettami")
            self.storageURL = dir.appendingPathComponent("history.json")

            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                setRestrictivePermissions(directory: dir)
            } catch {
                lastError = "Cannot create history folder: \(error.localizedDescription)"
            }
        }
        load()
    }

    @discardableResult
    func add(
        from result: TranscriptionResult,
        fileName: String,
        audioDuration: TimeInterval? = nil,
        languageCode: String = "",
        languageName: String = "Auto-detect",
        outputFormat: OutputFormat = .markdown,
        grouping: Double = 0.5,
        sourceFileName: String? = nil
    ) -> HistoryEntry? {
        let entry = HistoryEntry(
            id: UUID(),
            fileName: fileName,
            text: result.text,
            words: result.words,
            frameSec: result.frameSec,
            date: Date(),
            audioDuration: audioDuration,
            languageCode: languageCode,
            languageName: languageName,
            outputFormat: outputFormat,
            grouping: grouping,
            sourceFileName: sourceFileName
        )
        var updatedEntries = entries
        updatedEntries.insert(entry, at: 0)
        trimToRetentionLimit(&updatedEntries)
        return persist(updatedEntries, changedEntryIDs: [entry.id]) ? entry : nil
    }

    @discardableResult
    func delete(_ entry: HistoryEntry) -> Bool {
        var updatedEntries = entries
        updatedEntries.removeAll { $0.id == entry.id }
        return persist(updatedEntries, changedEntryIDs: [])
    }

    @discardableResult
    func archive(_ entry: HistoryEntry) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }
        var updatedEntries = entries
        updatedEntries[index].isArchived = true
        return persist(updatedEntries, changedEntryIDs: [entry.id])
    }

    @discardableResult
    func restore(_ entry: HistoryEntry) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }
        var updatedEntries = entries
        var restoredEntry = updatedEntries.remove(at: index)
        restoredEntry.isArchived = false
        updatedEntries.insert(restoredEntry, at: 0)
        trimToRetentionLimit(&updatedEntries)
        return persist(updatedEntries, changedEntryIDs: [entry.id])
    }

    @discardableResult
    func rename(_ entry: HistoryEntry, to newName: String) -> Bool {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty,
              let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }

        var updatedEntries = entries
        updatedEntries[index].fileName = trimmedName
        return persist(updatedEntries, changedEntryIDs: [entry.id])
    }

    @discardableResult
    func updateTranscript(
        _ entry: HistoryEntry,
        text: String,
        richTextData: Data?,
        format: OutputFormat = .markdown
    ) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }
        var updatedEntries = entries
        switch format {
        case .markdown:
            updatedEntries[index].text = text
            if let richTextData {
                updatedEntries[index].richTextData = richTextData
            }
        case .rtf:
            updatedEntries[index].richTextData = richTextData
        case .timestamped, .srt:
            return true
        }
        return persist(updatedEntries, changedEntryIDs: [entry.id])
    }

    @discardableResult
    func updateSpeakerAssignments(
        _ entry: HistoryEntry,
        text: String,
        words: [TimedWord]
    ) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }
        var updatedEntries = entries
        updatedEntries[index].text = text
        updatedEntries[index].words = words
        updatedEntries[index].richTextData = nil
        return persist(updatedEntries, changedEntryIDs: [entry.id])
    }

    @discardableResult
    func updatePresentation(_ entry: HistoryEntry, format: OutputFormat, grouping: Double) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }
        var updatedEntries = entries
        updatedEntries[index].outputFormat = format
        updatedEntries[index].grouping = grouping
        return persist(updatedEntries, changedEntryIDs: [entry.id])
    }

    @discardableResult
    func updateRetentionLimit(_ newLimit: Int) -> Bool {
        retentionLimit = max(0, newLimit)
        var updatedEntries = entries
        trimToRetentionLimit(&updatedEntries)
        return persist(updatedEntries, changedEntryIDs: [])
    }

    @discardableResult
    func updateAudioDuration(_ entry: HistoryEntry, duration: TimeInterval) -> Bool {
        guard duration.isFinite, duration > 0,
              let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }
        var updatedEntries = entries
        updatedEntries[index].audioDuration = duration
        return persist(updatedEntries, changedEntryIDs: [entry.id])
    }

    @discardableResult
    func clearAll() -> Bool {
        persist([])
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }

        do {
            let data = try Data(contentsOf: storageURL)
            let decoded = try decodeArchive(data)
            entries = decoded.entries
            trimToRetentionLimit(&entries)
            unreadableArchiveIsProtected = false
            recoveryAvailable = FileManager.default.fileExists(atPath: backupURL.path)
            if decoded.quarantinedEntries.isEmpty {
                lastError = nil
            } else {
                let quarantineURL = try writeQuarantine(decoded.quarantinedEntries)
                lastError = "Recovered \(decoded.entries.count) history entries and preserved \(decoded.quarantinedEntries.count) unreadable entry or entries at \(quarantineURL.lastPathComponent)."
            }
        } catch {
            unreadableArchiveIsProtected = true
            recoveryAvailable = FileManager.default.fileExists(atPath: backupURL.path)
            lastError = "History is unreadable and has been protected from overwrite: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func recoverFromBackup() -> Bool {
        guard recoveryAvailable else { return false }
        do {
            let backupData = try Data(contentsOf: backupURL)
            let decoded = try decodeArchive(backupData)
            _ = try preserveCurrentArchive(suffix: "unreadable")
            try backupData.write(to: storageURL, options: .atomic)
            entries = decoded.entries
            unreadableArchiveIsProtected = false
            recoveryAvailable = true
            setRestrictiveFilePermissions()
            lastError = nil
            return true
        } catch {
            lastError = "Cannot recover history backup: \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func startFreshHistoryPreservingUnreadableArchive() -> Bool {
        guard unreadableArchiveIsProtected else { return false }
        do {
            _ = try preserveCurrentArchive(suffix: "unreadable")
            _ = try preserveCurrentEntryDirectory(suffix: "unreadable")
            if FileManager.default.fileExists(atPath: storageURL.path) {
                try FileManager.default.removeItem(at: storageURL)
            }
            unreadableArchiveIsProtected = false
            return persist([])
        } catch {
            lastError = "Cannot preserve the unreadable history archive: \(error.localizedDescription)"
            return false
        }
    }

    private func persist(
        _ updatedEntries: [HistoryEntry],
        changedEntryIDs: Set<UUID>? = nil
    ) -> Bool {
        guard !unreadableArchiveIsProtected else {
            lastError = "History was not changed because the unreadable archive must be recovered or preserved first."
            return false
        }

        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: entryDirectoryURL, withIntermediateDirectories: true)
            setRestrictivePermissions(directory: directory)
            setRestrictivePermissions(directory: entryDirectoryURL)

            let encoder = JSONEncoder()
            for entry in updatedEntries {
                let url = entryURL(for: entry.id)
                guard changedEntryIDs == nil
                        || changedEntryIDs?.contains(entry.id) == true
                        || !FileManager.default.fileExists(atPath: url.path) else {
                    continue
                }
                let data = try encoder.encode(entry)
                if (try? Data(contentsOf: url)) == data { continue }
                let backup = url.appendingPathExtension("bak")
                if FileManager.default.fileExists(atPath: url.path) {
                    if FileManager.default.fileExists(atPath: backup.path) {
                        try FileManager.default.removeItem(at: backup)
                    }
                    try FileManager.default.copyItem(at: url, to: backup)
                }
                try data.write(to: url, options: .atomic)
                setRestrictiveFilePermissions(at: url)
            }

            let index = HistoryIndex(
                version: HistoryIndex.currentVersion,
                entryIDs: updatedEntries.map(\.id)
            )
            let entryOrderChanged = entries.map(\.id) != updatedEntries.map(\.id)
            if entryOrderChanged || !storageUsesCurrentIndex() {
                let data = try encoder.encode(index)

                if FileManager.default.fileExists(atPath: storageURL.path) {
                    if FileManager.default.fileExists(atPath: backupURL.path) {
                        try FileManager.default.removeItem(at: backupURL)
                    }
                    try FileManager.default.copyItem(at: storageURL, to: backupURL)
                }

                try data.write(to: storageURL, options: .atomic)
                setRestrictiveFilePermissions()
            }
            let retainedIDs = Set(updatedEntries.map(\.id))
            for removedEntry in entries where !retainedIDs.contains(removedEntry.id) {
                let url = entryURL(for: removedEntry.id)
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: url.appendingPathExtension("bak"))
            }
            entries = updatedEntries
            recoveryAvailable = FileManager.default.fileExists(atPath: backupURL.path)
            lastError = nil
            return true
        } catch {
            lastError = "Cannot save transcription history: \(error.localizedDescription)"
            return false
        }
    }

    private func decodeArchive(
        _ data: Data
    ) throws -> (entries: [HistoryEntry], quarantinedEntries: [Any]) {
        let root = try JSONSerialization.jsonObject(with: data)
        let rawEntries: [Any]

        if let index = root as? [String: Any],
           let version = index["version"] as? Int,
           version == HistoryIndex.currentVersion,
           let rawIDs = index["entryIDs"] as? [String] {
            var decodedEntries: [HistoryEntry] = []
            var quarantinedEntries: [Any] = []
            for rawID in rawIDs {
                guard let id = UUID(uuidString: rawID) else {
                    quarantinedEntries.append(["entryID": rawID, "reason": "Invalid identifier"])
                    continue
                }
                let url = entryURL(for: id)
                let backup = url.appendingPathExtension("bak")
                if let entry = decodeEntry(at: url) ?? decodeEntry(at: backup) {
                    decodedEntries.append(entry)
                } else {
                    quarantinedEntries.append(["entryID": rawID, "reason": "Unreadable entry file"])
                    if FileManager.default.fileExists(atPath: url.path) {
                        let quarantineURL = uniquePreservationURL(
                            suffix: "entry-\(id.uuidString)",
                            pathExtension: "json"
                        )
                        try? FileManager.default.copyItem(at: url, to: quarantineURL)
                    }
                }
            }
            return (decodedEntries, quarantinedEntries)
        } else if let legacyEntries = root as? [Any] {
            rawEntries = legacyEntries
        } else if let envelope = root as? [String: Any],
                  let version = envelope["version"] as? Int,
                  let envelopeEntries = envelope["entries"] as? [Any] {
            guard version == 1 else {
                throw CocoaError(.coderReadCorrupt)
            }
            rawEntries = envelopeEntries
        } else {
            throw CocoaError(.coderReadCorrupt)
        }

        var decodedEntries: [HistoryEntry] = []
        var quarantinedEntries: [Any] = []
        for rawEntry in rawEntries {
            guard JSONSerialization.isValidJSONObject(rawEntry),
                  let entryData = try? JSONSerialization.data(withJSONObject: rawEntry),
                  let entry = try? JSONDecoder().decode(HistoryEntry.self, from: entryData) else {
                quarantinedEntries.append(rawEntry)
                continue
            }
            decodedEntries.append(entry)
        }
        return (decodedEntries, quarantinedEntries)
    }

    private func decodeEntry(at url: URL) -> HistoryEntry? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(HistoryEntry.self, from: data)
    }

    private func storageUsesCurrentIndex() -> Bool {
        guard let data = try? Data(contentsOf: storageURL),
              let root = try? JSONSerialization.jsonObject(with: data),
              let index = root as? [String: Any],
              let version = index["version"] as? Int else {
            return false
        }
        return version == HistoryIndex.currentVersion && index["entryIDs"] is [String]
    }

    private func writeQuarantine(_ rawEntries: [Any]) throws -> URL {
        let directory = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = uniquePreservationURL(suffix: "quarantine", pathExtension: "json")
        let data = try JSONSerialization.data(
            withJSONObject: rawEntries,
            options: [.prettyPrinted, .sortedKeys]
        )
        try data.write(to: url, options: .atomic)
        return url
    }

    private func preserveCurrentArchive(suffix: String) throws -> URL? {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return nil }
        let url = uniquePreservationURL(suffix: suffix, pathExtension: "json")
        try FileManager.default.copyItem(at: storageURL, to: url)
        return url
    }

    private func preserveCurrentEntryDirectory(suffix: String) throws -> URL? {
        guard FileManager.default.fileExists(atPath: entryDirectoryURL.path) else { return nil }
        let url = uniquePreservationURL(suffix: suffix, pathExtension: "entries")
        try FileManager.default.moveItem(at: entryDirectoryURL, to: url)
        return url
    }

    private func uniquePreservationURL(suffix: String, pathExtension: String) -> URL {
        storageURL.deletingLastPathComponent().appendingPathComponent(
            "history-\(suffix)-\(UUID().uuidString).\(pathExtension)"
        )
    }

    private func trimToRetentionLimit(_ candidateEntries: inout [HistoryEntry]) {
        guard retentionLimit > 0 else { return }
        let activeEntries = candidateEntries.filter { !$0.isArchived }
        guard activeEntries.count > retentionLimit else { return }
        let retainedActiveIDs = Set(activeEntries.prefix(retentionLimit).map(\.id))
        candidateEntries.removeAll { !$0.isArchived && !retainedActiveIDs.contains($0.id) }
    }

    private func setRestrictivePermissions(directory: URL) {
        let attrs: [FileAttributeKey: Any] = [.posixPermissions: NSNumber(value: 0o700)]
        try? FileManager.default.setAttributes(attrs, ofItemAtPath: directory.path)
    }

    private func setRestrictiveFilePermissions() {
        setRestrictiveFilePermissions(at: storageURL)
    }

    private func setRestrictiveFilePermissions(at url: URL) {
        let attrs: [FileAttributeKey: Any] = [.posixPermissions: NSNumber(value: 0o600)]
        try? FileManager.default.setAttributes(attrs, ofItemAtPath: url.path)
    }
}
