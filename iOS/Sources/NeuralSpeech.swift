import Foundation
import MLX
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

struct ModelTransfer {
    private var bytesByTask: [Int: Int64] = [:]
    private(set) var received: Int64 = 0
    private(set) var lastActivity = ContinuousClock.now

    mutating func record(task: Int, bytes: Int64, now: ContinuousClock.Instant) {
        let previous = bytesByTask[task, default: 0]
        guard bytes > previous else { return }
        bytesByTask[task] = bytes
        received += bytes - previous
        lastActivity = now
    }

    func status(at now: ContinuousClock.Instant, activeFiles: [String] = []) -> String {
        let seconds = lastActivity.duration(to: now).components.seconds
        let amount = received.formatted(.byteCount(style: .file, allowedUnits: received >= 1_000_000 ? .mb : .all))
        let details = activeFiles.isEmpty ? "" : "\n" + activeFiles.joined(separator: "\n")
        if seconds >= 10 {
            return "\(amount) received · No new data for \(seconds)s\(details)"
        }
        return received == 0 ? "Connecting to model repository…" : "Downloading model · \(amount) received\(details)"
    }
}

actor NeuralSpeech {
    private var loaded: (PhoneVoice, any SpeechGenerationModel & Sendable)?

    private var loadedInBackground = false

    nonisolated func prepare(_ voice: PhoneVoice, background: Bool = false, progress: @escaping @MainActor @Sendable (String) -> Void) async throws {
        #if targetEnvironment(simulator)
        throw NSError(domain: "SayIt", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "Phonon and Qwen need a physical iPhone GPU. Select Apple system voice to try playback in Simulator."
        ])
        #else
        try await Device.withDefaultDevice(background ? .cpu : .gpu) {
            try await self.load(voice, background: background, progress: progress)
        }
        #endif
    }

    private func load(_ voice: PhoneVoice, background: Bool, progress: @escaping @MainActor @Sendable (String) -> Void) async throws {
        if loaded?.0 == voice && loadedInBackground == background { return }
        loaded = nil
        // iOS has no MLX CPU JIT. Use eager kernels for background speech.
        MLX.compile(enable: !background)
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
        let session = URLSession(configuration: .default)
        defer { session.invalidateAndCancel() }
        let client = HubClient(session: session)
        let monitor = Task {
            var transfer = ModelTransfer()
            while !Task.isCancelled {
                let tasks = await session.allTasks
                let now = ContinuousClock.now
                var activeFiles: [String] = []
                for task in tasks where task is URLSessionDownloadTask {
                    let bytes = task.countOfBytesReceived
                    transfer.record(task: task.taskIdentifier, bytes: bytes, now: now)
                    let expected = task.countOfBytesExpectedToReceive
                    if expected > 0, let url = task.originalRequest?.url {
                        let path = url.path.components(separatedBy: "/\(revision)/").last ?? url.lastPathComponent
                        let fraction = min(1, Double(max(0, bytes)) / Double(expected))
                        activeFiles.append("\(path) · \(fraction.formatted(.percent.precision(.fractionLength(1))))")
                    }
                }
                await progress(transfer.status(at: now, activeFiles: activeFiles.sorted()))
                try await Task.sleep(for: .milliseconds(500))
            }
        }
        defer { monitor.cancel() }
        let directory = try await client.downloadSnapshot(
            of: repo, revision: revision,
            matching: ["*.json", "*.safetensors", "*.model", "*.txt", "*.jinja"],
            maxConcurrentDownloads: 2
        )
        monitor.cancel()
        _ = await monitor.result
        try Task.checkCancellation()
        await progress("Loading model…")
        let model: any SpeechGenerationModel & Sendable
        if voice == .phonon {
            model = try await PocketTTSModel.fromModelDirectory(directory)
        } else {
            model = try await Qwen3TTSModel.fromModelDirectory(directory)
        }
        try Task.checkCancellation()
        loaded = (voice, model)
        loadedInBackground = background
    }

    nonisolated func synthesize(_ text: String, background: Bool = false) async throws -> (samples: [Float], rate: Int) {
        try await Device.withDefaultDevice(background ? .cpu : .gpu) {
            try await self.generate(text)
        }
    }

    private func generate(_ text: String) async throws -> (samples: [Float], rate: Int) {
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
