import AVFoundation

func convertAudioTo16kHzMonoWAV(
    sourceURL: URL,
    destinationURL: URL,
    processRunner: any ProcessRunning = ProcessRunner(),
    resourceBaseDir: String? = nil,
    allowSystemOpusDecoderFallback: Bool = true
) async throws {
    try? FileManager.default.removeItem(at: destinationURL)

    if ["opus", "ogg"].contains(sourceURL.pathExtension.lowercased()) {
        try await convertOpusTo16kHzMonoWAV(
            sourceURL: sourceURL,
            destinationURL: destinationURL,
            processRunner: processRunner,
            resourceBaseDir: resourceBaseDir,
            allowSystemFallback: allowSystemOpusDecoderFallback
        )
        return
    }

    do {
        try await convertWithAfconvert(
            sourceURL: sourceURL,
            destinationURL: destinationURL,
            processRunner: processRunner
        )
    } catch AudioConversionError.cancelled {
        throw AudioConversionError.cancelled
    } catch {
        let afconvertFailure = error.localizedDescription
        do {
            try convertWithAVFoundation(
                sourceURL: sourceURL,
                destinationURL: destinationURL
            )
        } catch AudioConversionError.cancelled {
            throw AudioConversionError.cancelled
        } catch {
            try? FileManager.default.removeItem(at: destinationURL)
            throw AudioConversionError.allDecodersFailed(
                afconvert: afconvertFailure,
                avFoundation: error.localizedDescription
            )
        }
    }
}

private func convertOpusTo16kHzMonoWAV(
    sourceURL: URL,
    destinationURL: URL,
    processRunner: any ProcessRunning,
    resourceBaseDir: String?,
    allowSystemFallback: Bool
) async throws {
    guard let opusdecURL = locateOpusDecoder(
        resourceBaseDir: resourceBaseDir,
        includeSystemFallbacks: allowSystemFallback
    ) else {
        throw AudioConversionError.opusDecoderNotFound
    }

    guard let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path),
          let fileSize = attrs[.size] as? Int, fileSize > 0 else {
        throw AudioConversionError.invalidSource
    }

    let handle = try FileHandle(forReadingFrom: sourceURL)
    let headerBytes = try handle.read(upToCount: 64) ?? Data()
    try handle.close()
    let headerHex = headerBytes.prefix(16).map { String(format: "%02x", $0) }.joined(separator: " ")
    let headerStr = String(data: headerBytes.prefix(16), encoding: .utf8) ?? "(binary)"
    let isOgg = headerBytes.prefix(4) == Data([0x4f, 0x67, 0x67, 0x53])

    if !isOgg {
        throw AudioConversionError.invalidOpusFormat(fileSize: fileSize, headerHex: headerHex, headerStr: headerStr)
    }

    let decodedURL = destinationURL
        .deletingLastPathComponent()
        .appendingPathComponent("opus-decoded-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: decodedURL) }

    let output: ProcessOutput
    do {
        output = try await processRunner.run(
            executableURL: opusdecURL,
            arguments: [
                "--rate", "16000",
                sourceURL.path,
                decodedURL.path
            ]
        )
    } catch ProcessRunnerError.cancelled {
        throw AudioConversionError.cancelled
    } catch {
        throw AudioConversionError.launchFailed(error.localizedDescription)
    }

    guard output.terminationStatus == 0 else {
        let message = output.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        throw AudioConversionError.opusdecFailed(output.terminationStatus, message)
    }

    try await convertWithAfconvert(
        sourceURL: decodedURL,
        destinationURL: destinationURL,
        processRunner: processRunner
    )
}

