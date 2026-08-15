import AVFoundation
import XCTest
@testable import Parrocchettami

final class AudioChunkerTests: XCTestCase {
    func testShortAudioKeepsSingleOriginalFile() throws {
        let fixture = try makeSilentWAV(duration: 2)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let chunks = try splitAudioForTranscription(
            sourceURL: fixture.audioURL,
            outputDirectory: fixture.directory,
            configuration: AudioChunkingConfiguration(
                targetDuration: 3,
                maximumDuration: 4,
                minimumFinalDuration: 1,
                analysisWindowDuration: 0.1
            )
        )

        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].url, fixture.audioURL)
        XCTAssertEqual(chunks[0].startTime, 0, accuracy: 0.001)
        XCTAssertEqual(chunks[0].duration, 2, accuracy: 0.01)
    }

    func testLongAudioSplitsAtQuietWindowsWithContinuousOffsets() throws {
        let fixture = try makeSilentWAV(duration: 3.2)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let chunks = try splitAudioForTranscription(
            sourceURL: fixture.audioURL,
            outputDirectory: fixture.directory,
            configuration: AudioChunkingConfiguration(
                targetDuration: 1,
                maximumDuration: 1.5,
                minimumFinalDuration: 0.2,
                analysisWindowDuration: 0.1
            )
        )

        guard chunks.count == 4 else {
            return XCTFail("Expected 4 chunks, got \(chunks.count)")
        }
        XCTAssertEqual(chunks[0].startTime, 0, accuracy: 0.01)
        XCTAssertEqual(chunks[1].startTime, 1, accuracy: 0.02)
        XCTAssertEqual(chunks[2].startTime, 2, accuracy: 0.02)
        XCTAssertEqual(chunks[3].startTime, 3, accuracy: 0.02)
        XCTAssertEqual(chunks.map(\.duration).reduce(0, +), 3.2, accuracy: 0.02)
        XCTAssertTrue(chunks.allSatisfy {
            $0.url != fixture.audioURL
                && FileManager.default.fileExists(atPath: $0.url.path)
        })
    }

    func testForcedBoundaryAbsorbsTinyFinalSection() throws {
        let fixture = try makeWAV(duration: 1.6, amplitude: 0.1)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let chunks = try splitAudioForTranscription(
            sourceURL: fixture.audioURL,
            outputDirectory: fixture.directory,
            configuration: AudioChunkingConfiguration(
                targetDuration: 1,
                maximumDuration: 1.5,
                minimumFinalDuration: 0.2,
                analysisWindowDuration: 0.1
            )
        )

        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].duration, 1.6, accuracy: 0.02)
    }

    func testForcedBoundariesOverlapForWordRecovery() throws {
        let fixture = try makeWAV(duration: 3.4, amplitude: 0.1)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let chunks = try splitAudioForTranscription(
            sourceURL: fixture.audioURL,
            outputDirectory: fixture.directory,
            configuration: AudioChunkingConfiguration(
                targetDuration: 1,
                maximumDuration: 1.5,
                minimumFinalDuration: 0.2,
                analysisWindowDuration: 0.1,
                forcedBoundaryOverlapDuration: 0.2
            )
        )

        XCTAssertEqual(chunks.count, 3)
        XCTAssertEqual(chunks[0].startTime, 0, accuracy: 0.02)
        XCTAssertEqual(chunks[1].startTime, 1.3, accuracy: 0.02)
        XCTAssertEqual(chunks[2].startTime, 2.8, accuracy: 0.02)
        XCTAssertGreaterThan(chunks.map(\.duration).reduce(0, +), 3.4)
    }

    func testDefaultConfigurationSplitsProductionSizedAudio() throws {
        let fixture = try makeSilentWAV(duration: 301)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let chunks = try splitAudioForTranscription(
            sourceURL: fixture.audioURL,
            outputDirectory: fixture.directory
        )

        XCTAssertEqual(chunks.count, 2)
        XCTAssertEqual(chunks[0].startTime, 0, accuracy: 0.01)
        XCTAssertEqual(chunks[0].duration, 240, accuracy: 0.01)
        XCTAssertEqual(chunks[1].startTime, 240, accuracy: 0.01)
        XCTAssertEqual(chunks[1].duration, 61, accuracy: 0.01)
    }

    func testInvalidConfigurationIsRejectedEvenForShortAudio() throws {
        let fixture = try makeSilentWAV(duration: 2)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        XCTAssertThrowsError(
            try splitAudioForTranscription(
                sourceURL: fixture.audioURL,
                outputDirectory: fixture.directory,
                configuration: AudioChunkingConfiguration(
                    targetDuration: 0,
                    maximumDuration: 4
                )
            )
        ) { error in
            guard case AudioChunkingError.invalidConfiguration = error else {
                return XCTFail("Expected invalidConfiguration, got \(error)")
            }
        }
    }

    private func makeSilentWAV(
        duration: TimeInterval
    ) throws -> (directory: URL, audioURL: URL) {
        try makeWAV(duration: duration, amplitude: 0)
    }

    private func makeWAV(
        duration: TimeInterval,
        amplitude: Float
    ) throws -> (directory: URL, audioURL: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "parrocchettami-audio-chunker-tests-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        let audioURL = directory.appendingPathComponent("fixture.wav")
        let sampleRate = 16_000.0
        let frameCount = AVAudioFrameCount(duration * sampleRate)
        let format = AVAudioFormat(
            standardFormatWithSampleRate: sampleRate,
            channels: 1
        )!
        let file = try AVAudioFile(
            forWriting: audioURL,
            settings: format.settings
        )
        let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: frameCount
        )!
        buffer.frameLength = frameCount
        if let samples = buffer.floatChannelData?[0] {
            samples.initialize(repeating: amplitude, count: Int(frameCount))
        }
        try file.write(from: buffer)
        return (directory, audioURL)
    }
}
