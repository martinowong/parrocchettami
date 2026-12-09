import XCTest
@testable import Parrocchettami

final class ProcessRunnerTests: XCTestCase {
    func testCancelBeforeLaunchCannotBeErasedByRunRegistration() async {
        let runner = ProcessRunner()
        runner.beginCancellationScope()
        runner.cancel()
        defer { runner.endCancellationScope() }

        do {
            _ = try await runner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/true"),
                arguments: []
            )
            XCTFail("Expected cancellation")
        } catch ProcessRunnerError.cancelled {
            // Expected.
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testCancelAfterRegistrationPreventsProcessLaunch() async {
        let markerURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: markerURL) }
        var runner: ProcessRunner!
        runner = ProcessRunner(beforeLaunch: {
            runner.cancel()
        })
        runner.beginCancellationScope()
        defer { runner.endCancellationScope() }

        do {
            _ = try await runner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/touch"),
                arguments: [markerURL.path]
            )
            XCTFail("Expected cancellation before launch")
        } catch ProcessRunnerError.cancelled {
            // Expected. The launch hook deterministically targets the registration window.
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: markerURL.path))
    }

    func testCancelDuringProcessTerminatesTheActiveRun() async {
        let runner = ProcessRunner()
        runner.beginCancellationScope()
        defer { runner.endCancellationScope() }

        let task = Task {
            try await runner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["5"]
            )
        }
        try? await Task.sleep(for: .milliseconds(100))
        runner.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch ProcessRunnerError.cancelled {
            // Expected.
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testCancellationRemainsStickyBetweenSequentialRuns() async throws {
        let runner = ProcessRunner()
        runner.beginCancellationScope()
        defer { runner.endCancellationScope() }

        let first = try await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/true"),
            arguments: []
        )
        XCTAssertEqual(first.terminationStatus, 0)
        runner.cancel()

        do {
            _ = try await runner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/true"),
                arguments: []
            )
            XCTFail("Expected cancellation")
        } catch ProcessRunnerError.cancelled {
            // Expected.
        }
    }

    func testStandardOutputAndErrorAreCapturedSeparately() async throws {
        let runner = ProcessRunner()
        runner.beginCancellationScope()
        defer { runner.endCancellationScope() }

        let output = try await runner.run(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf stdout-value; printf stderr-value >&2"]
        )

        XCTAssertEqual(output.stdoutText, "stdout-value")
        XCTAssertEqual(output.stderrText, "stderr-value")
    }
}
