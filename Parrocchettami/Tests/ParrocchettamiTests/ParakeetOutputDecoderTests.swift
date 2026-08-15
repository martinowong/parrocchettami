import XCTest
@testable import Parrocchettami

final class ProcessVersionProbeTests: XCTestCase {
    func testReturnsFirstOutputLine() {
        XCTAssertEqual(
            ProcessVersionProbe.firstOutputLine(
                executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
                arguments: ["1.2.3\nextra"],
                timeout: 1
            ),
            "1.2.3"
        )
    }

    func testTerminatesAProbeThatDoesNotExit() {
        let startedAt = Date()
        let result = ProcessVersionProbe.firstOutputLine(
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["5"],
            timeout: 0.05
        )

        XCTAssertNil(result)
        XCTAssertLessThan(Date().timeIntervalSince(startedAt), 1.5)
    }
}

final class ParakeetOutputDecoderTests: XCTestCase {
    func testDecoderNeverTreatsStderrLogsAsTranscriptJSON() {
        let stderr = #"{"text":"diagnostic text","words":[]}"#
        let output = ProcessOutput(
            terminationStatus: 0,
            stdoutData: Data(),
            stderrData: Data(stderr.utf8)
        )

        XCTAssertThrowsError(try ParakeetOutputDecoder.decode(output))
    }
    func testRecognizesMetalOutOfMemoryFailure() {
        let raw = """
        ggml_metal_device_init: GPU name: MTL0 (Apple M1)
        error: Insufficient Memory
        (00000008:kIOGPUCommandBufferCallbackErrorOutOfMemory)
        """

        XCTAssertTrue(
            ParakeetOutputDecoder.isMetalOutOfMemory(
                ProcessOutput(terminationStatus: 11, data: Data(raw.utf8))
            )
        )
    }

    func testDoesNotTreatSuccessfulOutputAsMetalOutOfMemory() {
        let raw = """
        ggml_metal_device_init: GPU name: MTL0 (Apple M1)
        {"text":"Insufficient Memory","words":[]}
        """

        XCTAssertFalse(
            ParakeetOutputDecoder.isMetalOutOfMemory(
                ProcessOutput(terminationStatus: 0, data: Data(raw.utf8))
            )
        )
    }

    func testDoesNotTreatGenericMemoryFailureAsMetalOutOfMemory() {
        XCTAssertFalse(
            ParakeetOutputDecoder.isMetalOutOfMemory(
                ProcessOutput(
                    terminationStatus: 1,
                    data: Data("error: Insufficient Memory".utf8)
                )
            )
        )
    }

    func testDecodesPrettyPrintedJSONInsideNoisyOutput() throws {
        let raw = """
        ggml_backend_metal_log: noise
        {
          "text": "Hello world",
          "frame_sec": 0.08,
          "words": [
            { "w": "Hello", "start": 0.0, "end": 0.4, "conf": 0.9 },
            { "w": "world", "start": 0.5, "end": 1.0, "conf": 0.95 }
          ]
        }
        """

        let decoded = try ParakeetOutputDecoder.decode(
            ProcessOutput(terminationStatus: 0, data: Data(raw.utf8))
        )

        XCTAssertEqual(decoded.result.text, "Hello world")
        XCTAssertEqual(decoded.result.words.count, 2)
        XCTAssertEqual(decoded.result.frameSec, 0.08)
    }

    func testSkipsNonTranscriptJSONBeforeResult() throws {
        let raw = """
        log context {"event":"warmup"}
        {"text":"Final transcript","frame_sec":0.08,"words":[]}
        """

        let decoded = try ParakeetOutputDecoder.decode(
            ProcessOutput(terminationStatus: 0, data: Data(raw.utf8))
        )

        XCTAssertEqual(decoded.result.text, "Final transcript")
    }

    func testKeepsTranscriptWhenCLIUsesTokenObjectsForWords() throws {
        let raw = """
        {"text":"Hello world","frame_sec":0.08,"words":[{"id":101,"t":0.0,"conf":1.0}],"tokens":[]}
        """

        let decoded = try ParakeetOutputDecoder.decode(
            ProcessOutput(terminationStatus: 0, data: Data(raw.utf8))
        )

        XCTAssertEqual(decoded.result.text, "Hello world")
        XCTAssertTrue(decoded.result.words.isEmpty)
        XCTAssertEqual(decoded.result.frameSec, 0.08)
    }

    func testRecoversTextWhenTokenMetadataContainsNonStandardNumber() throws {
        let raw = """
        ggml_metal_library_init: using embedded metal library
        {"text":"Pagarne gli svantaggi sono le persone.","frame_sec":0.08,"words":[{"id":7883,"t":296.88,"conf":nan}]}
        """

        let decoded = try ParakeetOutputDecoder.decode(
            ProcessOutput(terminationStatus: 0, data: Data(raw.utf8))
        )

        XCTAssertEqual(decoded.result.text, "Pagarne gli svantaggi sono le persone.")
        XCTAssertTrue(decoded.result.words.isEmpty)
    }

    func testFallsBackToPlainOutputWhenJSONIsAbsent() throws {
        let decoded = try ParakeetOutputDecoder.decode(
            ProcessOutput(terminationStatus: 0, data: Data("plain transcript".utf8))
        )

        XCTAssertEqual(decoded.result.text, "plain transcript")
        XCTAssertTrue(decoded.result.words.isEmpty)
    }
}
