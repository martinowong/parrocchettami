import AVFoundation
import XCTest
@testable import Parrocchettami

final class AudioConverterTests: XCTestCase {
    func testOpusConversionUsesBundledOpusdecThenAfconvert() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("parrocchettami-audio-converter-tests-\(UUID().uuidString)", isDirectory: true)
        let binDir = tempDir.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let opusdecURL = binDir.appendingPathComponent("opusdec")
        FileManager.default.createFile(atPath: opusdecURL.path, contents: Data(), attributes: [
            .posixPermissions: 0o755
        ])

        let sourceURL = tempDir.appendingPathComponent("voice.opus")
        let destinationURL = tempDir.appendingPathComponent("transcribe_input.wav")
        // Create a minimal fake OGG Opus file header: "OggS" magic + padding
        var fakeData = Data()
        fakeData.append(contentsOf: [0x4f, 0x67, 0x67, 0x53]) // OggS
        fakeData.append(contentsOf: Array(repeating: 0, count: 60))
        FileManager.default.createFile(atPath: sourceURL.path, contents: fakeData)

        let runner = MockAudioProcessRunner()

        try await convertAudioTo16kHzMonoWAV(
            sourceURL: sourceURL,
            destinationURL: destinationURL,
            processRunner: runner,
            resourceBaseDir: tempDir.path
        )

