import AVFoundation

struct AudioChunk {
    let url: URL
    let startTime: TimeInterval
    let duration: TimeInterval
}

struct AudioChunkingConfiguration {
    var targetDuration: TimeInterval = 240
    var maximumDuration: TimeInterval = 300
    var minimumFinalDuration: TimeInterval = 15
    var analysisWindowDuration: TimeInterval = 0.5
    var silenceRMSThreshold: Float = 0.012
}

func splitAudioForTranscription(
    sourceURL: URL,
    outputDirectory: URL,
    configuration: AudioChunkingConfiguration = AudioChunkingConfiguration()
) throws -> [AudioChunk] {
    let input = try AVAudioFile(forReading: sourceURL)
    let format = input.processingFormat
    let sampleRate = format.sampleRate

    guard sampleRate > 0, input.length > 0 else {
        throw AudioChunkingError.invalidAudio
    }

    guard configuration.targetDuration.isFinite,
          configuration.maximumDuration.isFinite,
          configuration.minimumFinalDuration.isFinite,
          configuration.analysisWindowDuration.isFinite,
          configuration.silenceRMSThreshold.isFinite,
          configuration.targetDuration > 0,
          configuration.maximumDuration >= configuration.targetDuration,
          configuration.minimumFinalDuration >= 0,
          configuration.minimumFinalDuration <= configuration.targetDuration,
          configuration.analysisWindowDuration > 0,
          configuration.silenceRMSThreshold >= 0 else {
        throw AudioChunkingError.invalidConfiguration
    }

    let totalDuration = Double(input.length) / sampleRate
    guard totalDuration > configuration.maximumDuration else {
        return [AudioChunk(url: sourceURL, startTime: 0, duration: totalDuration)]
    }

    let targetFrames = AVAudioFramePosition(configuration.targetDuration * sampleRate)
    let maximumFrames = AVAudioFramePosition(configuration.maximumDuration * sampleRate)
    let minimumFinalFrames = AVAudioFramePosition(
        configuration.minimumFinalDuration * sampleRate
    )
    let analysisFrames = AVAudioFrameCount(max(
        1,
        Int(configuration.analysisWindowDuration * sampleRate)
    ))

    var chunks: [AudioChunk] = []
    var writer: AVAudioFile?
    var chunkStartFrame: AVAudioFramePosition = 0
    var chunkFrameCount: AVAudioFramePosition = 0

    func startWriter() throws -> AVAudioFile {
        let chunkURL = outputDirectory.appendingPathComponent(
            String(format: "transcription-chunk-%04d.wav", chunks.count + 1)
        )
        try? FileManager.default.removeItem(at: chunkURL)
        return try AVAudioFile(
            forWriting: chunkURL,
            settings: input.fileFormat.settings,
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
    }

    func finishChunk(_ chunkWriter: AVAudioFile) {
        let duration = Double(chunkFrameCount) / sampleRate
        chunks.append(AudioChunk(
            url: chunkWriter.url,
            startTime: Double(chunkStartFrame) / sampleRate,
            duration: duration
        ))
        chunkStartFrame += chunkFrameCount
        chunkFrameCount = 0
    }

    while input.framePosition < input.length {
        if writer == nil {
            writer = try startWriter()
        }

        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: analysisFrames
        ) else {
            throw AudioChunkingError.cannotAllocateBuffer
        }

        try input.read(into: buffer, frameCount: analysisFrames)
        guard buffer.frameLength > 0 else { break }

        try writer?.write(from: buffer)
        chunkFrameCount += AVAudioFramePosition(buffer.frameLength)

        let reachedTarget = chunkFrameCount >= targetFrames
        let reachedMaximum = chunkFrameCount >= maximumFrames
        let reachedEnd = input.framePosition >= input.length
        let remainingFrames = input.length - input.framePosition
        let wouldCreateTinyFinalChunk = remainingFrames > 0
            && remainingFrames < minimumFinalFrames
        let foundQuietBoundary = reachedTarget
            && audioRMS(buffer) <= configuration.silenceRMSThreshold

        if reachedEnd
            || (!wouldCreateTinyFinalChunk && (reachedMaximum || foundQuietBoundary)) {
            if let writer {
                finishChunk(writer)
            }
            writer = nil
        }
    }

    if let writer, chunkFrameCount > 0 {
        finishChunk(writer)
    }

    guard !chunks.isEmpty else {
        throw AudioChunkingError.invalidAudio
    }
    return chunks
}

private func audioRMS(_ buffer: AVAudioPCMBuffer) -> Float {
    guard let channels = buffer.floatChannelData else {
        return .greatestFiniteMagnitude
    }

    let frameCount = Int(buffer.frameLength)
    let channelCount = Int(buffer.format.channelCount)
    guard frameCount > 0, channelCount > 0 else { return 0 }

    var sum: Float = 0
    for channel in 0..<channelCount {
        let samples = channels[channel]
        for frame in 0..<frameCount {
            let sample = samples[frame]
            sum += sample * sample
        }
    }

    return sqrt(sum / Float(frameCount * channelCount))
}

enum AudioChunkingError: LocalizedError {
    case cannotAllocateBuffer
    case invalidAudio
    case invalidConfiguration

    var errorDescription: String? {
        switch self {
        case .cannotAllocateBuffer:
            return "Cannot allocate an audio buffer for chunked transcription."
        case .invalidAudio:
            return "The converted audio is empty or unreadable."
        case .invalidConfiguration:
            return "The audio chunking configuration is invalid."
        }
    }
}
