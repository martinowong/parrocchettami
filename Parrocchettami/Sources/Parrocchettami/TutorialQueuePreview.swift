import SwiftUI

/// The tour uses the real controls, with no access to the user's queue or files.
struct TutorialQueuePreview: View {
    private static let jobs: [BatchTranscriptionJob] = [
        .init(sourceURL: URL(fileURLWithPath: "/Interview.m4a"), languageCode: "en", languageName: "English",
              audioDuration: 83),
        .init(sourceURL: URL(fileURLWithPath: "/Research notes.wav"), languageCode: "", languageName: "Auto-detect",
              audioDuration: 152)
    ]

    var body: some View {
        BatchQueueView(
            engineName: "Example queue", engineReady: true, jobs: Self.jobs,
            activeJobID: nil, isRunning: false, isPaused: false,
            phase: .idle, activeProgress: nil,
            languages: TranscriptionLanguage.supported, notice: nil, canShowExport: false,
            onAddFiles: {}, onStart: {}, onResolveLanguages: {}, onPauseAfterCurrent: {},
            onCancel: { _ in }, onRetry: { _ in }, onRemove: { _ in }, onMove: { _, _ in },
            onLanguage: { _, _ in }, onReview: { _ in }, onReviewResults: {}, onExportAll: {},
            onShowExport: {}, onClearFinished: {}, onCancelRemaining: {}
        )
        .frame(height: 380)
        .allowsHitTesting(false)
    }
}
