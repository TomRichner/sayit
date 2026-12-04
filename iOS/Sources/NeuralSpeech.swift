import Foundation
import HuggingFace
@preconcurrency import MLXAudioTTS

enum PhoneVoice: String, CaseIterable {
    static var initial: Self {
        #if targetEnvironment(simulator)
        .system
        #else
        .phonon
        #endif
    }

    case phonon = "Phonon 31M English"
    case qwen = "Qwen3 TTS 0.6B"
    case system = "Apple system voice"
}

actor NeuralSpeech {
    private var loaded: (PhoneVoice, any SpeechGenerationModel & Sendable)?

    func prepare(_ voice: PhoneVoice, progress: @escaping @MainActor @Sendable (Progress) -> Void) async throws {
        #if targetEnvironment(simulator)
        throw NSError(domain: "SayIt", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "Phonon and Qwen need a physical iPhone GPU. Select Apple system voice to try playback in Simulator."
        ])
        #else
        if loaded?.0 == voice { return }
        loaded = nil
        let repo: Repo.ID
        let revision: String
        switch voice {
        case .phonon:
            repo = "gradium/phonon-31m-en"
            revision = "541f5752bc3c79583068bb205bfda5eb39aaa08a"
        case .qwen:
            repo = "mlx-community/Qwen3-TTS-12Hz-0.6B-Base-8bit"
            revision = "50f45ef0047cde7e84c2ef04326acb8ada2436a7"
        case .system:
            return
        }
        let directory = try await HubClient.default.downloadSnapshot(
            of: repo, revision: revision,
            matching: ["*.json", "*.safetensors", "*.model", "*.txt", "*.jinja"],
            maxConcurrentDownloads: 2, progressHandler: progress
        )
        try Task.checkCancellation()
        let model: any SpeechGenerationModel & Sendable
        if voice == .phonon {
            model = try await PocketTTSModel.fromModelDirectory(directory)
        } else {
            model = try await Qwen3TTSModel.fromModelDirectory(directory)
        }
        try Task.checkCancellation()
        loaded = (voice, model)
        #endif
    }

    func synthesize(_ text: String) async throws -> (samples: [Float], rate: Int) {
        guard let (voice, model) = loaded else { throw CocoaError(.fileReadUnknown) }
        let audio = try await model.generate(
            text: text, voice: voice == .phonon ? "default" : nil,
            refAudio: nil, refText: nil, language: voice == .phonon ? "en" : "auto",
            generationParameters: model.defaultGenerationParameters
        )
        try Task.checkCancellation()
        let samples = audio.asArray(Float.self)
        guard !samples.isEmpty, samples.allSatisfy(\.isFinite) else {
            throw NSError(domain: "SayIt", code: 1, userInfo: [NSLocalizedDescriptionKey: "The model returned no playable audio."])
        }
        return (samples, model.sampleRate)
    }
}
