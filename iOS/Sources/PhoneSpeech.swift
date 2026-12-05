import AVFoundation
import Combine

@MainActor
final class PhoneSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = PhoneSpeech()
    private let synthesizer = AVSpeechSynthesizer()
    static let speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    private var speed: Float {
        let stored = UserDefaults.standard.double(forKey: "phoneSpeechSpeed")
        return Float(Self.speeds.contains(stored) ? stored : 1)
    }
    private var selectedVoice: PhoneVoice {
        UserDefaults.standard.string(forKey: "phoneVoice").flatMap(PhoneVoice.init) ?? .initial
    }
    private var currentUtterance: AVSpeechUtterance?
    private var speechStart: CheckedContinuation<Void, any Error>?
    private let tempo = AVAudioUnitTimePitch()
    private let neural = NeuralSpeech()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var job: Task<Void, any Error>?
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
        engine.attach(tempo)
        synthesizer.usesApplicationAudioSession = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(audioInterrupted(_:)),
            name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance()
        )
    }

    private func preparedText(_ selection: String) -> String {
        CitationCleanup.prepare(selection, skippingCitations: UserDefaults.standard.bool(forKey: "skipPandocCitations"))
    }

    private func activateAudio() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
    }

    private func speakSystem(_ content: String) throws {
        try activateAudio()
        let utterance = AVSpeechUtterance(string: content)
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate,
                             max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * speed))
        currentUtterance = utterance
        isSpeaking = true
        status = "Starting speech…"
        synthesizer.speak(utterance)
    }

    func speakFromShortcut(_ selection: String) async throws {
        stop()
        text = selection
        errorMessage = nil
        let content = preparedText(selection)
        guard !content.isEmpty else { return }
        let voice = selectedVoice
        if voice != .system {
            // Keep the intent active across CPU generation and the gaps between passages.
            let id = requestID
            startNeural(content, voice: voice, background: true)
            let reading = job
            try await withTaskCancellationHandler {
                try await reading?.value
                try Task.checkCancellation()
            } onCancel: {
                Task { @MainActor in
                    if self.requestID == id { self.stop() }
                }
            }
            return
        }
        let id = requestID
        let timeout = Task {
            try await Task.sleep(for: .seconds(12))
            guard requestID == id, speechStart != nil else { return }
            let error = NSError(domain: "SayIt", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "The system voice could not start playback. Try again or check your audio output."
            ])
            speechStart?.resume(throwing: error)
            speechStart = nil
            errorMessage = error.localizedDescription
            stop()
        }
        defer { timeout.cancel() }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                do {
                    try speakSystem(content)
                    speechStart = continuation
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            Task { @MainActor in
                if self.requestID == id { self.stop() }
            }
        }
    }

    func speak(_ selection: String) {
        let content = preparedText(selection)
        stop()
        guard !content.isEmpty else { return }
        errorMessage = nil
        let voice = selectedVoice
        if voice == .system {
            do {
                try speakSystem(content)
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }
        startNeural(content, voice: voice, background: false)
    }

    private func startNeural(_ content: String, voice: PhoneVoice, background: Bool) {
        let id = requestID
        let previous = job
        isSpeaking = true
        errorMessage = nil
        status = "Preparing speech…"
        job = Task {
            // A cancelled model call may still be unwinding on the GPU.
            _ = await previous?.result
            try Task.checkCancellation()
            do {
                status = "Loading \(voice.rawValue)…"
                try await neural.prepare(voice, background: background) { progress in
                    guard self.requestID == id else { return }
                    self.status = progress
                }
                try Task.checkCancellation()
                try activateAudio()
                tempo.rate = speed
                let chunks = TextChunker(targetCharacterCount: 120, hardCharacterLimit: 200).chunks(for: content)
                for (index, chunk) in chunks.enumerated() {
                    status = "Generating passage \(index + 1) of \(chunks.count)…"
                    let audio = try await neural.synthesize(chunk.text, background: background)
                    try Task.checkCancellation()
                    status = "Speaking passage \(index + 1) of \(chunks.count)"
                    try await play(audio.samples, rate: audio.rate, id: id)
                    try Task.checkCancellation()
                }
            } catch {
                if id == requestID {
                    errorMessage = error.localizedDescription
                    stop()
                }
                throw error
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
            engine.connect(player, to: tempo, format: format)
            engine.connect(tempo, to: engine.mainMixerNode, format: format)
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
        currentUtterance = nil
        speechStart?.resume(throwing: CancellationError())
        speechStart = nil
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

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let currentUtterance, ObjectIdentifier(currentUtterance) == id else { return }
            status = "Speaking"
            speechStart?.resume()
            speechStart = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        endUtterance(ObjectIdentifier(utterance))
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        endUtterance(ObjectIdentifier(utterance))
    }

    nonisolated private func endUtterance(_ id: ObjectIdentifier) {
        Task { @MainActor in
            guard let currentUtterance, ObjectIdentifier(currentUtterance) == id else { return }
            stop()
        }
    }
}
