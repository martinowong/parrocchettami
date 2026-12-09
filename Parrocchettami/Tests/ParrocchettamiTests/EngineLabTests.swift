import XCTest
import SwiftUI
@testable import Parrocchettami

final class EngineLabTests: XCTestCase {
    @MainActor func testSettingsLayoutPreview() throws {
        guard let destination = ProcessInfo.processInfo.environment["ENGINE_LAB_PREVIEW"] else { throw XCTSkip("Optional native layout preview") }
        let transcriber = Transcriber()
        transcriber.cliReady = true
        let host = NSHostingView(rootView: SettingsView().environmentObject(transcriber)
            .environmentObject(HistoryManager()).environmentObject(AppUpdater()).frame(width: 620, height: 560))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        host.displayIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: destination))
    }

    func testUnavailableConfidenceSurvivesPersistenceWithoutFlaggingWords() throws {
        let word = TimedWord(w: "ciao", start: 0.1, end: 0.5, conf: nil)
        let restored = try JSONDecoder().decode(TimedWord.self, from: JSONEncoder().encode(word))
        XCTAssertNil(restored.conf)
        XCTAssertTrue(ConfidenceReview.lowConfidenceWords(in: [restored]).isEmpty)
    }

    @MainActor func testSwitchAndTranscribeWithBundledEngines() async throws {
        let env = ProcessInfo.processInfo.environment
        let bin = try XCTUnwrapOrSkip(env["ENGINE_LAB_TEST_BIN"])
        let audio = URL(fileURLWithPath: try XCTUnwrap(env["ENGINE_LAB_TEST_AUDIO"]))
        let previous = UserDefaults.standard.object(forKey: "speechEngine")
        defer { UserDefaults.standard.set(previous, forKey: "speechEngine") }
        let transcriber = Transcriber(helperDirectory: URL(fileURLWithPath: bin))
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
