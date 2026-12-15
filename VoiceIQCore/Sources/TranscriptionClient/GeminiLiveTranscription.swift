import Foundation

/// Live API verbatim replies are per utterance. Interim hypotheses may
/// disappear, so only finalized segments can end a hands-free recording.
struct GeminiLiveTurns {
    private var turns = FinalTurns()
    private var order = 0
    var transcript: String { turns.transcript }

    static func endsDraft(_ content: [String: Any], ending: Bool) -> Bool {
        ending && (content["generationComplete"] as? Bool == true || content["turnComplete"] as? Bool == true)
    }

    mutating func receive(_ content: [String: Any], phrase: StopPhrase?) -> VoiceStop? {
        guard let final = content["inputTranscription"] as? [String: Any],
              let text = final["text"] as? String else { return nil }
        order += 1
        return turns.record(order: order, text: text, phrase: phrase)
    }
}

final class GeminiLiveTranscription: DictationStream, @unchecked Sendable {
    static let model = "gemini-transcribe-live-1"
    private let socket: URLSessionWebSocketTask
    private let audio: AsyncStream<[Int16]>.Continuation
    private let result: Task<String, Error>
    private let state = State()

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var observer: (StopPhrase, @Sendable (VoiceStop) -> Void)?
        var ending = false
        var sent = 0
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
        result = Task { [state] in
            var turns = GeminiLiveTurns()
            defer {
                audio.finish()
                session.invalidateAndCancel()
                let seconds = Double(state.lock.withLock { state.sent }) / 16_000
                if seconds > 0 {
                    UsageMeter.record(stage: .liveTranscribe, model: Self.model,
                                      usage: GeminiClient.usage(fromInteraction: [:], seconds: seconds, text: turns.transcript))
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
                    state.lock.withLock { state.ending = true }
                    try await socket.send(.string(#"{"realtimeInput":{"audioStreamEnd":true}}"#))
                } catch {
                    socket.cancel(with: .goingAway, reason: nil)
                }
            }
            defer { sender.cancel() }
            while true {
                let message = try await Self.receive(socket)
                if message["error"] != nil { throw TranscriptionError.network("live_error") }
                guard let content = message["serverContent"] as? [String: Any] else { continue }
                let (observer, ending) = state.lock.withLock { (state.observer, state.ending) }
                if let stop = turns.receive(content, phrase: observer?.0) { observer?.1(stop) }
                if GeminiLiveTurns.endsDraft(content, ending: ending) { return turns.transcript }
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
        state.lock.withLock { state.sent += samples.count }
    }

    func observeStopPhrase(_ phrase: StopPhrase, _ body: @escaping @Sendable (VoiceStop) -> Void) {
        state.lock.withLock { state.observer = (phrase, body) }
    }

    func append(_ samples: [Int16]) {
        if case .dropped = audio.yield(samples) { cancel() }
    }

    func finish(timeout: TimeInterval) async throws -> String {
        audio.finish()
        return try await AssemblyAIClient.withDeadline(seconds: timeout) { [self] in
            try await withTaskCancellationHandler { try await result.value } onCancel: { cancel() }
        }
    }

    func cancel() {
        result.cancel()
        socket.cancel(with: .goingAway, reason: nil)
        audio.finish()
    }

    deinit { cancel() }
}