        XCTAssertEqual(runner.calls.count, 2)
        XCTAssertEqual(runner.calls[0].executableURL.path, opusdecURL.path)
        XCTAssertEqual(runner.calls[0].arguments.prefix(2), ["--rate", "16000"])
        XCTAssertEqual(runner.calls[0].arguments[2], sourceURL.path)
        XCTAssertEqual(runner.calls[1].executableURL.path, "/usr/bin/afconvert")
        XCTAssertEqual(runner.calls[1].arguments.prefix(6), ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: destinationURL.path))
    }

    func testOpusConversionFailsWhenOpusdecIsUnavailable() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("parrocchettami-audio-converter-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("voice.opus")
        let destinationURL = tempDir.appendingPathComponent("transcribe_input.wav")
        var fakeData = Data()
        fakeData.append(contentsOf: [0x4f, 0x67, 0x67, 0x53])
        fakeData.append(contentsOf: Array(repeating: 0, count: 60))
        FileManager.default.createFile(atPath: sourceURL.path, contents: fakeData)

        do {
            try await convertAudioTo16kHzMonoWAV(
            sourceURL: sourceURL,
            destinationURL: destinationURL,
            processRunner: MockAudioProcessRunner(),
            resourceBaseDir: tempDir.path,
            allowSystemOpusDecoderFallback: false
        )
            XCTFail("Expected Opus conversion to fail without opusdec")
        } catch AudioConversionError.opusDecoderNotFound {
            // Expected.
        } catch {
            XCTFail("Expected opusDecoderNotFound, got \(error)")
        }
    }

    func testOggExtensionUsesOpusDecoderPath() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("parrocchettami-audio-converter-tests-\(UUID().uuidString)", isDirectory: true)
        let binDir = tempDir.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let opusdecURL = binDir.appendingPathComponent("opusdec")
        FileManager.default.createFile(atPath: opusdecURL.path, contents: Data(), attributes: [
            .posixPermissions: 0o755
        ])
        let sourceURL = tempDir.appendingPathComponent("voice.ogg")
        FileManager.default.createFile(
            atPath: sourceURL.path,
            contents: Data([0x4f, 0x67, 0x67, 0x53]) + Data(repeating: 0, count: 60)
        )

        let runner = MockAudioProcessRunner()
        try await convertAudioTo16kHzMonoWAV(
            sourceURL: sourceURL,
            destinationURL: tempDir.appendingPathComponent("output.wav"),
            processRunner: runner,
            resourceBaseDir: tempDir.path
        )

        XCTAssertEqual(runner.calls.first?.executableURL.path, opusdecURL.path)
    }

    func testAfconvertFailureFallsBackToStreamingAVFoundationConversion() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("parrocchettami-audio-converter-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("source.wav")
        let destinationURL = tempDir.appendingPathComponent("output.wav")
        try writeStereoAudioFixture(to: sourceURL)
        let runner = MockAudioProcessRunner(terminationStatus: 1, createsOutput: false)

        try await convertAudioTo16kHzMonoWAV(
            sourceURL: sourceURL,
            destinationURL: destinationURL,
            processRunner: runner
        )

        let outputFile = try AVAudioFile(forReading: destinationURL)
        XCTAssertEqual(outputFile.fileFormat.sampleRate, 16_000, accuracy: 0.01)
        XCTAssertEqual(outputFile.fileFormat.channelCount, 1)
        XCTAssertEqual(outputFile.fileFormat.commonFormat, .pcmFormatInt16)
        XCTAssertGreaterThan(outputFile.length, 0)
    }

    func testAdvertisedFormatsConvertEndToEndWhenFixtureToolsAreAvailable() async throws {
        let ffmpegPaths = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        guard let ffmpegPath = ffmpegPaths.first(where: {
            FileManager.default.isExecutableFile(atPath: $0)
        }) else {
            throw XCTSkip("ffmpeg is only required for generating integration-test fixtures")
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("parrocchettami-audio-format-integration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceWAV = tempDir.appendingPathComponent("source.wav")
        try writeStereoAudioFixture(to: sourceWAV)
        let formats: [(extension: String, arguments: [String])] = [
            ("wav", []),
            ("mp3", []),
            ("m4a", ["-c:a", "aac"]),
            ("flac", []),
            ("aiff", []),
            ("ogg", ["-c:a", "libopus"]),
            ("opus", ["-c:a", "libopus"]),
        ]

        for format in formats {
            let inputURL: URL
            if format.extension == "wav" {
                inputURL = sourceWAV
            } else {
                inputURL = tempDir.appendingPathComponent("source.\(format.extension)")
                let generation = try await ProcessRunner().run(
                    executableURL: URL(fileURLWithPath: ffmpegPath),
                    arguments: [
                        "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
                        "-i", sourceWAV.path,
                    ] + format.arguments + [inputURL.path]
                )
                XCTAssertEqual(
                    generation.terminationStatus,
                    0,
                    "Could not generate the \(format.extension) fixture: \(generation.text)"
                )
            }

            if ["ogg", "opus"].contains(format.extension),
               locateOpusDecoder(resourceBaseDir: tempDir.path) == nil {
                continue
            }
            let outputURL = tempDir.appendingPathComponent("output-\(format.extension).wav")
            try await convertAudioTo16kHzMonoWAV(
                sourceURL: inputURL,
                destinationURL: outputURL,
                resourceBaseDir: tempDir.path
            )
            let outputFile = try AVAudioFile(forReading: outputURL)
            XCTAssertEqual(outputFile.fileFormat.sampleRate, 16_000, accuracy: 0.01)
            XCTAssertEqual(outputFile.fileFormat.channelCount, 1)
            XCTAssertEqual(outputFile.fileFormat.commonFormat, .pcmFormatInt16)
            XCTAssertGreaterThan(outputFile.length, 0, "Empty \(format.extension) output")
        }
    }

    private func writeStereoAudioFixture(to url: URL) throws {
        let sampleRate: UInt32 = 44_100
        let channels: UInt16 = 2
        let bitsPerSample: UInt16 = 16
        let frameCount = 4_410
        let bytesPerFrame = Int(channels * bitsPerSample / 8)
        let audioByteCount = frameCount * bytesPerFrame
        var data = Data()

        func appendASCII(_ value: String) {
            data.append(value.data(using: .ascii)!)
        }
        func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLittleEndian(UInt32(36 + audioByteCount))
        appendASCII("WAVEfmt ")
        appendLittleEndian(UInt32(16))
        appendLittleEndian(UInt16(1))
        appendLittleEndian(channels)
        appendLittleEndian(sampleRate)
        appendLittleEndian(sampleRate * UInt32(bytesPerFrame))
        appendLittleEndian(UInt16(bytesPerFrame))
        appendLittleEndian(bitsPerSample)
        appendASCII("data")
        appendLittleEndian(UInt32(audioByteCount))
        for frame in 0..<frameCount {
            let sample = Int16(sin(Double(frame) * 0.04) * 6_000)
            for _ in 0..<channels {
                appendLittleEndian(sample)
            }
        }
        try data.write(to: url)
    }
}

private final class MockAudioProcessRunner: ProcessRunning {
    struct Call {
        let executableURL: URL
        let arguments: [String]
        let environment: [String: String]
    }

    private(set) var calls: [Call] = []
    private let terminationStatus: Int32
    private let createsOutput: Bool

    init(terminationStatus: Int32 = 0, createsOutput: Bool = true) {
        self.terminationStatus = terminationStatus
        self.createsOutput = createsOutput
    }

    func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]
    ) async throws -> ProcessOutput {
        calls.append(Call(
            executableURL: executableURL,
            arguments: arguments,
            environment: environment
        ))

        if createsOutput, let outputPath = arguments.last {
            let header = Data(repeating: 0, count: 44)
            let payload = Data(repeating: 1, count: 16)
            FileManager.default.createFile(
                atPath: outputPath,
                contents: header + payload
            )
        }

        return ProcessOutput(terminationStatus: terminationStatus, data: Data())
    }
}