private func convertWithAfconvert(
    sourceURL: URL,
    destinationURL: URL,
    processRunner: any ProcessRunning
) async throws {
    let output: ProcessOutput
    do {
        output = try await processRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/afconvert"),
            arguments: [
                "-f", "WAVE",
                "-d", "LEI16@16000",
                "-c", "1",
                sourceURL.path,
                destinationURL.path
            ]
        )
    } catch ProcessRunnerError.cancelled {
        throw AudioConversionError.cancelled
    } catch {
        throw AudioConversionError.launchFailed(error.localizedDescription)
    }

    guard output.terminationStatus == 0 else {
        let message = output.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        throw AudioConversionError.afconvertFailed(output.terminationStatus, message)
    }

    guard FileManager.default.fileExists(atPath: destinationURL.path),
          let size = try? destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
          size > 44 else {
        throw AudioConversionError.invalidOutput
    }
}

private func convertWithAVFoundation(
    sourceURL: URL,
    destinationURL: URL
) throws {
    try? FileManager.default.removeItem(at: destinationURL)

    let inputFile: AVAudioFile
    do {
        inputFile = try AVAudioFile(forReading: sourceURL)
    } catch {
        throw NativeAudioConversionError.operationFailed("opening the input", error)
    }
    let inputFormat = inputFile.processingFormat
    let outputSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
    ]
    guard let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    ) else {
        throw NativeAudioConversionError.cannotCreateOutputFormat
    }
    let outputFile: AVAudioFile
    do {
        outputFile = try AVAudioFile(
            forWriting: destinationURL,
            settings: outputSettings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
    } catch {
        throw NativeAudioConversionError.operationFailed("creating the output", error)
    }
    guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
        throw NativeAudioConversionError.cannotCreateConverter
    }

    let outputCapacity: AVAudioFrameCount = 4_096
    var reachedEndOfInput = false
    var inputReadError: Error?

    while true {
        if Task.isCancelled {
            throw AudioConversionError.cancelled
        }
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: outputFormat,
            frameCapacity: outputCapacity
        ) else {
            throw NativeAudioConversionError.cannotAllocateBuffer
        }

        var conversionError: NSError?
        let status = converter.convert(
            to: outputBuffer,
            error: &conversionError
        ) { requestedFrames, inputStatus in
            if reachedEndOfInput {
                inputStatus.pointee = .endOfStream
                return nil
            }
            let remainingFrames = inputFile.length - inputFile.framePosition
            guard remainingFrames > 0 else {
                reachedEndOfInput = true
                inputStatus.pointee = .endOfStream
                return nil
            }
            let framesToRead = AVAudioFrameCount(
                min(AVAudioFramePosition(requestedFrames), remainingFrames)
            )
            guard let inputBuffer = AVAudioPCMBuffer(
                pcmFormat: inputFormat,
                frameCapacity: framesToRead
            ) else {
                inputReadError = NativeAudioConversionError.cannotAllocateBuffer
                inputStatus.pointee = .noDataNow
                return nil
            }
            do {
                try inputFile.read(into: inputBuffer, frameCount: framesToRead)
            } catch {
                inputReadError = NativeAudioConversionError.operationFailed(
                    "reading \(requestedFrames) frames at \(inputFile.framePosition)",
                    error
                )
                inputStatus.pointee = .noDataNow
                return nil
            }
            guard inputBuffer.frameLength > 0 else {
                reachedEndOfInput = true
                inputStatus.pointee = .endOfStream
                return nil
            }
            inputStatus.pointee = .haveData
            return inputBuffer
        }

        if let inputReadError {
            throw inputReadError
        }
        switch status {
        case .haveData:
            if outputBuffer.frameLength > 0 {
                do {
                    try outputFile.write(from: outputBuffer)
                } catch {
                    throw NativeAudioConversionError.operationFailed("writing PCM audio", error)
                }
            }
        case .inputRanDry:
            continue
        case .endOfStream:
            guard outputFile.length > 0 else {
                throw NativeAudioConversionError.emptyOutput
            }
            return
        case .error:
            throw conversionError ?? NativeAudioConversionError.conversionFailed
        @unknown default:
            throw NativeAudioConversionError.conversionFailed
        }
    }
}

