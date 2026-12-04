import AppIntents

struct SpeakSelectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Speak Selected Text"
    static let openAppWhenRun = true

    @Parameter(title: "Text", inputOptions: .init(multiline: true))
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Speak \(\.$text) with Say It")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        PhoneSpeech.shared.text = text
        PhoneSpeech.shared.speak(text)
        return .result()
    }
}
