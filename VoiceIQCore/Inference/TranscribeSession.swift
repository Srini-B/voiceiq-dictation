#if os(macOS)
import CTranscribe
import Foundation
import os
import VoiceIQSpeech

/// Cohere Transcribe 2 and 2 Nano on the Mac, through transcribe.cpp from
/// Handy's Q8_0 GGUFs. The weights are memory-mapped and run on Metal; long
/// audio is cut at pauses into pieces of at most 35 s by transcribe.cpp.
actor TranscribeSession: LocalSpeechSession {
    private let model: LocalSpeechModel
    private let audioURL: URL
    private let options: LocalSpeechOptions
    private var loading: Task<TranscribeEngine, Error>?
    private var recognition: Task<LocalSpeechOutput?, Error>?
    private var engine: TranscribeEngine?
    private var stopped = false

    init(model: LocalSpeechModel, audioURL: URL, options: LocalSpeechOptions) {
        self.model = model
        self.audioURL = audioURL
        self.options = options
    }

    func load(from directory: URL) async -> Bool {
        guard !stopped else { return false }
        let started = Date()
        let path = directory.appendingPathComponent(model.ggufFileName).path
        // Cancelled by `stop`: skip the load, or drop a finished one here so
        // nothing keeps the mapped file open after `stop` returns.
        let task = Task.detached(priority: .userInitiated) { () throws -> TranscribeEngine in
            try Task.checkCancellation()
            let engine = try TranscribeEngine(path: path)
            try Task.checkCancellation()
            return engine
        }
        loading = task
        do {
            let loaded = try await task.value
            loading = nil
            guard !stopped else { return false }
            engine = loaded
            Log.transcription.notice("\(self.model.displayName, privacy: .public) cold load complete in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s, backend=\(loaded.backend, privacy: .public)")
            return true
        } catch {
            loading = nil
            Log.transcription.notice("\(self.model.displayName, privacy: .public) load failed; using cloud: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func transcribe(framesWritten: Int64) async -> LocalSpeechOutput? {
        guard !stopped, let engine, framesWritten > 0 else { return nil }
        let audioURL = audioURL
        let options = options
        // The picker offers only Cohere's languages; a code it lacks falls
        // back to detection rather than to a wrong language.
        let code = String(options.language.prefix(2))
        let language = options.language != LocalSpeechLanguage.detect.code && model.languages.contains { $0.cohereCode == code } ? code : nil
        let task = Task.detached(priority: .userInitiated) { () throws -> LocalSpeechOutput? in
            // Verbatim, as on iOS: the writing step or the tidy-up decides
            // what to drop. Five-minute pieces bound memory; a word spoken
            // across a piece boundary may be split.
            var texts: [String] = []
            try await SpeechAudio.forEachPiece(audioURL, frames: framesWritten) { samples in
                try Task.checkCancellation()
                texts.append(try engine.run(samples, language: language))
            }
            try Task.checkCancellation()
            let pieces = texts.filter { !$0.isEmpty }
            // Detect names no language, so the pieces' own decides how they join.
            let written = language ?? LocalSpeechLanguage.detected(in: pieces.joined(separator: " "))
            let separator = written == "zh" || written == "ja" ? "" : " "
            return EnglishText.output(pieces.joined(separator: separator), options: options)
        }
        recognition = task
        let started = Date()
        do {
            let output = try await task.value
            recognition = nil
            guard !stopped, let output else { return nil }
            Log.transcription.notice("\(self.model.displayName, privacy: .public) complete: \(framesWritten) frames, \(output.original.count) characters in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")
            return output
        } catch {
            recognition = nil
            Log.transcription.notice("\(self.model.displayName, privacy: .public) failed; using saved-audio cloud transcription: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Aborts a run at its next decode step and joins in-flight work before
    /// deletion can remove the model file, which is memory-mapped.
    func stop() async {
        stopped = true
        engine?.abort()
        let loading = loading
        let recognition = recognition
        loading?.cancel()
        recognition?.cancel()
        _ = await loading?.result
        _ = await recognition?.result
        self.loading = nil
        self.recognition = nil
        engine = nil
        Log.transcription.notice("\(self.model.displayName, privacy: .public) released; no warm model retained")
    }
}

struct TranscribeError: LocalizedError {
    let call: String
    let status: transcribe_status

    var errorDescription: String? {
        "\(call): \(String(cString: transcribe_status_string(Int32(status.rawValue))))"
    }
}

/// One loaded model and its session. A session runs one call at a time; the
/// session actor never overlaps runs. The abort flag is read by
/// transcribe.cpp between decode steps, from the running thread.
final class TranscribeEngine: @unchecked Sendable {
    private let model: OpaquePointer
    private let session: OpaquePointer
    private let aborted = OSAllocatedUnfairLock(initialState: false)
    let backend: String

    init(path: String) throws {
        var model: OpaquePointer?
        let loadStatus = transcribe_model_load_file(path, nil, &model)
        guard loadStatus == TRANSCRIBE_OK, let model else { throw TranscribeError(call: "load", status: loadStatus) }
        var session: OpaquePointer?
        let sessionStatus = transcribe_session_init(model, nil, &session)
        guard sessionStatus == TRANSCRIBE_OK, let session else {
            transcribe_model_free(model)
            throw TranscribeError(call: "session", status: sessionStatus)
        }
        self.model = model
        self.session = session
        backend = transcribe_model_backend(model).map { String(cString: $0) } ?? "unknown"
        transcribe_set_abort_callback(session, { userData in
            Unmanaged<TranscribeEngine>.fromOpaque(userData!).takeUnretainedValue().aborted.withLock { $0 }
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit {
        transcribe_session_free(session)
        transcribe_model_free(model)
    }

    func abort() {
        aborted.withLock { $0 = true }
    }

    /// Transcribes 16 kHz mono samples, verbatim, in `language` (a two-letter
    /// code), or detects the language when nil. A piece whose decode hits
    /// the 512-token cap is a loop, not a transcript, so it fails.
    func run(_ samples: [Float], language: String?) throws -> String {
        var params = transcribe_run_params()
        transcribe_run_params_init(&params)
        params.timestamps = TRANSCRIBE_TIMESTAMPS_NONE
        params.transcript_style = TRANSCRIBE_TRANSCRIPT_STYLE_VERBATIM
        let status = samples.withUnsafeBufferPointer { pcm in
            withOptionalCString(language) { code in
                params.language = code
                return transcribe_run(session, pcm.baseAddress, Int32(pcm.count), &params)
            }
        }
        guard status == TRANSCRIBE_OK else { throw TranscribeError(call: "run", status: status) }
        return transcribe_full_text(session).map { String(cString: $0) }?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

private func withOptionalCString<T>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
    guard let string else { return body(nil) }
    return string.withCString(body)
}
#endif
