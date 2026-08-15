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
    var forcedBoundaryOverlapDuration: TimeInterval = 1.5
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
          configuration.forcedBoundaryOverlapDuration.isFinite,
          configuration.targetDuration > 0,
          configuration.maximumDuration >= configuration.targetDuration,
          configuration.minimumFinalDuration >= 0,
          configuration.minimumFinalDuration <= configuration.targetDuration,
          configuration.analysisWindowDuration > 0,
          configuration.silenceRMSThreshold >= 0,
          configuration.forcedBoundaryOverlapDuration >= 0 else {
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
    let overlapFrames = AVAudioFramePosition(
        min(
            configuration.forcedBoundaryOverlapDuration,
            configuration.maximumDuration / 2
        ) * sampleRate
    )

    guard let analysisBuffer = AVAudioPCMBuffer(
        pcmFormat: format,
        frameCapacity: analysisFrames
    ) else {
        throw AudioChunkingError.cannotAllocateBuffer
    }

    var boundaries: [(end: AVAudioFramePosition, forced: Bool)] = []
    var chunkStartFrame: AVAudioFramePosition = 0

    while input.framePosition < input.length {
        try input.read(into: analysisBuffer, frameCount: analysisFrames)
        guard analysisBuffer.frameLength > 0 else { break }

        let chunkFrameCount = input.framePosition - chunkStartFrame

        let reachedTarget = chunkFrameCount >= targetFrames
        let reachedMaximum = chunkFrameCount >= maximumFrames
        let reachedEnd = input.framePosition >= input.length
        let remainingFrames = input.length - input.framePosition
        let wouldCreateTinyFinalChunk = remainingFrames > 0
            && remainingFrames < minimumFinalFrames
        let foundQuietBoundary = reachedTarget
            && audioRMS(analysisBuffer) <= configuration.silenceRMSThreshold

        if reachedEnd
            || (!wouldCreateTinyFinalChunk && (reachedMaximum || foundQuietBoundary)) {
            boundaries.append((
                end: input.framePosition,
                forced: reachedMaximum && !foundQuietBoundary && !reachedEnd
            ))
            chunkStartFrame = input.framePosition
        }
    }

    if boundaries.last?.end != input.length {
        boundaries.append((end: input.length, forced: false))
    }

    guard !boundaries.isEmpty else {
        throw AudioChunkingError.invalidAudio
    }

    input.framePosition = 0
    let writeCapacity = AVAudioFrameCount(min(maximumFrames, 65_536))
    guard let writeBuffer = AVAudioPCMBuffer(
        pcmFormat: format,
        frameCapacity: writeCapacity
    ) else {
        throw AudioChunkingError.cannotAllocateBuffer
    }

    var chunks: [AudioChunk] = []
    var previousEnd: AVAudioFramePosition = 0
    var previousBoundaryWasForced = false
    for (index, boundary) in boundaries.enumerated() {
        let nominalStart = previousEnd
        let start = previousBoundaryWasForced
            ? max(0, nominalStart - overlapFrames)
            : nominalStart
        let frameCount = boundary.end - start
        guard frameCount > 0 else { continue }

        let chunkURL = outputDirectory.appendingPathComponent(
            String(format: "transcription-chunk-%04d.wav", index + 1)
        )
        try? FileManager.default.removeItem(at: chunkURL)
        let writer = try AVAudioFile(
            forWriting: chunkURL,
            settings: input.fileFormat.settings,
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )

        input.framePosition = start
        var remaining = frameCount
        while remaining > 0 {
            let requested = AVAudioFrameCount(min(AVAudioFramePosition(writeCapacity), remaining))
            try input.read(into: writeBuffer, frameCount: requested)
            guard writeBuffer.frameLength > 0 else { break }
            try writer.write(from: writeBuffer)
            remaining -= AVAudioFramePosition(writeBuffer.frameLength)
        }

        chunks.append(AudioChunk(
            url: chunkURL,
            startTime: Double(start) / sampleRate,
            duration: Double(frameCount) / sampleRate
        ))
        previousEnd = boundary.end
        previousBoundaryWasForced = boundary.forced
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
