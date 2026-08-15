import AVFoundation
import AudioToolbox
import CoreAudio

struct MicDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
}

final class AudioLevelMeter: ObservableObject {
    @Published var levels: [Float] = Array(repeating: 0.01, count: 30)

    func append(_ level: Float) {
        levels.removeFirst()
        levels.append(level)
    }

    func reset() {
        levels = Array(repeating: 0.01, count: 30)
    }
}

class AudioRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var isPaused = false
    @Published private(set) var isFinishingRecording = false
    @Published private(set) var canRetryFailedConversion = false
    @Published var selectedMic: MicDevice?
    @Published var availableMics: [MicDevice] = []
    @Published private(set) var lastError: String?
    let levelMeter = AudioLevelMeter()

    private var engine: AVAudioEngine?
    private var outputFile: AVAudioFile?
    private var rawRecordingURL: URL?
    private var failedConversionRawURL: URL?
    private let recordingStore: TemporaryRecordingStore
    private let recordingErrorLock = NSLock()
    private var didReportRecordingError = false
    private var meteringFrame = 0

    private init(
        scansMicrophones: Bool,
        recordingStore: TemporaryRecordingStore = .shared
    ) {
        self.recordingStore = recordingStore
        super.init()
        recordingStore.removeStaleRecordings()
        if scansMicrophones {
            scanMics()
        }
    }

    override convenience init() {
        self.init(scansMicrophones: true)
    }

    static func requestPermission() async -> Bool {
        await withCheckedContinuation { c in
            AVCaptureDevice.requestAccess(for: .audio) { c.resume(returning: $0) }
        }
    }

    private func scanMics() {
        let previousID = selectedMic?.id
        let devices = Self.audioInputDevices()
        let defaultID = Self.defaultInputDeviceID()

        availableMics = devices
        selectedMic = devices.first(where: { $0.id == previousID })
            ?? devices.first(where: { $0.id == defaultID })
            ?? devices.first
    }

    func startRecording() -> String? {
        guard !isFinishingRecording else {
            return "Please wait for the previous recording to finish."
        }

        lastError = nil
        didReportRecordingError = false

        let rawURL: URL
        do {
            rawURL = try recordingStore.makeRawRecordingURL()
        } catch {
            return "Cannot prepare recording folder: \(error.localizedDescription)"
        }
        abandonFailedConversion()

        let engine = AVAudioEngine()
        let input = engine.inputNode

        if let selectedMic,
           let audioUnit = input.audioUnit {
            var deviceID = selectedMic.id
            let status = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &deviceID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            guard status == noErr else {
                return "Cannot use \(selectedMic.name) (Core Audio error \(status))"
            }
        }

        let inputFormat = input.outputFormat(forBus: 0)

        guard let outputFile = try? AVAudioFile(forWriting: rawURL, settings: inputFormat.settings) else {
            return "Cannot create audio file"
        }

        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            do {
                try outputFile.write(from: buffer)
            } catch {
                self.reportRecordingErrorOnce("Recording write failed: \(error.localizedDescription)")
            }

            let channelData = buffer.floatChannelData?[0]
            let frameLength = Int(buffer.frameLength)
            self.meteringFrame = (self.meteringFrame + 1) % 6
            if self.meteringFrame == 0, let data = channelData {
                var peak: Float = 0
                for i in 0..<frameLength {
                    let v = abs(data[i])
                    if v > peak { peak = v }
                }
                let level = min(1.0, max(0.01, peak * 3.0))

                DispatchQueue.main.async {
                    self.levelMeter.append(level)
                }
            }
        }

        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            return "Cannot start engine: \(error.localizedDescription)"
        }

        self.engine = engine
        self.outputFile = outputFile
        rawRecordingURL = rawURL
        isPaused = false
        isRecording = true
        return nil
    }

    func stopRecording(completion: @escaping (URL?, String?) -> Void) {
        guard isRecording, !isFinishingRecording else { return }
        isFinishingRecording = true
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        outputFile = nil
        isRecording = false
        isPaused = false
        levelMeter.reset()

        guard let rawURL = rawRecordingURL else {
            completion(nil, "No recording was available to convert.")
            isFinishingRecording = false
            return
        }

        rawRecordingURL = nil
        failedConversionRawURL = rawURL
        convertRecording(rawURL, completion: completion)
    }

    func retryFailedConversion(completion: @escaping (URL?, String?) -> Void) {
        guard !isFinishingRecording, let rawURL = failedConversionRawURL else { return }
        isFinishingRecording = true
        convertRecording(rawURL, completion: completion)
    }

    func abandonFailedConversion() {
        guard !isFinishingRecording else { return }
        if let failedConversionRawURL {
            _ = recordingStore.removeIfOwned(failedConversionRawURL)
            _ = recordingStore.removeIfOwned(recordingStore.convertedURL(for: failedConversionRawURL))
        }
        failedConversionRawURL = nil
        canRetryFailedConversion = false
    }

    private func convertRecording(
        _ rawURL: URL,
        completion: @escaping (URL?, String?) -> Void
    ) {
        let wavURL = recordingStore.convertedURL(for: rawURL)

        Task(priority: .userInitiated) {
            do {
                try await convertAudioTo16kHzMonoWAV(
                    sourceURL: rawURL,
                    destinationURL: wavURL,
                    allowSystemOpusDecoderFallback: false
                )
                _ = recordingStore.removeIfOwned(rawURL)
                await MainActor.run {
                    self.failedConversionRawURL = nil
                    self.canRetryFailedConversion = false
                    completion(wavURL, nil)
                    self.isFinishingRecording = false
                }
            } catch {
                let message = "Recording conversion failed: \(error.localizedDescription)"
                await MainActor.run {
                    self.canRetryFailedConversion = true
                    completion(nil, message)
                    self.isFinishingRecording = false
                }
            }
        }
    }

    func discardRecording() {
        guard !isFinishingRecording else { return }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        outputFile = nil
        isRecording = false
        isPaused = false
        levelMeter.reset()

        if let rawRecordingURL {
            _ = recordingStore.removeIfOwned(rawRecordingURL)
        }
        rawRecordingURL = nil
        abandonFailedConversion()
    }

    func pauseRecording() {
        guard isRecording, !isPaused, let engine else { return }
        engine.pause()
        isPaused = true
    }

    func resumeRecording() {
        guard isRecording, isPaused, let engine else { return }
        do {
            try engine.start()
            isPaused = false
        } catch {
            lastError = "Cannot resume recording: \(error.localizedDescription)"
        }
    }

    func refreshMics() {
        scanMics()
    }

