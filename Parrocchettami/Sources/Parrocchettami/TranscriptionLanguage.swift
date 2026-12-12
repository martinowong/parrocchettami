import Foundation

struct TranscriptionLanguage: Identifiable, Hashable {
    let code: String
    let name: String

    var id: String { code }

    static let auto = TranscriptionLanguage(code: "", name: "Auto-detect")
    static let supported: [TranscriptionLanguage] = [
        .auto,
        TranscriptionLanguage(code: "en", name: "English"),
        TranscriptionLanguage(code: "fr", name: "French"),
        TranscriptionLanguage(code: "de", name: "German"),
        TranscriptionLanguage(code: "es", name: "Spanish"),
        TranscriptionLanguage(code: "it", name: "Italian"),
        TranscriptionLanguage(code: "pt", name: "Portuguese"),
        TranscriptionLanguage(code: "nl", name: "Dutch"),
        TranscriptionLanguage(code: "pl", name: "Polish"),
        TranscriptionLanguage(code: "ru", name: "Russian"),
        TranscriptionLanguage(code: "uk", name: "Ukrainian"),
        TranscriptionLanguage(code: "cs", name: "Czech"),
        TranscriptionLanguage(code: "sv", name: "Swedish"),
        TranscriptionLanguage(code: "da", name: "Danish"),
        TranscriptionLanguage(code: "fi", name: "Finnish"),
        TranscriptionLanguage(code: "hu", name: "Hungarian"),
        TranscriptionLanguage(code: "ro", name: "Romanian"),
        TranscriptionLanguage(code: "sk", name: "Slovak"),
        TranscriptionLanguage(code: "bg", name: "Bulgarian"),
        TranscriptionLanguage(code: "el", name: "Greek"),
        TranscriptionLanguage(code: "hr", name: "Croatian"),
        TranscriptionLanguage(code: "sl", name: "Slovenian"),
        TranscriptionLanguage(code: "et", name: "Estonian"),
        TranscriptionLanguage(code: "lt", name: "Lithuanian"),
        TranscriptionLanguage(code: "lv", name: "Latvian"),
        TranscriptionLanguage(code: "mt", name: "Maltese"),
    ]
}
