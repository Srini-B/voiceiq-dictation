import CTinyASR
import Foundation
import os

/// TinyASR commits full-context turns at pauses. Never stop on a partial.
final class TinyASRStream: DictationStream, @unchecked Sendable {
    private struct Event: Decodable {
        let type: String
        let words: [TinyASR.Word]?
        let open: [TinyASR.Word]?
        let tail: [TinyASR.Word]?
    }

    // Only the serial worker touches the decoder, session and transcript.
    private let queue = DispatchQueue(label: "VoiceiQ.TinyASR", qos: .userInitiated)
    private let heard = OSAllocatedUnfairLock(initialState: false)
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private var decoder: TinyASR?
    private var session: OpaquePointer?
    private var words = [TinyASR.Word]()
    private var stop: (StopPhrase, @Sendable (VoiceStop) -> Void)?
    private var router: TinyASR.Router?
    private var sessionStart = 0
    private let choice: TinyASRChoice

    init(choice: TinyASRChoice) { self.choice = choice }
    deinit { tinyasr_session_free(session) }

    var heardSpeech: Bool { heard.withLock { $0 } }
    func observeStopPhrase(_ phrase: StopPhrase, _ body: @escaping @Sendable (VoiceStop) -> Void) {
        queue.async { self.stop = (phrase, body) }
    }

    func append(_ samples: [Int16]) {
        queue.async { [self] in
            guard !cancelled.withLock({ $0 }) else { return }
            do {
                if router == nil { router = try TinyASR.Router(choice: choice, live: true) }
                try router?.append(samples.map { Float($0) / 32768 }, output: push)
            } catch { cancel() }
        }
    }

    private func push(_ pack: TinyASRPack, _ code: String, _ samples: [Float], _: Int) throws {
        try checkCancellation()
        if decoder?.language != code {
            if let previous = session {
                try consume(tinyasr_session_finish(previous))
                tinyasr_session_free(previous)
                session = nil
                sessionStart = words.count
            }
            if decoder?.packName != pack.name {
                decoder = nil
                decoder = try TinyASR(pack: pack, language: code)
            }
            guard let model = decoder else { throw TinyASR.unavailable }
            model.language = code
            try checkCancellation()
            session = tinyasr_session_new(model.models, model.language, nil, 4, 0, nil, 0)
            guard session != nil else { throw TinyASR.unavailable }
            tinyasr_session_set_context(session, DictionaryStore().sanitizedVocabulary().joined(separator: ", "), nil, nil, 0)
        }
        try consume(tinyasr_session_push(session, samples, samples.count))
    }

    private func consume(_ json: UnsafePointer<CChar>?) throws {
        try checkCancellation()
        guard let json else { throw TinyASR.unavailable }
        for event in try JSONDecoder().decode([Event].self, from: Data(String(cString: json).utf8)) {
            // TinyPar only revises the current language's session.
            if event.type == "replace" { words.replaceSubrange(sessionStart..., with: event.words ?? []) }
            if event.type == "commit" {
                let turn = event.words ?? []
                if let (phrase, notify) = stop, let prefix = phrase.removingSuffix(from: TinyASR.text(turn)) {
                    stop = nil
                    let body = [TinyASR.text(words), prefix].filter { !$0.isEmpty }.joined(separator: " ")
                    notify(VoiceStop(phrase: phrase, body: body))
                }
                words += turn
            }
            if !words.isEmpty || event.open?.isEmpty == false || event.tail?.isEmpty == false {
                heard.withLock { $0 = true }
            }
        }
    }

    func finish(timeout: TimeInterval) async throws -> String { try await result().text }

    func result() async throws -> (text: String, language: String) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    defer { close() }
                    do {
                        try checkCancellation()
                        try router?.append([], finish: true, output: push)
                        try checkCancellation()
                        guard let language = router?.language, let session else { throw TranscriptionError.emptyTranscript }
                        try consume(tinyasr_session_finish(session))
                        continuation.resume(returning: (TinyASR.text(words), language))
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: {
            self.cancel()
        }
    }

    private func checkCancellation() throws {
        if cancelled.withLock({ $0 }) { throw CancellationError() }
    }

    func cancel() {
        cancelled.withLock { $0 = true }
        queue.async { self.close() }
    }

    private func close() {
        tinyasr_session_free(session)
        session = nil
        decoder = nil
    }
}
