import UniformTypeIdentifiers

enum SupportedAudioFormats {
    static let pickerTypes: [UTType] = [
        .wav,
        .mp3,
        .mpeg4Audio,
        .aiff,
    ] + ["flac", "ogg", "opus"].compactMap { UTType(filenameExtension: $0) }

    private static let fileExtensions: Set<String> = [
        "wav", "wave", "mp3", "m4a", "flac", "ogg", "opus", "aiff",
    ]

    static func contains(_ url: URL) -> Bool {
        fileExtensions.contains(url.pathExtension.lowercased())
    }

    static func unsupportedFileMessage(for url: URL) -> String {
        "“\(url.lastPathComponent)” is not a supported audio file.\n" +
            "Supported formats: WAV, MP3, M4A, FLAC, OGG Opus, OPUS, AIFF."
    }
}
