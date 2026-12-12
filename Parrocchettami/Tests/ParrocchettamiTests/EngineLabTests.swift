import XCTest
import SwiftUI
@testable import Parrocchettami

final class EngineLabTests: XCTestCase {
    @MainActor func testSettingsLayoutPreview() throws {
        guard let destination = ProcessInfo.processInfo.environment["ENGINE_LAB_PREVIEW"] else { throw XCTSkip("Optional native layout preview") }
        let suite = "Layout-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = HistoryManager(storageURL: FileManager.default.temporaryDirectory.appendingPathComponent(suite).appendingPathComponent("history.json"))
        let transcriber = Transcriber(defaults: defaults)
        transcriber.cliReady = true
        let updater = AppUpdater()
        try preview(SettingsView().environmentObject(transcriber).environmentObject(history)
            .environmentObject(updater), width: 620, height: 560, path: destination)

        guard let prefix = ProcessInfo.processInfo.environment["WORKSPACE_PREVIEW"] else { return }
        let sample = "We walked down to the harbour before sunrise. The ferry was still there, but the fog had lifted."
        let entry = HistoryEntry(id: UUID(), fileName: "Interview with Marina.m4a",
            text: Array(repeating: sample, count: 6).joined(separator: "\n\n"),
            words: [TimedWord(w: "harbour", start: 2, end: 3, conf: 0.6)],
            frameSec: 0.08, date: Date(), audioDuration: 186, languageName: "English")
        history.entries = [entry]
        UserDefaults.standard.register(defaults: ["hasCompletedTutorialV1": true])
        let content = ContentView().environmentObject(transcriber).environmentObject(history)
            .environmentObject(updater).environmentObject(InterfaceZoomController())
        try preview(content, width: 950, height: 600, path: prefix + "home.png")
        let recorder = AudioRecorder()
        let mic = MicDevice(id: 1, name: "External USB Audio Interface with a very long name")
        recorder.availableMics = [mic]
        recorder.selectedMic = mic
        let input = InputWorkspace(recorder: recorder, isReady: true, isTranscribing: false,
            isBatchRunning: false, elapsedTime: 0, onChooseFile: {}, onToggleRecording: {},
            onStopRecording: {}, onDiscardRecording: {}, onDropFiles: { _ in }, onDropError: { _ in })
        try preview(input.padding(20), width: 544, height: 290, path: prefix + "small.png", dark: true)
        try preview(input.environment(\.interfaceZoom, 1.4).padding(.horizontal, 28),
                    width: 440, height: 340, path: prefix + "zoom.png")
        XCTAssertTrue(transcriber.cliReady)
        try preview(AnalyticsSettingsView().environmentObject(history), width: 530, height: 490, path: prefix + "activity.png")
        let doc = TranscriptDocument(entry: entry, history: history, onCopy: { _ in }, onSave: { _, _, _ in })
        try preview(doc, width: 560, height: 515, path: prefix + "doc.png")
        try preview(doc, width: 850, height: 540, path: prefix + "wide.png", dark: true)
        try preview(TutorialQueuePreview().padding(20), width: 520, height: 450, path: prefix + "queue.png")
    }

    @MainActor private func preview(_ view: some View, width: CGFloat, height: CGFloat, path: String, dark: Bool = false) throws {
        let host = NSHostingView(rootView: view.frame(width: width, height: height)
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        host.displayIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }

    func testUnavailableConfidenceSurvivesPersistenceWithoutFlaggingWords() throws {
        let word = TimedWord(w: "ciao", start: 0.1, end: 0.5, conf: nil)
        let restored = try JSONDecoder().decode(TimedWord.self, from: JSONEncoder().encode(word))
        XCTAssertNil(restored.conf)
        XCTAssertTrue(ConfidenceReview.lowConfidenceWords(in: [restored]).isEmpty)
    }

    @MainActor func testBetaIsOptInAndDisablingRestoresGGUF() async throws {
        let suite = "BetaTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("cohere", forKey: "speechEngine")
        let app = Transcriber(helperDirectory: nil, defaults: defaults)
        XCTAssertFalse(app.betaEnabled)
        XCTAssertEqual(app.engine, .gguf)
        await app.selectEngine(.fluid)
        XCTAssertEqual(app.engine, .gguf)
        await app.setBetaEnabled(true)
        await app.selectEngine(.fluid)
        XCTAssertEqual(Transcriber(defaults: defaults).engine, .fluid)
        app.recordingActive = true
        await app.selectEngine(.gguf)
        XCTAssertEqual(app.engine, .fluid)
        XCTAssertEqual(app.engine.language(for: "it"), .auto)
        app.recordingActive = false
        app.batchActive = true
        await app.setBetaEnabled(false)
        XCTAssertTrue(app.betaEnabled)
        app.batchActive = false
        await app.setBetaEnabled(false)
        XCTAssertFalse(app.betaEnabled)
        XCTAssertEqual(app.engine, .gguf)
        XCTAssertEqual(Transcriber(defaults: defaults).engine, .gguf)
    }

    @MainActor func testSwitchAndTranscribeWithBundledEngines() async throws {
        let env = ProcessInfo.processInfo.environment
        let bin = try XCTUnwrapOrSkip(env["ENGINE_LAB_TEST_BIN"])
        let audio = URL(fileURLWithPath: try XCTUnwrap(env["ENGINE_LAB_TEST_AUDIO"]))
        let suite = "EngineIntegration-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let transcriber = Transcriber(helperDirectory: URL(fileURLWithPath: bin), defaults: defaults)
        await transcriber.setBetaEnabled(true)
        for engine in [TranscriptionEngine.cohere, .fluid, .gguf] {
            await transcriber.selectEngine(engine)
            XCTAssertTrue(transcriber.cliReady, transcriber.cliError ?? "Not ready")
            let result = try await transcriber.transcribe(fileURL: audio)
            XCTAssertTrue(result.text.localizedCaseInsensitiveContains("contrario"))
            XCTAssertFalse(result.words.isEmpty)
            XCTAssertTrue(result.formatted(as: .srt).contains("-->"))
            XCTAssertEqual(result.words.allSatisfy { $0.conf == nil }, engine == .cohere)
            XCTAssertFalse(transcriber.isTranscribing)
        }
    }

    private func XCTUnwrapOrSkip(_ path: String?) throws -> String {
        guard let path else { throw XCTSkip("Set ENGINE_LAB_TEST_BIN and ENGINE_LAB_TEST_AUDIO to run local inference.") }
        return path
    }
}
