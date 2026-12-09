import AVFoundation
import CoreML
import FluidAudio
import FluidAudioBridge
import Foundation

@main
struct FluidTranscriber {
    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("FluidAudio: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static func option(_ name: String) -> String? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    static func emit(_ progress: FluidProgress) {
        if let data = try? JSONEncoder().encode(progress) {
            FileHandle.standardError.write(data + Data([10]))
        }
    }

    static func run() async throws {
        let directory = option("--model-dir").map { URL(fileURLWithPath: $0) } ?? FluidModelCache.directory
        if CommandLine.arguments.contains("--download") {
            try await downloadMissing(to: directory)
            return
        }
        ModelHub.offlineMode = true
        let models = try loadModels(at: directory)
        if CommandLine.arguments.contains("--validate") {
            print("FluidAudio 0.15.5 · Parakeet TDT 0.6B v3 · Core ML")
            return
        }
        let sections: [FluidSectionRequest]
        if let manifest = option("--manifest") {
            sections = try JSONDecoder().decode([FluidSectionRequest].self, from: Data(contentsOf: URL(fileURLWithPath: manifest)))
        } else if let input = option("--input") {
            let audio = try AVAudioFile(forReading: URL(fileURLWithPath: input))
            sections = [FluidSectionRequest(path: input, offset: 0,
                duration: Double(audio.length) / audio.processingFormat.sampleRate)]
        } else {
            throw Failure("Supply --input WAV, --manifest JSON, --validate, or --download.")
        }
        guard !sections.isEmpty, sections.allSatisfy({ $0.duration.isFinite && $0.duration > 0 }) else {
            throw Failure("The audio manifest is empty or invalid.")
        }
        let manager = AsrManager(config: ASRConfig(parallelChunkConcurrency: 1), models: models)
        var results: [FluidSectionResult] = []
        let totalDuration = sections.reduce(0) { $0 + $1.duration }
        var completed = 0.0
        for (index, section) in sections.enumerated() {
            let base = completed
            emit(FluidProgress(progress: base / totalDuration, section: index + 1, total: sections.count))
            let stream = await manager.transcriptionProgressStream
            let monitor = Task {
                do {
                    for try await value in stream {
                        guard !Task.isCancelled else { break }
                        emit(FluidProgress(progress: min(1, (base + value * section.duration) / totalDuration),
                            section: index + 1, total: sections.count))
                    }
                } catch { /* Inference reports its own error below. */ }
            }
            defer { monitor.cancel() }
            var state = try TdtDecoderState()
            let result = try await manager.transcribe(URL(fileURLWithPath: section.path), decoderState: &state)
            let words = FluidWordAlignment.words(from: (result.tokenTimings ?? []).map {
                FluidToken(text: $0.token, start: $0.startTime, end: $0.endTime, confidence: Double($0.confidence))
            }, duration: section.duration)
            guard result.text.isEmpty || !words.isEmpty else {
                throw Failure("FluidAudio returned text without word timestamps. This model cache is not compatible with transcript export and correction.")
            }
            results.append(FluidSectionResult(text: result.text, words: words, offset: section.offset))
            completed += section.duration
            emit(FluidProgress(progress: completed / totalDuration, section: index + 1, total: sections.count))
        }
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(results))
    }

    static func loadModels(at directory: URL) throws -> AsrModels {
        let missing = FluidModelCache.missingNames(in: directory)
        guard missing.isEmpty else { throw Failure("Shared speech model is missing: \(missing.joined(separator: ", ")). Use Download Missing Models in the app.") }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        let cpu = MLModelConfiguration()
        cpu.computeUnits = .cpuOnly
        let preprocessor = try MLModel(contentsOf: directory.appendingPathComponent("Preprocessor.mlmodelc"), configuration: cpu)
        let encoder = try MLModel(contentsOf: directory.appendingPathComponent("Encoder.mlmodelc"), configuration: config)
        let decoder = try MLModel(contentsOf: directory.appendingPathComponent("Decoder.mlmodelc"), configuration: config)
        let joint = try MLModel(contentsOf: directory.appendingPathComponent(FluidModelCache.jointName(in: directory)), configuration: config)
        let outputs = joint.modelDescription.outputDescriptionsByName
        guard ["token_id", "token_prob", "duration"].allSatisfy({ outputs[$0] != nil }) else {
            throw Failure("The shared joint model is incompatible: token_id, token_prob and duration outputs are required. Existing files were preserved.")
        }
        let raw = try JSONDecoder().decode([String: String].self,
            from: Data(contentsOf: directory.appendingPathComponent(FluidModelCache.vocabularyName(in: directory))))
        let vocabulary = Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in Int(key).map { ($0, value) } })
        guard vocabulary.count >= 8192, vocabulary[0] != nil else {
            throw Failure("The shared vocabulary is not a Parakeet v3 vocabulary. Existing files were preserved.")
        }
        return AsrModels(encoder: encoder, preprocessor: preprocessor, decoder: decoder,
            joint: joint, configuration: config, vocabulary: vocabulary, version: .v3)
    }

    static func downloadMissing(to directory: URL) async throws {
        let names = FluidModelCache.missingNames(in: directory)
        guard !names.isEmpty else { _ = try loadModels(at: directory); return }
        let fm = FileManager.default
        let staging = option("--download-workspace").map { URL(fileURLWithPath: $0) }
            ?? fm.temporaryDirectory.appendingPathComponent("parrocchettami-fluid-download-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        for (index, name) in names.enumerated() {
            if name.hasSuffix(".mlmodelc") {
                try await ModelHub.download(.parakeetV3, subdirectory: name, to: staging,
                    progressHandler: { progress in
                        emit(FluidProgress(progress: (Double(index) + progress.fractionCompleted) / Double(names.count)))
                    })
                let config = MLModelConfiguration()
                config.computeUnits = .cpuOnly
                _ = try MLModel(contentsOf: staging.appendingPathComponent(name), configuration: config)
            } else {
                let url = URL(string: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml/resolve/main/\(name)")!
                let data = try await ModelHub.fetchFile(from: url, description: name)
                _ = try JSONDecoder().decode([String: String].self, from: data)
                try data.write(to: staging.appendingPathComponent(name), options: .atomic)
            }
            try FluidModelCache.publishMissing(from: staging, to: directory, names: [name])
        }
        _ = try loadModels(at: directory)
        emit(FluidProgress(progress: 1))
    }
}

private struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
