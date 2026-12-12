import SwiftUI

/// Each opened entry owns its presentation state. A background job must never
/// change another document's format, grouping or edit destination.
struct TranscriptDocument: View {
    let entry: HistoryEntry
    @ObservedObject var history: HistoryManager
    let onCopy: (String) -> Void
    let onSave: (String, OutputFormat, Data?) -> Void

    @State private var format: OutputFormat
    @State private var grouping: Double

    init(entry: HistoryEntry, history: HistoryManager, onCopy: @escaping (String) -> Void,
         onSave: @escaping (String, OutputFormat, Data?) -> Void) {
        self.entry = entry
        self.history = history
        self.onCopy = onCopy
        self.onSave = onSave
        _format = State(initialValue: entry.outputFormat)
        _grouping = State(initialValue: entry.grouping)
    }

    var body: some View {
        TranscriptView(
            result: entry.result,
            originalText: entry.originalText,
            title: entry.fileName,
            durationText: entry.audioDuration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) },
            languageName: entry.languageName,
            initialRichTextData: entry.richTextData,
            outputFormat: $format,
            grouping: $grouping,
            onCopy: onCopy,
            onSave: onSave,
            onRename: { history.rename(entry, to: $0) },
            onPersistEdits: { history.updateTranscript(entry, text: $0, richTextData: $1) },
            onPresentationChange: { history.updatePresentation(entry, format: $0, grouping: $1) },
            historySaveFailed: history.lastError != nil
        )
    }
}
