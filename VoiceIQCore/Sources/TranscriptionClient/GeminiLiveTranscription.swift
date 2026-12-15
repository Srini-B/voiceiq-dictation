import Foundation

/// Live API verbatim replies are per utterance. Interim hypotheses may
/// disappear, so only finalized segments can end a hands-free recording.
struct GeminiLiveTurns {
    private var turns = FinalTurns()
    private var order = 0
    private var awaitingFinal = false
    private var lastSound = 0
    private static let frameSize = Int(16_000 * SpeechRange.trimFrameSeconds)
    private var frameEnergy = 0.0
    private var settledThrough: TimeInterval?
    private(set) var sent = 0
    var transcript: String { turns.transcript }

    enum StreamState { case sending, flushed, failed }
    private(set) var state = StreamState.sending

    mutating func flushed() {
        // Treat missing samples in the last 10 ms frame as silence.
        if sent % Self.frameSize != 0 { finishFrame() }
        if state == .sending { state = .flushed }
    }

    mutating func fail() { state = .failed }

    mutating func sentAudio(_ samples: ArraySlice<Int16>) {
        for sample in samples {
            let value = Double(sample)
            frameEnergy += value * value
            sent += 1
            if sent % Self.frameSize == 0 { finishFrame() }
        }
    }

    private mutating func finishFrame() {
        if (frameEnergy / Double(Self.frameSize)).squareRoot() >= SpeechRange.trimFloor {
            lastSound = sent
        }
        frameEnergy = 0
    }

    func draft() throws -> String {
        // Even ACTIVITY_START can arrive late. A previous turn's end cannot
        // vouch for speech sent beyond its audio offset.
        guard state == .flushed, !awaitingFinal, let settledThrough,
              settledThrough >= Double(lastSound) / 16_000 else { throw TranscriptionError.network("live_incomplete") }
        return transcript
    }

    mutating func receive(_ content: [String: Any], activity: String? = nil, offset: String? = nil,
                          phrase: StopPhrase?) -> VoiceStop? {
        if activity == "ACTIVITY_START" || content["interimInputTranscription"] != nil { awaitingFinal = true }
        if activity == "ACTIVITY_END", let offset, offset.hasSuffix("s"),
           let seconds = Double(offset.dropLast()), seconds.isFinite {
            settledThrough = seconds
        }
        guard let final = content["inputTranscription"] as? [String: Any],
              let text = final["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        awaitingFinal = false
        order += 1
        return turns.record(order: order, text: text, phrase: phrase)
    }
}

final class GeminiLiveTranscription: DictationStream, @unchecked Sendable {
    static let model = "gemini-transcribe-live-1"
    private let socket: URLSessionWebSocketTask
    private let audio: AsyncStream<[Int16]>.Continuation
    private let receiver: Task<Void, Error>
    private let state = State()

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var observer: (StopPhrase, @Sendable (VoiceStop) -> Void)?
        var turns = GeminiLiveTurns()
    }

    static func setup(languages: [String], vocabulary: [String]) throws -> String {
        let transcription: [String: Any] = ["languageCodes": languages, "mode": "VERBATIM",
                                            "customVocabulary": Array(vocabulary.prefix(GeminiConfig.vocabularyLimit))]
        let setup: [String: Any] = ["model": "models/" + model, "generationConfig": ["responseModalities": ["TEXT"]],
                                    "inputAudioTranscription": transcription]
        return String(decoding: try JSONSerialization.data(withJSONObject: ["setup": setup]), as: UTF8.self)
    }

    init(apiKey: String, languages: [String], vocabulary: [String]) {
        var request = URLRequest(url: URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!)
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        let session = URLSession(configuration: .ephemeral)
        let socket = session.webSocketTask(with: request)
        self.socket = socket
        let (samples, audio) = AsyncStream.makeStream(of: [Int16].self, bufferingPolicy: .bufferingOldest(512))
        self.audio = audio
        receiver = Task { [state] in
            defer {
                let (sent, text) = state.lock.withLock {
                    state.turns.fail()
                    return (state.turns.sent, state.turns.transcript)
                }
                audio.finish()
                session.invalidateAndCancel()
                let seconds = Double(sent) / 16_000
                if seconds > 0 {
                    UsageMeter.record(stage: .liveTranscribe, model: Self.model,
                                      usage: GeminiClient.usage(fromInteraction: [:], seconds: seconds, text: text))
                }
            }
            socket.resume()
            try await socket.send(.string(Self.setup(languages: languages, vocabulary: vocabulary)))
            guard try await Self.receive(socket)["setupComplete"] != nil else { throw TranscriptionError.network("live_setup") }
            let sender = Task {
                do {
                    var pending = [Int16]()
                    var minimum = RealtimeTranscription.minimumSamples
                    for await chunk in samples {
                        pending += chunk
                        guard pending.count >= minimum else { continue }
                        minimum = 1600
                        while pending.count >= minimum {
                            try await Self.send(pending.prefix(minimum), socket: socket, state: state)
                            pending.removeFirst(minimum)
                        }
                    }
                    try Task.checkCancellation()
                    if !pending.isEmpty { try await Self.send(pending[...], socket: socket, state: state) }
                    try await socket.send(.string(#"{"realtimeInput":{"audioStreamEnd":true}}"#))
                    state.lock.withLock { state.turns.flushed() }
                } catch {
                    state.lock.withLock { state.turns.fail() }
                    socket.cancel(with: .goingAway, reason: nil)
                }
            }
            defer { sender.cancel() }
            while true {
                let message = try await Self.receive(socket)
                if message["error"] != nil { throw TranscriptionError.network("live_error") }
                let content = message["serverContent"] as? [String: Any] ?? [:]
                let activity = message["voiceActivity"] as? [String: Any]
                let (stop, observer) = state.lock.withLock {
                    let observer = state.observer
                    let stop = state.turns.receive(content, activity: activity?["type"] as? String,
                                                   offset: activity?["audioOffset"] as? String, phrase: observer?.0)
                    return (stop, observer)
                }
                if let stop { observer?.1(stop) }
            }
        }
    }

    private static func receive(_ socket: URLSessionWebSocketTask) async throws -> [String: Any] {
        let data: Data
        switch try await socket.receive() {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: throw TranscriptionError.network("live_message")
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    private static func send(_ samples: ArraySlice<Int16>, socket: URLSessionWebSocketTask, state: State) async throws {
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString()
        try await socket.send(.string(#"{"realtimeInput":{"audio":{"mimeType":"audio/pcm;rate=16000","data":"\#(data)"}}}"#))
        state.lock.withLock { state.turns.sentAudio(samples) }
    }

    func observeStopPhrase(_ phrase: StopPhrase, _ body: @escaping @Sendable (VoiceStop) -> Void) {
        state.lock.withLock { state.observer = (phrase, body) }
    }

    func append(_ samples: [Int16]) {
        if case .dropped = audio.yield(samples) { cancel() }
    }

    func finish(timeout: TimeInterval) async throws -> String {
        defer { cancel() }
        audio.finish()
        // A pause can finalize the last turn before stop. Google sends no
        // further completion in that case. Drain in-flight finals instead.
        try await Task.sleep(for: .seconds(min(timeout, 0.45)))
        return try state.lock.withLock { try state.turns.draft() }
    }

    func cancel() {
        state.lock.withLock { state.turns.fail() }
        receiver.cancel()
        socket.cancel(with: .goingAway, reason: nil)
        audio.finish()
    }

    deinit { cancel() }
}
