import XCTest
@testable import Parrocchettami

final class HistoryEntryTests: XCTestCase {
    func testSelectionRouterChoosesNextPeerAfterRemovingSelectedEntry() {
        let first = makeHistoryEntry(id: "11111111-1111-1111-1111-111111111111")
        let selected = makeHistoryEntry(id: "22222222-2222-2222-2222-222222222222")
        let next = makeHistoryEntry(id: "33333333-3333-3333-3333-333333333333")

        XCTAssertEqual(
            HistorySelectionRouter.destination(afterRemoving: selected, from: [first, selected, next]),
            .entry(next.id)
        )
    }

    func testSelectionRouterFallsBackAcrossSectionsThenToNewTranscription() {
        let selected = makeHistoryEntry(
            id: "11111111-1111-1111-1111-111111111111",
            isArchived: true
        )
        let active = makeHistoryEntry(id: "22222222-2222-2222-2222-222222222222")

        XCTAssertEqual(
            HistorySelectionRouter.destination(afterRemoving: selected, from: [selected, active]),
            .entry(active.id)
        )
        XCTAssertEqual(
            HistorySelectionRouter.destination(afterRemoving: selected, from: [selected]),
            .newTranscription
        )
    }

    func testHistoryEntryCodableRoundTrip() throws {
        let entry = HistoryEntry(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            fileName: "sample.wav",
            text: "Hello",
            words: [TimedWord(w: "Hello", start: 0, end: 0.4, conf: 0.98)],
            frameSec: 0.08,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            audioDuration: 12.5
        )

        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(HistoryEntry.self, from: data)

        XCTAssertEqual(decoded.id, entry.id)
        XCTAssertEqual(decoded.fileName, "sample.wav")
        XCTAssertEqual(decoded.text, "Hello")
        XCTAssertEqual(decoded.words.first?.w, "Hello")
        XCTAssertEqual(decoded.originalWords.first?.w, "Hello")
        XCTAssertEqual(decoded.frameSec, 0.08)
        XCTAssertEqual(decoded.date, entry.date)
        XCTAssertEqual(decoded.audioDuration, 12.5)
        XCTAssertFalse(decoded.isArchived)
        XCTAssertEqual(decoded.originalText, "Hello")
        XCTAssertEqual(decoded.languageName, "Auto-detect")
        XCTAssertEqual(decoded.outputFormat, .markdown)
        XCTAssertEqual(decoded.grouping, 0.5)
    }

    private func makeHistoryEntry(id: String, isArchived: Bool = false) -> HistoryEntry {
        HistoryEntry(
            id: UUID(uuidString: id)!,
            fileName: "Example",
            text: "Example",
            words: [],
            frameSec: 0.08,
            date: Date(timeIntervalSince1970: 0),
            audioDuration: nil,
            isArchived: isArchived
        )
    }

    func testHistoryEntryDecodesMissingArchiveFlagAsActive() throws {
        let json = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "fileName": "legacy.wav",
          "text": "Legacy transcript",
          "words": [
            { "w": "Legacy", "start": 0.0, "end": 0.4, "conf": 0.9 }
          ],
          "frameSec": 0.08,
          "date": 1700000000,
          "audioDuration": 8.5
        }
        """

        let decoded = try JSONDecoder().decode(HistoryEntry.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.fileName, "legacy.wav")
        XCTAssertFalse(decoded.isArchived)
        XCTAssertEqual(decoded.originalText, "Legacy transcript")
        XCTAssertEqual(decoded.outputFormat, .markdown)
        XCTAssertNil(decoded.words.first?.speaker)
        XCTAssertEqual(decoded.originalWords, decoded.words)
    }

    func testHistoryEntryRepairsEmptyOriginalWordsFromEarlySpeakerEditorBuilds() throws {
        let json = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "fileName": "legacy.wav",
          "text": "Legacy transcript",
          "words": [
            { "w": "Legacy", "start": 0.0, "end": 0.4, "conf": 0.9 }
          ],
          "originalWords": [],
          "frameSec": 0.08,
          "date": 1700000000
        }
        """