#if DEBUG
    enum DesignGraphState {
        case idle
        case recording
        case paused
        case finishing
    }

    @MainActor
    static func designGraphFixture(
        _ state: DesignGraphState,
        hasMicrophones: Bool = true
    ) -> AudioRecorder {
        let recorder = AudioRecorder(scansMicrophones: false)
        let microphone = MicDevice(id: 1, name: "Studio Microphone")
        if hasMicrophones {
            recorder.availableMics = [
                microphone,
                MicDevice(id: 2, name: "MacBook Pro Microphone")
            ]
            recorder.selectedMic = microphone
        }
        recorder.isRecording = state == .recording || state == .paused
        recorder.isPaused = state == .paused
        recorder.isFinishingRecording = state == .finishing
        recorder.levelMeter.levels = [
            0.08, 0.12, 0.18, 0.32, 0.24, 0.48, 0.61, 0.42, 0.27, 0.72,
            0.58, 0.36, 0.22, 0.45, 0.82, 0.66, 0.31, 0.18, 0.39, 0.56,
            0.73, 0.44, 0.29, 0.51, 0.63, 0.35, 0.21, 0.47, 0.69, 0.40
        ]
        return recorder
    }
#endif

    private func reportRecordingErrorOnce(_ message: String) {
        recordingErrorLock.lock()
        guard !didReportRecordingError else {
            recordingErrorLock.unlock()
            return
        }
        didReportRecordingError = true
        recordingErrorLock.unlock()

        DispatchQueue.main.async {
            self.lastError = message
        }
    }

    private static func audioInputDevices() -> [MicDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0

        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        ) == noErr else { return [] }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)

        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceIDs
        ) == noErr else { return [] }

        return deviceIDs.compactMap { deviceID in
            guard hasInputStreams(deviceID), let name = deviceName(deviceID) else { return nil }
            return MicDevice(id: deviceID, name: name)
        }
    }

    private static func hasInputStreams(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        return status == noErr && dataSize >= MemoryLayout<AudioStreamID>.size
    }

    private static func deviceName(_ deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var dataSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &name)
        return status == noErr ? name?.takeUnretainedValue() as String? : nil
    }

    private static func defaultInputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        return status == noErr && deviceID != kAudioObjectUnknown ? deviceID : nil
    }
}
