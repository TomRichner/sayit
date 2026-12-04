import AVFoundation
import Combine

@MainActor
final class PhoneSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = PhoneSpeech()
    private let synthesizer = AVSpeechSynthesizer()
    private let neural = NeuralSpeech()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var job: Task<Void, Never>?
    private var requestID = UUID()
    private var playback: CheckedContinuation<Void, Never>?
    @Published var text = ""
    @Published private(set) var isSpeaking = false
    @Published private(set) var status = ""
    @Published private(set) var errorMessage: String?

    override init() {
        super.init()
        synthesizer.delegate = self
        engine.attach(player)
        NotificationCenter.default.addObserver(
            self, selector: #selector(audioInterrupted(_:)),
            name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance()
        )
    }

    func speak(_ selection: String) {
        let settings = UserDefaults.standard
        let content = CitationCleanup.prepare(selection, skippingCitations: settings.bool(forKey: "skipPandocCitations"))
        stop()
        guard !content.isEmpty else { return }
        let voice = settings.string(forKey: "phoneVoice").flatMap(PhoneVoice.init) ?? .initial
        let id = requestID
        let previous = job
        isSpeaking = true
        errorMessage = nil
        status = "Preparing speech…"
        job = Task {
            // A cancelled model call may still be unwinding on the GPU.
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                if voice != .system {
                    status = "Loading \(voice.rawValue)…"
                    try await neural.prepare(voice) { progress in
                        guard self.requestID == id else { return }
                        self.status = progress.isFinished ? "Loading model…" : "Downloading model · \(Int(progress.fractionCompleted * 100))%"
                    }
                }
                try Task.checkCancellation()
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .spokenAudio)
                try session.setActive(true)
                if voice == .system {
                    status = "Speaking"
                    synthesizer.speak(AVSpeechUtterance(string: content))
                    return
                }
                let chunks = TextChunker(targetCharacterCount: 120, hardCharacterLimit: 200).chunks(for: content)
                for (index, chunk) in chunks.enumerated() {
                    status = "Generating passage \(index + 1) of \(chunks.count)…"
                    let audio = try await neural.synthesize(chunk.text)
                    try Task.checkCancellation()
                    status = "Speaking passage \(index + 1) of \(chunks.count)"
                    try await play(audio.samples, rate: audio.rate, id: id)
                    try Task.checkCancellation()
                }
            } catch {
                guard id == requestID else { return }
                errorMessage = error.localizedDescription
            }
            if id == requestID { stop() }
        }
    }

    private func play(_ samples: [Float], rate: Int, id: UUID) async throws {
        let count = AVAudioFrameCount(samples.count)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let channel = buffer.floatChannelData?[0] else { throw CocoaError(.coderInvalidValue) }
        buffer.frameLength = count
        channel.update(from: samples, count: samples.count)
        if !engine.isRunning {
            engine.connect(player, to: engine.mainMixerNode, format: format)
            try engine.start()
        }
        await withCheckedContinuation { continuation in
            playback = continuation
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.requestID == id else { return }
                    self.finishBuffer()
                }
            }
            player.play()
        }
    }

    @objc nonisolated private func audioInterrupted(_ note: Notification) {
        guard let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              value == AVAudioSession.InterruptionType.began.rawValue else { return }
        Task { @MainActor in self.stop() }
    }

    private func finishBuffer() {
        playback?.resume()
        playback = nil
    }

    func stop() {
        requestID = UUID()
        job?.cancel()
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        player.stop()
        engine.stop()
        finishBuffer()
        if isSpeaking {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        isSpeaking = false
        status = ""
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            if status == "Speaking", !self.synthesizer.isSpeaking { stop() }
        }
    }
}