        let decoded = try JSONDecoder().decode(HistoryEntry.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.originalWords, decoded.words)
    }

    func testRenameOnlyChangesTheTargetEntry() throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("history.json")
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        let manager = HistoryManager(storageURL: storageURL)
        let result = TranscriptionResult(text: "Example", words: [], frameSec: 0.08)
        let first = try XCTUnwrap(manager.add(from: result, fileName: "First"))
        let second = try XCTUnwrap(manager.add(from: result, fileName: "Second"))

        manager.rename(first, to: "Renamed First")

        XCTAssertEqual(manager.entries.first(where: { $0.id == first.id })?.fileName, "Renamed First")
        XCTAssertEqual(manager.entries.first(where: { $0.id == second.id })?.fileName, "Second")
    }

    func testTranscriptEditsAndPresentationPersist() throws {
        let storageURL = temporaryHistoryURL()
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        let manager = HistoryManager(storageURL: storageURL)
        let result = TranscriptionResult(text: "Original", words: [], frameSec: 0.08)
        let entry = try XCTUnwrap(manager.add(
            from: result,
            fileName: "Example",
            languageCode: "it",
            languageName: "Italian",
            sourceFileName: "meeting.wav"
        ))

        manager.updateTranscript(entry, text: "Corrected", richTextData: Data([1, 2, 3]))
        manager.updatePresentation(entry, format: .srt, grouping: 0.8)

        let reloaded = HistoryManager(storageURL: storageURL).entries.first
        XCTAssertEqual(reloaded?.text, "Corrected")
        XCTAssertEqual(reloaded?.originalText, "Original")
        XCTAssertEqual(reloaded?.languageCode, "it")
        XCTAssertEqual(reloaded?.languageName, "Italian")
        XCTAssertEqual(reloaded?.outputFormat, .srt)
        XCTAssertEqual(reloaded?.grouping, 0.8)
        XCTAssertEqual(reloaded?.richTextData, Data([1, 2, 3]))
        XCTAssertEqual(reloaded?.sourceFileName, "meeting.wav")
    }

    func testRichTextSaveDoesNotOverwriteCanonicalMarkdown() throws {
        let storageURL = temporaryHistoryURL()
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        let manager = HistoryManager(storageURL: storageURL)
        let entry = try XCTUnwrap(manager.add(
            from: TranscriptionResult(text: "Markdown correction", words: [], frameSec: 0.08),
            fileName: "Example"
        ))

        XCTAssertTrue(manager.updateTranscript(
            entry,
            text: "Older rich text draft",
            richTextData: Data([7, 8, 9]),
            format: .rtf
        ))

        let reloaded = try XCTUnwrap(HistoryManager(storageURL: storageURL).entries.first)
        XCTAssertEqual(reloaded.text, "Markdown correction")
        XCTAssertEqual(reloaded.richTextData, Data([7, 8, 9]))
    }

    func testTranscriptEditDoesNotRewriteHistoryIndex() throws {
        let storageURL = temporaryHistoryURL()
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        let manager = HistoryManager(storageURL: storageURL)
        let entry = try XCTUnwrap(manager.add(
            from: TranscriptionResult(text: "Before", words: [], frameSec: 0.08),
            fileName: "Example"
        ))
        let indexBefore = try Data(contentsOf: storageURL)

        XCTAssertTrue(manager.updateTranscript(
            entry,
            text: "After",
            richTextData: nil,
            format: .markdown
        ))

        XCTAssertEqual(try Data(contentsOf: storageURL), indexBefore)
        XCTAssertEqual(HistoryManager(storageURL: storageURL).entries.first?.text, "After")
    }

    func testFailedTranscriptWriteDoesNotPublishUnsavedState() throws {
        let storageURL = temporaryHistoryURL()
        let directory = storageURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = HistoryManager(storageURL: storageURL)
        let entry = try XCTUnwrap(manager.add(
            from: TranscriptionResult(text: "Persisted", words: [], frameSec: 0.08),
            fileName: "Example"
        ))
        try FileManager.default.removeItem(at: directory)
        try Data("blocks-directory-creation".utf8).write(to: directory)

        let saved = manager.updateTranscript(
            entry,
            text: "Not persisted",
            richTextData: nil,
            format: .markdown
        )

        XCTAssertFalse(saved)
        XCTAssertEqual(manager.entries.first?.text, "Persisted")
        XCTAssertNotNil(manager.lastError)
    }

    func testMalformedEntryDoesNotInvalidateGoodHistory() throws {
        let storageURL = temporaryHistoryURL()
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(
            at: storageURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let json = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "fileName": "valid.wav",
            "text": "Valid transcript",
            "words": [],
            "frameSec": 0.08,
            "date": 0
          },
          { "id": "broken", "text": 42 }
        ]
        """
        try Data(json.utf8).write(to: storageURL)

        let manager = HistoryManager(storageURL: storageURL)

        XCTAssertEqual(manager.entries.map(\.fileName), ["valid.wav"])
        XCTAssertNotNil(manager.lastError)
        let preserved = try FileManager.default.contentsOfDirectory(
            at: storageURL.deletingLastPathComponent(),
            includingPropertiesForKeys: nil
        )
        XCTAssertTrue(preserved.contains { $0.lastPathComponent.hasPrefix("history-quarantine-") })
    }

    func testUnreadableArchiveIsNeverOverwrittenByNewEntry() throws {
        let storageURL = temporaryHistoryURL()
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(
            at: storageURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let damaged = Data("not-json-history".utf8)
        try damaged.write(to: storageURL)
        let manager = HistoryManager(storageURL: storageURL)

        let added = manager.add(
            from: TranscriptionResult(text: "New", words: [], frameSec: 0.08),
            fileName: "New"
        )

        XCTAssertNil(added)
        XCTAssertTrue(manager.unreadableArchiveIsProtected)
        XCTAssertEqual(try Data(contentsOf: storageURL), damaged)
    }

    func testBackupCanRecoverAfterPrimaryArchiveIsDamaged() throws {
        let storageURL = temporaryHistoryURL()
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        let manager = HistoryManager(storageURL: storageURL)
        _ = try XCTUnwrap(manager.add(
            from: TranscriptionResult(text: "First", words: [], frameSec: 0.08),
            fileName: "First"
        ))
        _ = try XCTUnwrap(manager.add(
            from: TranscriptionResult(text: "Second", words: [], frameSec: 0.08),
            fileName: "Second"
        ))
        try Data("damaged".utf8).write(to: storageURL, options: .atomic)

        let recovering = HistoryManager(storageURL: storageURL)
        XCTAssertTrue(recovering.recoveryAvailable)
        XCTAssertTrue(recovering.recoverFromBackup())
        XCTAssertEqual(recovering.entries.map(\.fileName), ["First"])
    }

    func testStartingFreshPreservesDamagedIndexAndEntryFiles() throws {
        let storageURL = temporaryHistoryURL()
        let directory = storageURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = HistoryManager(storageURL: storageURL)
        _ = try XCTUnwrap(manager.add(
            from: TranscriptionResult(text: "Recoverable", words: [], frameSec: 0.08),
            fileName: "Recoverable"
        ))
        try Data("damaged-index".utf8).write(to: storageURL, options: .atomic)

        let damagedManager = HistoryManager(storageURL: storageURL)
        XCTAssertTrue(damagedManager.unreadableArchiveIsProtected)
        XCTAssertTrue(damagedManager.startFreshHistoryPreservingUnreadableArchive())
        XCTAssertTrue(damagedManager.entries.isEmpty)

        let preserved = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )
        XCTAssertTrue(preserved.contains {
            $0.lastPathComponent.hasPrefix("history-unreadable-")
                && $0.pathExtension == "json"
        })
        XCTAssertTrue(preserved.contains {
            $0.lastPathComponent.hasPrefix("history-unreadable-")
                && $0.pathExtension == "entries"
        })
        XCTAssertTrue(HistoryManager(storageURL: storageURL).entries.isEmpty)
    }

    func testAudioDurationCanBeFilledAfterEntryCreation() throws {
        let storageURL = temporaryHistoryURL()
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        let manager = HistoryManager(storageURL: storageURL)
        let entry = try XCTUnwrap(manager.add(
            from: TranscriptionResult(text: "Example", words: [], frameSec: 0.08),
            fileName: "Example"
        ))

        XCTAssertTrue(manager.updateAudioDuration(entry, duration: 42.5))

        XCTAssertEqual(
            HistoryManager(storageURL: storageURL).entries.first?.audioDuration,
            42.5
        )
    }

    func testSpeakerAssignmentsPersistWithoutChangingOriginalWords() throws {
        let storageURL = temporaryHistoryURL()
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        let manager = HistoryManager(storageURL: storageURL)
        let originalWords = [
            TimedWord(w: "Hello", start: 0, end: 0.3, conf: 0.9, speaker: 1),
            TimedWord(w: "there", start: 0.3, end: 0.6, conf: 0.9, speaker: 1),
        ]
        let entry = try XCTUnwrap(manager.add(
            from: TranscriptionResult(
                text: "**Speaker 1:** Hello there",
                words: originalWords,
                frameSec: 0.08
            ),
            fileName: "Interview"
        ))
        let reassignedWords = [originalWords[0], TimedWord(
            w: "there",
            start: 0.3,
            end: 0.6,
            conf: 0.9,
            speaker: 2
        )]

        manager.updateSpeakerAssignments(
            entry,
            text: "**Speaker 1:** Hello\n\n**Speaker 2:** there",
            words: reassignedWords
        )

        let reloaded = HistoryManager(storageURL: storageURL).entries.first
        XCTAssertEqual(reloaded?.words.map(\.speaker), [1, 2])
        XCTAssertEqual(reloaded?.originalWords.map(\.speaker), [1, 1])
        XCTAssertEqual(reloaded?.text, "**Speaker 1:** Hello\n\n**Speaker 2:** there")
    }

    func testArchiveCanBeRestored() throws {
        let storageURL = temporaryHistoryURL()
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        let manager = HistoryManager(storageURL: storageURL)
        let entry = try XCTUnwrap(manager.add(
            from: TranscriptionResult(text: "Example", words: [], frameSec: 0.08),
            fileName: "Example"
        ))

        manager.archive(entry)
        XCTAssertTrue(manager.entries.first?.isArchived == true)

        manager.restore(manager.entries[0])
        XCTAssertFalse(manager.entries.first?.isArchived == true)
    }

    func testRetentionTrimsOnlyActiveEntries() throws {
        let storageURL = temporaryHistoryURL()
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        let manager = HistoryManager(storageURL: storageURL, retentionLimit: 2)
        let result = TranscriptionResult(text: "Example", words: [], frameSec: 0.08)
        let archived = try XCTUnwrap(manager.add(from: result, fileName: "Archived"))
        manager.archive(archived)
        _ = manager.add(from: result, fileName: "First")
        _ = manager.add(from: result, fileName: "Second")
        _ = manager.add(from: result, fileName: "Third")

        XCTAssertEqual(manager.entries.filter { !$0.isArchived }.count, 2)
        XCTAssertEqual(manager.entries.filter(\.isArchived).count, 1)
        XCTAssertFalse(manager.entries.contains { $0.fileName == "First" })
    }

    func testSuggestedTitleUsesFirstEightWords() {
        let title = HistoryEntry.suggestedTitle(
            from: "one two three four five six seven eight nine ten",
            fallback: "Recording"
        )

        XCTAssertEqual(title, "one two three four five six seven eight…")
    }

    private func temporaryHistoryURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("history.json")
    }
}