private enum NativeAudioConversionError: LocalizedError {
    case cannotAllocateBuffer
    case cannotCreateConverter
    case cannotCreateOutputFormat
    case conversionFailed
    case emptyOutput
    case operationFailed(String, Error)

    var errorDescription: String? {
        switch self {
        case .cannotAllocateBuffer:
            return "Cannot allocate an audio conversion buffer."
        case .cannotCreateConverter:
            return "This audio codec cannot be converted to PCM."
        case .cannotCreateOutputFormat:
            return "Cannot create the 16 kHz mono output format."
        case .conversionFailed:
            return "Native audio conversion failed."
        case .emptyOutput:
            return "Native audio conversion produced an empty file."
        case .operationFailed(let operation, let error):
            return "Native audio conversion failed while \(operation): \(error.localizedDescription)"
        }
    }
}

func opusDecoderSearchPaths(
    resourceBaseDir: String? = nil,
    includeSystemFallbacks: Bool = true
) -> [String] {
    let base = resourceBaseDir ?? audioResourceBaseDir()
    var bundledPaths = [
        "\(base)/bin/opusdec"
    ]
    if let bundleResourcePath = Bundle.main.resourceURL?.path,
       bundleResourcePath != base {
        bundledPaths.append("\(bundleResourcePath)/bin/opusdec")
    }
    let systemPaths = [
        "/opt/homebrew/bin/opusdec",
        "/usr/local/bin/opusdec",
        "/opt/local/bin/opusdec"
    ]
    return includeSystemFallbacks ? bundledPaths + systemPaths : bundledPaths
}

func locateOpusDecoder(
    resourceBaseDir: String? = nil,
    includeSystemFallbacks: Bool = true
) -> URL? {
    opusDecoderSearchPaths(
        resourceBaseDir: resourceBaseDir,
        includeSystemFallbacks: includeSystemFallbacks
    )
        .first { FileManager.default.isExecutableFile(atPath: $0) }
        .map { URL(fileURLWithPath: $0) }
}

private func audioResourceBaseDir() -> String {
    if let env = ProcessInfo.processInfo.environment["PARROCCHETTAMI_HOME"] {
        return env
    }
    if let resources = Bundle.main.resourceURL?.path {
        return resources
    }
    return FileManager.default.currentDirectoryPath
}

enum AudioConversionError: LocalizedError {
    case allDecodersFailed(afconvert: String, avFoundation: String)
    case afconvertFailed(Int32, String?)
    case cancelled
    case invalidOutput
    case invalidSource
    case invalidOpusFormat(fileSize: Int, headerHex: String, headerStr: String)
    case launchFailed(String)
    case opusdecFailed(Int32, String?)
    case opusDecoderNotFound

    var errorDescription: String? {
        switch self {
        case .allDecodersFailed(let afconvert, let avFoundation):
            return "The audio codec could not be decoded. afconvert: \(afconvert) AVFoundation: \(avFoundation)"
        case .afconvertFailed(let code, let message):
            let detail = message.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown conversion error"
            return "afconvert failed with exit code \(code): \(detail)"
        case .cancelled:
            return nil
        case .invalidOutput:
            return "Audio conversion produced an empty file"
        case .invalidSource:
            return "The audio file is empty or inaccessible"
        case .invalidOpusFormat(let size, let hex, let str):
            return "File is not a valid OGG Opus audio file (\(size) bytes). Header: \(hex) — \"\(str)\""
        case .launchFailed(let message):
            return "Cannot run audio converter: \(message)"
        case .opusdecFailed(let code, let message):
            let detail = message.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown Opus decoding error"
            return "opusdec failed with exit code \(code): \(detail)"
        case .opusDecoderNotFound:
            return "Cannot decode Opus audio because opusdec is not installed or bundled with the app."
        }
    }
}
