#if DEBUG
import SwiftUI
import XCTest
@testable import Parrocchettami

final class DesignGraphTests: XCTestCase {
    func testEverySurfaceHasStableUniqueNodes() {
        let nodeIDs = DesignGraphSurface.allCases.flatMap {
            DesignGraphCatalog.nodeIDs[$0] ?? []
        }

        XCTAssertEqual(nodeIDs.count, Set(nodeIDs).count)
        XCTAssertEqual(nodeIDs.count, DesignGraphCatalog.totalNodeCount)
        XCTAssertTrue(
            DesignGraphSurface.allCases.allSatisfy {
                DesignGraphCatalog.count(for: $0) > 0
            }
        )
    }

    func testRegressionProneStatesStayRepresented() {
        let nodeIDs = Set(DesignGraphCatalog.nodeIDs.values.flatMap { $0 })

        XCTAssertTrue(nodeIDs.contains("recording-paused"))
        XCTAssertTrue(nodeIDs.contains("input-no-microphone"))
        XCTAssertTrue(nodeIDs.contains("microphone-permission-denied"))
        XCTAssertTrue(nodeIDs.contains("diarizing"))
        XCTAssertTrue(nodeIDs.contains("diarization-failed"))
        XCTAssertTrue(nodeIDs.contains("model-download-failed"))
        XCTAssertTrue(nodeIDs.contains("markdown-rendered"))
        XCTAssertTrue(nodeIDs.contains("markdown-malformed"))
        XCTAssertTrue(nodeIDs.contains("markdown-repairable"))
        XCTAssertTrue(nodeIDs.contains("speaker-contextual"))
        XCTAssertTrue(nodeIDs.contains("editor-scrolled"))
        XCTAssertTrue(nodeIDs.contains("confidence-review"))
        XCTAssertTrue(nodeIDs.contains("history-empty"))
        XCTAssertTrue(nodeIDs.contains("history-archived"))
        XCTAssertTrue(nodeIDs.contains("screen-input-compact"))
        XCTAssertTrue(nodeIDs.contains("screen-result"))
        XCTAssertTrue(nodeIDs.contains("icon-scale"))
        XCTAssertTrue(nodeIDs.contains("window-widths"))
    }

    @MainActor
    func testOverviewRendersOutsideTheApp() {
        let renderer = ImageRenderer(
            content: DesignGraphView()
                .frame(width: 1_220, height: 820)
        )
        renderer.scale = 1

        let image = renderer.nsImage
        XCTAssertNotNil(image)
        XCTAssertEqual(image?.size.width, 1_220)
        XCTAssertEqual(image?.size.height, 820)
    }

    @MainActor
    func testEveryGraphSurfaceRendersDeterministically() {
        let surfaces: [(String, AnyView)] = [
            ("overview", AnyView(DesignGraphOverview())),
            ("screens", AnyView(DesignGraphScreenStates())),
            ("input", AnyView(DesignGraphInputStates())),
            ("progress", AnyView(DesignGraphProgressStates())),
            ("editor", AnyView(DesignGraphEditorStates())),
            ("history", AnyView(DesignGraphHistoryStates())),
            ("components", AnyView(DesignGraphComponentStates()))
        ]

        for (name, surface) in surfaces {
            let renderer = ImageRenderer(
                content: ScrollView {
                    surface
                        .frame(width: 920, alignment: .topLeading)
                        .padding(20)
                }
                .frame(width: 980, height: 760)
            )
            renderer.scale = 1
            XCTAssertNotNil(renderer.nsImage, "Failed to render \(name) surface")
        }
    }

    @MainActor
    func testRecordingFixturesAreDeterministic() {
        let paused = AudioRecorder.designGraphFixture(.paused)
        let finishing = AudioRecorder.designGraphFixture(.finishing)

        XCTAssertTrue(paused.isRecording)
        XCTAssertTrue(paused.isPaused)
        XCTAssertFalse(paused.isFinishingRecording)
        XCTAssertEqual(paused.selectedMic?.name, "Studio Microphone")
        XCTAssertEqual(paused.levelMeter.levels.count, 30)

        XCTAssertFalse(finishing.isRecording)
        XCTAssertFalse(finishing.isPaused)
        XCTAssertTrue(finishing.isFinishingRecording)

        let noMicrophone = AudioRecorder.designGraphFixture(.idle, hasMicrophones: false)
        XCTAssertTrue(noMicrophone.availableMics.isEmpty)
        XCTAssertNil(noMicrophone.selectedMic)
    }
}
#endif
