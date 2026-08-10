import FluidAudio
import Foundation
import Darwin

private struct HelperSegment: Codable {
    let speakerID: String
    let start: Double
    let end: Double
}

private struct HelperOutput: Codable {
    let segments: [HelperSegment]
}

private enum HelperError: LocalizedError {
    case missingArgument(String)

    var errorDescription: String? {
        switch self {
        case .missingArgument(let name):
            return "Missing required argument: \(name)"
        }
    }
}

@main
private struct ParrocchettamiDiarizer {
    static func main() async {
        do {
            let arguments = CommandLine.arguments
            let inputURL = try value(after: "--input", in: arguments)
            let modelDirectory = try value(after: "--model-dir", in: arguments)
            let outputURL = try value(after: "--output", in: arguments)
            let expectedSpeakerCount = optionalInt(after: "--speakers", in: arguments)
            let clusteringThreshold = optionalDouble(after: "--threshold", in: arguments) ?? 0.8

            let modelDirectoryURL = URL(fileURLWithPath: modelDirectory, isDirectory: true)
            try FileManager.default.createDirectory(
                at: modelDirectoryURL,
                withIntermediateDirectories: true
            )

            // A slightly more conservative clustering threshold reduces accidental
            // speaker merging on conversational recordings.
            var config = OfflineDiarizerConfig(
                clusteringThreshold: clusteringThreshold,
                exclusiveSegments: true
            )
            if let expectedSpeakerCount {
                config = config.withSpeakers(exactly: expectedSpeakerCount)
            }
            let manager = OfflineDiarizerManager(config: config)
            try await manager.prepareModels(directory: modelDirectoryURL)
            let result = try await manager.process(URL(fileURLWithPath: inputURL))

            let output = HelperOutput(
                segments: result.segments.map {
                    HelperSegment(
                        speakerID: $0.speakerId,
                        start: Double($0.startTimeSeconds),
                        end: Double($0.endTimeSeconds)
                    )
                }
            )
            let data = try JSONEncoder().encode(output)
            try data.write(to: URL(fileURLWithPath: outputURL), options: .atomic)
        } catch {
            FileHandle.standardError.write(
                Data("Diarization failed: \(error.localizedDescription)\n".utf8)
            )
            exit(1)
        }
    }

    private static func value(after flag: String, in arguments: [String]) throws -> String {
        guard let index = arguments.firstIndex(of: flag),
              arguments.indices.contains(index + 1) else {
            throw HelperError.missingArgument(flag)
        }
        return arguments[index + 1]
    }

    private static func optionalInt(after flag: String, in arguments: [String]) -> Int? {
        guard let index = arguments.firstIndex(of: flag),
              arguments.indices.contains(index + 1) else {
            return nil
        }
        return Int(arguments[index + 1])
    }

    private static func optionalDouble(after flag: String, in arguments: [String]) -> Double? {
        guard let index = arguments.firstIndex(of: flag),
              arguments.indices.contains(index + 1) else {
            return nil
        }
        return Double(arguments[index + 1])
    }
}
