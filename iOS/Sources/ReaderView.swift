import SwiftUI

struct ReaderView: View {
    @ObservedObject private var speech = PhoneSpeech.shared
    @AppStorage("phoneVoice") private var voice = PhoneVoice.initial
    @AppStorage("phoneSpeechSpeed") private var speed = 1.0
    @State private var showHelp = false
    @AppStorage("skipPandocCitations") private var skipCitations = false

    private var spokenText: String {
        CitationCleanup.prepare(speech.text, skippingCitations: skipCitations)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Paste or type text to read aloud.")
                    .foregroundStyle(.secondary)
                SelectionEditor(text: $speech.text, speak: speech.speak)
                    .padding(6)
                    .frame(minHeight: 120)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(.secondary.opacity(0.4))
                            .allowsHitTesting(false)
                    }
                    .accessibilityLabel("Text to read")
                Picker("Voice", selection: $voice) {
                    ForEach(PhoneVoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .disabled(speech.isSpeaking)
                if voice != .system {
                    Text(voice == .phonon ? "First use downloads about 110 MB." : "First use downloads about 2 GB.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Speed") {
                    Picker("Speed", selection: $speed) {
                        ForEach(PhoneSpeech.speeds, id: \.self) { speed in
                            Text("\(speed.formatted())×").tag(speed)
                        }
                    }
                    .labelsHidden()
                    .disabled(speech.isSpeaking)
                }
                Toggle("Skip citation markers", isOn: $skipCitations)
                if !speech.status.isEmpty { Text(speech.status).font(.callout) }
                if let message = speech.errorMessage {
                    Text(message)
                        .foregroundStyle(.red)
                }
                HStack {
                    Button("Speak", systemImage: "play.fill") {
                        speech.speak(speech.text)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(spokenText.isEmpty || speech.isSpeaking)
                    Button("Stop", systemImage: "stop.fill") {
                        speech.stop()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!speech.isSpeaking)
                }
            }
            .padding()
            .navigationTitle("Say It")
            .toolbar {
                Button("Read from other apps", systemImage: "questionmark.circle") { showHelp = true }
            }
            .alert("Read from other apps", isPresented: $showHelp) {
                Button("Done") {}
            } message: {
                Text("In Shortcuts, create a shortcut named Say It. Enable Show in Share Sheet and set the input to Text. Add Say It’s Speak Selected Text action and choose Shortcut Input as its Text. Then highlight words in another app and tap Share → Say It. For copied text, set If There’s No Input to Get Clipboard. The shortcut reads in the background using your saved voice and speed.")
            }
        }
    }
}
