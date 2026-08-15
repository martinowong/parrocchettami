#if DEBUG
import SwiftUI

@MainActor
struct DesignGraphInputStates: View {
    @StateObject private var idle = AudioRecorder.designGraphFixture(.idle)
    @StateObject private var recording = AudioRecorder.designGraphFixture(.recording)
    @StateObject private var paused = AudioRecorder.designGraphFixture(.paused)
    @StateObject private var finishing = AudioRecorder.designGraphFixture(.finishing)
    @StateObject private var noMicrophone = AudioRecorder.designGraphFixture(.idle, hasMicrophones: false)

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            inputNode("input-ready", "Ready", "Both sources available.", recorder: idle)
            inputNode("input-unavailable", "Engine unavailable", "All primary source actions disabled.", recorder: idle, isReady: false)
            inputNode("input-no-microphone", "No microphone", "File input remains available while recording explains the missing device.", recorder: noMicrophone)
            DesignGraphNodeCard(
                id: "microphone-permission-denied",
                title: "Microphone permission denied",
                subtitle: "The production recovery copy points to the exact System Settings location.",
                tags: ["input", "permission", "recovery"]
            ) {
                ErrorDetailsSheet(
                    message: "Microphone access is disabled. Enable it in System Settings › Privacy & Security › Microphone.",
                    canRetry: false,
                    retry: {},
                    dismiss: {}
                )
                .frame(height: 250)
            }
            inputNode("recording-active", "Recording", "Live waveform with pause, finish and discard.", recorder: recording, elapsed: 83)
            inputNode("recording-paused", "Recording paused", "Waveform is stable and the primary action becomes Resume.", recorder: paused, elapsed: 83)
            inputNode("recording-finishing", "Finishing recording", "Conversion blocks both input routes.", recorder: finishing)
        }
    }

    private func inputNode(
        _ id: String,
        _ title: String,
        _ subtitle: String,
        recorder: AudioRecorder,
        isReady: Bool = true,
        elapsed: TimeInterval = 0
    ) -> some View {
        DesignGraphNodeCard(id: id, title: title, subtitle: subtitle, tags: ["input", stateTag(recorder)]) {
            InputWorkspace(
                recorder: recorder,
                isReady: isReady,
                isTranscribing: false,
                elapsedTime: elapsed,
                onChooseFile: {},
                onToggleRecording: {},
                onStopRecording: {},
                onDiscardRecording: {},
                onDropFile: { _ in },
                onDropError: { _ in }
            )
            .frame(height: 240)
        }
    }

    private func stateTag(_ recorder: AudioRecorder) -> String {
        if recorder.isFinishingRecording { return "finishing" }
        if recorder.isPaused { return "paused" }
        if recorder.isRecording { return "recording" }
        return "idle"
    }
}

@MainActor
struct DesignGraphProgressStates: View {
    @StateObject private var modelReady = ModelInstaller.designGraphFixture(.readyToDownload)
    @StateObject private var modelDownloading = ModelInstaller.designGraphFixture(.downloading(0.43))
    @StateObject private var modelFailed = ModelInstaller.designGraphFixture(
        .failed("Download failed: The network connection was interrupted. Your partial download can be resumed.")
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            DesignGraphNodeCard(
                id: "status-badges",
                title: "Status badges",
                subtitle: "The complete compact-status vocabulary.",
                tags: ["component", "status"]
            ) {
                HStack(spacing: 22) {
                    StatusBadge(isReady: false, isWorking: false, hasError: false)
                    StatusBadge(isReady: true, isWorking: false, hasError: false)
                    StatusBadge(isReady: true, isWorking: true, hasError: false)
                    StatusBadge(isReady: false, isWorking: false, hasError: true)
                    StatusBadge(isReady: true, isWorking: false, hasError: false, recordingState: .recording)
                    StatusBadge(isReady: true, isWorking: false, hasError: false, recordingState: .paused)
                }
            }

            DesignGraphNodeCard(
                id: "setup-error",
                title: "Setup failure",
                subtitle: "Long diagnostic copy and retry remain legible.",
                tags: ["error", "long-content"]
            ) {
                SetupRequiredView(
                    message: "The bundled transcription engine could not be verified. Error details remain visible without displacing the recovery action.",
                    onRetry: {}
                )
            }

            modelNode("model-download-ready", "Model download", "First-run download is ready to start.", installer: modelReady)
            modelNode("model-downloading", "Model downloading", "Determinate progress and cancellation remain available.", installer: modelDownloading)
            modelNode("model-download-failed", "Model download failed", "Failure copy stays beside the retry action.", installer: modelFailed)

            progressNode("transcribing", "Transcribing", phase: .transcribing, progress: 0.42)
            progressNode("diarizing", "Speaker diarization", phase: .diarizing, progress: nil)
            errorNode(
                "diarization-unavailable",
                "Diarization unavailable",
                "Speaker diarization helper is unavailable. The transcription is still safe and can be opened without speaker labels."
            )
            errorNode(
                "diarization-failed",
                "Diarization failed",
                "Speaker diarization could not finish for this recording. The transcript was preserved without speaker labels."
            )
            progressNode("chunked-progress", "Long recording", phase: .transcribingSection(3, 8), progress: 0.375)
        }
    }

    private func modelNode(
        _ id: String,
        _ title: String,
        _ subtitle: String,
        installer: ModelInstaller
    ) -> some View {
        DesignGraphNodeCard(id: id, title: title, subtitle: subtitle, tags: ["model", "setup"]) {
            ModelSetupView(installer: installer)
        }
    }

    private func errorNode(_ id: String, _ title: String, _ message: String) -> some View {
        DesignGraphNodeCard(id: id, title: title, subtitle: message, tags: ["diarization", "recovery"]) {
            ErrorDetailsSheet(message: message, canRetry: true, retry: {}, dismiss: {})
                .frame(height: 250)
        }
    }

    private func progressNode(
        _ id: String,
        _ title: String,
        phase: TranscriptionPhase,
        progress: Double?
    ) -> some View {
        DesignGraphNodeCard(
            id: id,
            title: title,
            subtitle: phase.title,
            tags: ["progress", progress == nil ? "indeterminate" : "determinate"]
        ) {
            TranscriptionProgressView(
                fileName: "Quarterly interview — final mix.m4a",
                audioDuration: 2_733,
                phase: phase,
                progress: progress,
                onCancel: {}
            )
        }
    }
}

#endif
