import AppIntents

struct SpeakSelectionIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Speak Selected Text"
    static let openAppWhenRun = false

    @Parameter(title: "Text", inputOptions: .init(multiline: true))
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Speak \(\.$text) with Say It")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneSpeech.shared.speakFromShortcut(text)
        return .result()
    }
}
