import Foundation
import VoiceIQBridge

/// Models and hosts. The writing model can be pinned in Settings → Advanced.
public struct AssemblyAIConfig: Sendable, Equatable {
    /// LLM Gateway model that writes a dictation by the writing rules, and
    /// meeting notes and chat.
    public var writingModel: String

    public init(writingModel: String = AssemblyAIConfig.defaultWritingModel) {
        self.writingModel = writingModel
    }

    /// GPT-6 Luna: chosen 2026-11-28 on the dictation eval (activities/2026-11-28-assemblyai.md).
    public static let defaultWritingModel = "gpt-6-luna"
    /// Pre-recorded transcription: STT-3.7 for its 32 languages, Universal-2 for the rest.
    public static let transcribeModel = "assemblyai-stt-3-7"
    public static let fallbackModel = "universal-2"
    public static let realtimeModel = "assemblyai-stt-3-7-realtime"

    static let api = URL(string: "https://api.assemblyai.com")!
    static let gateway = URL(string: "https://llm-gateway.assemblyai.com")!
    static let streaming = URL(string: "wss://streaming.assemblyai.com/v3/ws")!
}

/// List prices, USD, from assemblyai.com/pricing (updated 2026-11-10, read 2026-11-28).
/// Speech is billed per hour of audio (pre-recorded) or of open session (streaming).
public enum AssemblyAIPrices {
    public static let realtimePerHour = 0.30
    public static let stt37PerHour = 0.21
    public static let universal2PerHour = 0.15
    public static let diarizationPerHour = 0.02
}

/// The AssemblyAI API: pre-recorded transcription, the LLM Gateway, and key
/// checks. Realtime dictation streams through `RealtimeTranscription`.
public actor AssemblyAIClient {
    private let apiKey: @Sendable () -> String?

    public init(apiKey: @escaping @Sendable () -> String?) {
        self.apiKey = apiKey
    }

    // MARK: - LLM Gateway

    /// Writes a dictation: `prompt` carries the writing rules and the
    /// transcript, and the model answers `{"text": ...}`, opening the text
    /// with the line breaks that ask for a new line or paragraph. Returns
    /// the text without them, or "" when the transcript held no speech, and
    /// the start they ask for relative to the text before the cursor.
    public func write(prompt: String, model: String, deadline: TimeInterval) async throws -> (text: String, start: LineStart) {
        let reply = try await complete(
            messages: [["role": "user", "content": prompt]], model: model,
            schema: ("dictation", PromptV1.dictationSchema), deadline: deadline, stage: .cleanup)
        guard let (text, start) = PromptV1.dictationAnswer(fromJSON: reply) else {
            Log.transcription.warning("dictation reply was not the JSON answer")
            throw TranscriptionError.network("malformed_answer")
        }
        if text.contains(PromptV1.noSpeechToken) { return ("", .sameLine) }
        // A blank answer without the no-speech token is a writer failure, not
        // silence: the transcript goes in tidied instead.
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranscriptionError.network("blank_answer")
        }
        return (text, start)
    }

    /// A conversation: `system`, then alternating user and assistant turns,
    /// ending on the user's. For meeting chat.
    public func chat(
        system: String, turns: [(user: String, model: String)], question: String,
        model: String, deadline: TimeInterval, stage: UsageStage
    ) async throws -> String {
        let history: [[String: Any]] = turns.flatMap { turn in
            [["role": "user", "content": turn.user], ["role": "assistant", "content": turn.model]]
        }
        let messages = [["role": "system", "content": system]] + history + [["role": "user", "content": question]]
        return try await complete(messages: messages, model: model, deadline: deadline, stage: stage)
    }

    /// One chat completion. `schema` asks for structured output under that name.
    func complete(
        messages: [[String: Any]], model: String, schema: (name: String, schema: [String: Any])? = nil,
        deadline: TimeInterval, stage: UsageStage
    ) async throws -> String {
        // Reasoning counts against max_tokens; notes at effort medium reason for
        // thousands of tokens before the JSON.
        var body: [String: Any] = ["model": model, "messages": messages,
                                   "max_tokens": stage == .meetingSummary ? 32_000 : 8_000]
        if let schema {
            body["response_format"] = ["type": "json_schema",
                                       "json_schema": ["name": schema.name, "strict": true, "schema": schema.schema]]
        }
        if let effort = Self.reasoningEffort(model: model, stage: stage) { body["reasoning_effort"] = effort }
        let data = try await send(
            url: AssemblyAIConfig.gateway.appendingPathComponent("v1/chat/completions"),
            body: try JSONSerialization.data(withJSONObject: body), deadline: deadline,
            modelLabel: model, stage: stage)
        if let usage = TokenUsage.fromChatCompletion(data) {
            UsageMeter.record(stage: stage, model: Self.label(model), usage: usage)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (json["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any] else {
            throw TranscriptionError.network("unparseable_response")
        }
        if choice["finish_reason"] as? String == "content_filter" { throw TranscriptionError.safetyBlocked }
        // A reply cut off at max_tokens is cut off again when asked again.
        if choice["finish_reason"] as? String == "length" { throw TranscriptionError.network("output_truncated") }
        return message["content"] as? String ?? ""
    }

    /// No reasoning for the writers that support switching it off: the
    /// writing rules need none, and reasoning is billed as output. Meeting
    /// notes reason: they name far-side voices from who answers whom and
    /// assign owners, once per meeting, in the background.
    /// MEASURED 2026-11-28, 9 meetings on the LLM Gateway: GPT-6 Luna at
    /// effort none left the echo meetings' voices unnamed in some runs
    /// (pooled M1 89.3 and 81.5); low and medium named every voice (98.9).
    /// Judged notes (M5) were 86.1 at none, 85.3 at low and 91.9 at medium,
    /// the only one with every meeting at 85 or more; medium costs about
    /// $0.003 and 40 s a meeting.
    static func reasoningEffort(model: String, stage: UsageStage) -> String? {
        if model.hasPrefix("gpt-6") { return stage == .meetingSummary ? "medium" : "none" }
        if model.hasPrefix("gemini-3") { return "low" }
        return nil
    }

    /// Usage rows name the host, so the Cost pane books them to AssemblyAI.
    static func label(_ model: String) -> String { "assemblyai/\(model)" }

    // MARK: - Pre-recorded transcription

    public struct TranscriptRequest: Sendable {
        public var speechModels: [String]
        public var languageCode: String?
        public var speakerLabels: Bool

        public init(speechModels: [String] = [AssemblyAIConfig.transcribeModel, AssemblyAIConfig.fallbackModel],
                    languageCode: String? = nil, speakerLabels: Bool = false) {
            self.speechModels = speechModels
            self.languageCode = languageCode
            self.speakerLabels = speakerLabels
        }

        var body: [String: Any] {
            var body: [String: Any] = ["speech_models": speechModels]
            if let languageCode { body["language_code"] = languageCode } else { body["language_detection"] = true }
            if speakerLabels { body["speaker_labels"] = true }
            return body
        }

        /// USD an hour of audio costs on `model`, the one the service used,
        /// with these options.
        func pricePerHour(model: String) -> Double {
            var rate = model.hasPrefix("universal")
                ? AssemblyAIPrices.universal2PerHour : AssemblyAIPrices.stt37PerHour
            if speakerLabels { rate += AssemblyAIPrices.diarizationPerHour }
            return rate
        }
    }

    public struct Transcript: Sendable, Equatable {
        public struct Word: Sendable, Equatable {
            public var text: String
            public var start: Double
            public var end: Double
            /// The speaker's label ("A") or, with Speaker Identification, name.
            public var speaker: String?
        }
        public var text: String
        public var words: [Word]
        public var model: String
        public var audioSeconds: Double
    }

    /// Uploads the audio, starts a transcript and polls it to completion.
    public func transcribe(audio: Data, request: TranscriptRequest, deadline: TimeInterval,
                           stage: UsageStage) async throws -> Transcript {
        try await transcribe(audio: audio, streamed: nil, request: request, deadline: deadline, stage: stage)
    }

    /// A transcript of a dictation uploaded while it was recorded, polled to
    /// completion. When that upload hasn't answered `flacAfter` seconds after
    /// key-up (normally it does within 0.45 s), or fails, `flac` (the
    /// recording, trimmed) is uploaded too, and the job starts on whichever
    /// upload answers first.
    func transcribe(streamed: RecordingUpload, flac: @escaping @Sendable () throws -> Data, request: TranscriptRequest,
                    deadline: TimeInterval, stage: UsageStage) async throws -> Transcript {
        try await transcribe(audio: nil, streamed: (streamed, flac), request: request, deadline: deadline, stage: stage)
    }

    /// How long after key-up a streamed upload may take before the FLAC goes
    /// up too. On the Mac mini (2026-12-08) it answered within 0.35–0.44 s
    /// in 24 of 26 dictations; in the other two it stalled for 6.5 s and
    /// 10 s, while the warm connection's next call took 0.4 s.
    static let flacAfter: TimeInterval = 1

    /// The first `upload_url` of two uploads: `streamed`, then `flac` once
    /// `streamed` fails or `after` seconds pass without its answer. Throws
    /// only when both failed, with `flac`'s error: it comes from `send`, so
    /// it's the mapped `TranscriptionError` callers retry or queue on.
    static func firstUploadURL(streamed: @escaping @Sendable () async throws -> String,
                               flac: @escaping @Sendable () async throws -> String,
                               after: TimeInterval) async throws -> String {
        enum Leg: Sendable { case streamed(Result<String, Error>), waited, flac(Result<String, Error>) }
        try Task.checkCancellation()
        return try await withThrowingTaskGroup(of: Leg.self) { group in
            group.addTask {
                do { return .streamed(.success(try await streamed())) } catch { return .streamed(.failure(error)) }
            }
            group.addTask {
                if after.isFinite, after > 0 { try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000)) }
                return .waited
            }
            var flacStarted = false
            var streamedError: Error?
            var flacError: Error?
            while let leg = try await group.next() {
                try Task.checkCancellation()
                switch leg {
                case .streamed(.success(let url)), .flac(.success(let url)):
                    group.cancelAll()
                    return url
                case .waited:
                    break
                // When the other one failed already there's no upload.
                case .streamed(.failure(let error)):
                    if let flacError { throw flacError is CancellationError ? error : flacError }
                    streamedError = error
                case .flac(.failure(let error)):
                    if let streamedError { throw error is CancellationError ? streamedError : error }
                    flacError = error
                }
                if !flacStarted {
                    flacStarted = true
                    group.addTask {
                        do { return .flac(.success(try await flac())) } catch { return .flac(.failure(error)) }
                    }
                }
            }
            try Task.checkCancellation()
            throw flacError ?? streamedError ?? TranscriptionError.network("upload")
        }
    }

    private func transcribe(audio: Data?, streamed: (upload: RecordingUpload, flac: @Sendable () throws -> Data)?,
                            request: TranscriptRequest, deadline: TimeInterval,
                            stage: UsageStage) async throws -> Transcript {
        let started = Date()
        let remaining: @Sendable () throws -> TimeInterval = {
            let left = deadline - Date().timeIntervalSince(started)
            guard left > 0 else { throw TranscriptionError.timeout }
            return left
        }
        let model = request.speechModels.first ?? AssemblyAIConfig.transcribeModel
        // A dictation's upload, job and polls share one connection, opened at
        // key-down when it can be (`warmUpTranscriber`): a handshake from India
        // takes about half a second, and the polls come under a second apart.
        // Other jobs give each call its own (AssemblyAIClient+Transport).
        let dictation = stage == .transcribe
        let session = dictation ? takeWarm(.transcriber) ?? Self.makeSession() : nil
        defer { session?.finishTasksAndInvalidate() }
        let upload: @Sendable (Data) async throws -> String = { [self] audio in
            let answer = try await send(url: AssemblyAIConfig.api.appendingPathComponent("v2/upload"), body: audio,
                                        contentType: "application/octet-stream", deadline: try remaining(),
                                        modelLabel: model, stage: stage, session: session)
            guard let url = (try? JSONSerialization.jsonObject(with: answer) as? [String: Any])?["upload_url"] as? String
            else { throw TranscriptionError.network("upload_unparseable") }
            return url
        }
        let uploadURL: String
        if let streamed {
            uploadURL = try await Self.firstUploadURL(
                streamed: { try await streamed.upload.finish() },
                flac: {
                    Log.transcription.notice("streamed upload not in after \(Self.flacAfter, privacy: .public)s or failed: uploading the recording too")
                    try Task.checkCancellation()
                    let audio = try streamed.flac()
                    try Task.checkCancellation()
                    return try await upload(audio)
                },
                after: Self.flacAfter)
        } else if let audio {
            uploadURL = try await upload(audio)
        } else {
            throw TranscriptionError.network("no_audio")
        }
        var body = request.body
        body["audio_url"] = uploadURL
        let created = try await send(url: AssemblyAIConfig.api.appendingPathComponent("v2/transcript"),
                                     body: try JSONSerialization.data(withJSONObject: body), deadline: try remaining(),
                                     modelLabel: model, stage: stage, session: session)
        guard let id = (try? JSONSerialization.jsonObject(with: created) as? [String: Any])?["id"] as? String
        else { throw TranscriptionError.network("transcript_unparseable") }
        // The ID AssemblyAI's support looks a transcript up by.
        Log.transcription.notice("pre-recorded: transcript \(id, privacy: .public) (\(model, privacy: .public))")
        // A 5-minute file completes in about 9 s at p50 (AssemblyAI's planning
        // figure). A dictation's short clip completes 1.3–1.8 s after the job
        // starts, whatever its length up to 30 s, and someone waits on it: its
        // polls start at 0.9 s and come 0.1 s apart (plus a round trip) for
        // 4 s, then further apart (measured 2026-12-07,
        // activities/2026-12-07-dictation-speed.md). A failed or throttled
        // poll ends the quick polls.
        let jobStarted = Date()
        var wait: UInt64 = dictation ? 900_000_000 : 700_000_000
        var quick = dictation
        var offline = false
        // Polls that ran out of time offline are offline, so the recording queues for the reconnect.
        func timeLeft() throws -> TimeInterval {
            do { return try remaining() } catch { throw offline ? TranscriptionError.offline : error }
        }
        while true {
            // No poll could follow a sleep that long: give up now, as offline
            // or as a timeout, rather than idle to the deadline.
            let left = try timeLeft()
            if Double(wait) / 1_000_000_000 + 0.25 >= left { throw offline ? TranscriptionError.offline : TranscriptionError.timeout }
            try await Task.sleep(nanoseconds: wait)
            if !dictation {
                wait = min(wait * 3 / 2, 3_000_000_000)
            } else if quick, Date().timeIntervalSince(jobStarted) < 4 {
                wait = 100_000_000
            } else {
                wait = min(max(wait, 250_000_000) * 5 / 4, 1_000_000_000)
            }
            let data: Data
            let pollDeadline = min(30, try timeLeft())
            do {
                data = try await send(url: AssemblyAIConfig.api.appendingPathComponent("v2/transcript/\(id)"), body: nil,
                                      deadline: pollDeadline, modelLabel: model, stage: stage, session: session)
                offline = false
            } catch TranscriptionError.rateLimitedTransient(let retryAfter) {
                // The job is uploaded and billed; a throttled poll waits as
                // long as the server asks (up to 30 s) and asks again.
                quick = false
                wait = max(wait, UInt64(min(max(retryAfter ?? 1, 0), 30) * 1_000_000_000))
                offline = false
                continue
            } catch TranscriptionError.offline {
                offline = true
                quick = false
                wait = max(wait, 250_000_000)
                continue
            } catch TranscriptionError.network(let detail) {
                // A failed poll asks again rather than sending the audio a second
                // time. Only an HTTP answer shows the network is back; a URLError
                // (DNS, connect, TLS) arrives as its number and shows nothing.
                if Int(detail) == nil, detail != "non-http" { offline = false }
                quick = false
                wait = max(wait, 250_000_000)
                continue
            } catch TranscriptionError.timeout {
                // No answer is no news: a stall while offline stays offline.
                quick = false
                wait = max(wait, 250_000_000)
                continue
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            switch json["status"] as? String {
            case "completed":
                let transcript = Self.transcript(from: json, model: model)
                UsageMeter.record(stage: stage, model: Self.label(transcript.model), usage: TokenUsage(
                    reportedCostUSD: transcript.audioSeconds / 3600 * request.pricePerHour(model: transcript.model),
                    audioSeconds: transcript.audioSeconds))
                return transcript
            case "error":
                let message = json["error"] as? String ?? "transcript_error"
                Log.transcription.error("AssemblyAI transcript failed: \(message, privacy: .private)")
                // Audio the service could not read fails the same way again;
                // a server error is worth another job.
                let lowered = message.lowercased()
                if lowered.contains("no spoken audio") { throw TranscriptionError.emptyTranscript }
                if lowered.contains("server error") { throw TranscriptionError.network("transcript_server_error") }
                throw TranscriptionError.badRequest(message)
            default:
                continue
            }
        }
    }

    static func transcript(from json: [String: Any], model: String) -> Transcript {
        let words = (json["words"] as? [[String: Any]] ?? []).compactMap { word -> Transcript.Word? in
            guard let text = word["text"] as? String, let start = word["start"] as? Double,
                  let end = word["end"] as? Double else { return nil }
            return Transcript.Word(text: text, start: start / 1000, end: end / 1000, speaker: word["speaker"] as? String)
        }
        return Transcript(text: json["text"] as? String ?? "", words: words,
                          model: json["speech_model_used"] as? String ?? json["speech_model"] as? String ?? model,
                          audioSeconds: json["audio_duration"] as? Double ?? (words.last?.end ?? 0))
    }

    // MARK: - Warm connections

    /// Where a dictation sends after key-up: its recording to the speech API,
    /// then its transcript to the writer on the LLM Gateway.
    enum WarmSlot { case transcriber, writer }

    /// The sessions `warmUp` connected for this dictation, and when each last
    /// sent on its connection.
    private var warm: [WarmSlot: (session: URLSession, warmedAt: Date)] = [:]

    /// The longest a warm connection may idle before it is used. The
    /// gateway (an AWS load balancer) still answered on a connection idle
    /// 130 s (measured 3 Dec 2026), but the 2026-10-02 resets came after 72 s
    /// and 134 s idle, and a NAT or network change can drop a quiet
    /// connection without a word. A dictation held longer reconnects at key-up.
    static let warmWriterMaxIdle: TimeInterval = 45

    /// Connects to the LLM Gateway so the dictation's writer doesn't wait for
    /// a TCP + TLS handshake (#276). Called at key-down, and again at key-up,
    /// which reuses the connection when it is still open and otherwise
    /// reconnects while the transcript is finalized. Sends a GET without the
    /// key, which the gateway refuses with 405 before any model: nothing of
    /// the dictation leaves early and nothing counts against the account.
    /// Returns once the gateway answered; the writer can take the session
    /// meanwhile, since the actor runs other calls while this one waits.
    public func warmUpWriter(url: URL? = nil) async {
        await warmUp(.writer, url: url ?? AssemblyAIConfig.gateway.appendingPathComponent("v1/chat/completions"))
    }

    /// Connects to the speech API at key-down, so the recording's upload at
    /// key-up doesn't wait for a handshake (about half a second from India).
    /// A GET of the upload path without the key, which the API refuses.
    public func warmUpTranscriber(url: URL? = nil) async {
        await warmUp(.transcriber, url: url ?? AssemblyAIConfig.api.appendingPathComponent("v2/upload"))
    }

    private func warmUp(_ slot: WarmSlot, url: URL) async {
        guard apiKey() != nil else { return }
        if let held = warm[slot], Date().timeIntervalSince(held.warmedAt) > Self.warmWriterMaxIdle {
            held.session.invalidateAndCancel()
            warm[slot] = nil
        }
        let session = warm[slot]?.session ?? Self.makeSession()
        warm[slot] = (session, Date())
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData // a cached refusal would open no connection
        _ = try? await session.data(for: request)
    }

    /// The warm session, once: a hedged second attempt gets a connection of
    /// its own. The taker invalidates it when done.
    private func takeWarm(_ slot: WarmSlot) -> URLSession? {
        defer { warm[slot] = nil }
        guard let held = warm[slot] else { return nil }
        guard Date().timeIntervalSince(held.warmedAt) <= Self.warmWriterMaxIdle else {
            held.session.invalidateAndCancel()
            return nil
        }
        return held.session
    }

    // MARK: - Key check

    /// Why a key check failed, because "false" is not enough to act on.
    /// Onboarding lets someone past a check it could not perform, and
    /// hard-blocks a key the server rejected.
    public enum KeyCheck: Equatable, Sendable {
        case valid
        /// The server answered, and the answer was no. Never advance on this.
        case rejected(String?)
        /// We never got an answer. Not the key's fault — let them continue.
        case unreachable
    }

    public func validateKey() async -> KeyCheck {
        var request = URLRequest(url: AssemblyAIConfig.api.appendingPathComponent("v2/transcript")
            .appending(queryItems: [URLQueryItem(name: "limit", value: "1")]))
        request.timeoutInterval = 10
        applyAuth(&request)
        let session = Self.makeSession()
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return .unreachable }
        return Self.keyCheck(status: http.statusCode, body: data)
    }

    /// Only the statuses that mean "this key is wrong" reject it; anything
    /// else (a moved endpoint's 404 or 410, a captive portal's 451, a proxy's
    /// 407, a 429 or 5xx) says nothing about the key, so onboarding goes on.
    /// The same split as AssemblyAI's Blurt (`APIKeyValidator`, MIT).
    static func keyCheck(status: Int, body: Data) -> KeyCheck {
        switch status {
        case 200: .valid
        case 400, 401, 403, 422: .rejected(errorMessage(from: body))
        default: .unreachable
        }
    }

    // MARK: - Transport

    /// Shared transport for every AssemblyAI call: auth, the true wall-clock
    /// deadline, and the HTTP status → TranscriptionError mapping. A GET
    /// when `body` is nil. `session`, kept open by the caller, carries the
    /// request; otherwise it gets a connection of its own.
    func send(url: URL, body: Data?, contentType: String = "application/json", deadline: TimeInterval,
              modelLabel: String, stage: UsageStage, session: URLSession? = nil,
              isRetryAfter429: Bool = false) async throws -> Data {
        // No key, no upload: the server would only refuse it.
        guard apiKey() != nil else { throw TranscriptionError.auth }
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        if let body {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        request.timeoutInterval = deadline
        applyAuth(&request)

        let data: Data
        let response: URLResponse
        let warmWriter = stage == .cleanup ? takeWarm(.writer) : nil
        defer { warmWriter?.finishTasksAndInvalidate() }
        do {
            (data, response) = try await Self.perform(request, deadline: deadline, stage: stage, modelLabel: modelLabel,
                                                      warm: warmWriter ?? session)
        } catch is DeadlineExceeded {
            throw TranscriptionError.timeout
        } catch let error as URLError {
            throw Self.error(for: error)
        }
        guard let http = response as? HTTPURLResponse else { throw TranscriptionError.network("non-http") }
        let status = http.statusCode
        switch status {
        case 200...299:
            return data
        case 401:
            throw TranscriptionError.auth
        case 402:
            throw TranscriptionError.noBalance
        case 429:
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            // One wait, inside the caller's deadline.
            if !isRetryAfter429, let delay = retryAfter, delay <= 8, delay + 1 < deadline {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                try Task.checkCancellation()
                return try await send(url: url, body: body, contentType: contentType, deadline: deadline - delay,
                                      modelLabel: modelLabel, stage: stage, session: session, isRetryAfter429: true)
            }
            throw TranscriptionError.rateLimitedTransient(retryAfter: retryAfter)
        case 400, 403, 404:
            let message = Self.errorMessage(from: data) ?? "http_\(status)"
            Log.transcription.error("AssemblyAI: \(status) on \(url.path, privacy: .public) (\(modelLabel, privacy: .public)) — \(message, privacy: .private)")
            // An account without a gateway balance gets 400 "does not have
            // access to this LLM Gateway model" (measured 2026-11-28).
            if Self.isNoBalance(message) { throw TranscriptionError.noBalance }
            if status == 400 { throw TranscriptionError.badRequest(message) }
            // The gateway answers a bad key with 403 "Authentication error".
            if status == 403, message.lowercased().contains("authentication") { throw TranscriptionError.auth }
            throw TranscriptionError.modelUnavailable(model: modelLabel, detail: message)
        case 500...599:
            throw TranscriptionError.network("http_\(status)")
        default:
            throw TranscriptionError.network(Self.errorMessage(from: data) ?? "http_\(status)")
        }
    }

    /// What a transport failure means to the callers.
    static func error(for error: URLError) -> Error {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return TranscriptionError.offline
        case .timedOut:
            return TranscriptionError.timeout
        case .cancelled:
            // The caller was cancelled (Esc): no failure to retry or report.
            return CancellationError()
        default:
            return TranscriptionError.network(error.code.rawValue.description)
        }
    }

    static func isNoBalance(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return lowered.contains("does not have access to this llm gateway")
            || lowered.contains("insufficient funds") || lowered.contains("insufficient balance")
            || lowered.contains("insufficient credit")
            // The speech API's 400 once the credit is spent (common errors guide).
            || lowered.contains("balance is negative")
    }

    struct DeadlineExceeded: Error {}

    /// Races an operation against a hard wall-clock deadline.
    static func withDeadline<T: Sendable>(seconds: TimeInterval, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        // A deadline already gone (or NaN) would trap converting to nanoseconds.
        guard seconds > 0 else { throw DeadlineExceeded() }
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw DeadlineExceeded()
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }

    func applyAuth(_ request: inout URLRequest) {
        if let key = apiKey() { request.setValue(key, forHTTPHeaderField: "Authorization") }
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
    }

    /// "VoiceiQ/0.8.0 (macOS 27.0)", with "; dev" on a debug build: lets
    /// AssemblyAI tie an error or a slowdown to a release. URLSession's
    /// default names only the opaque build counter. Nothing per install.
    static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
        let platform = "iOS"
        #else
        let platform = "macOS"
        #endif
        #if DEBUG
        let channel = "; dev"
        #else
        let channel = ""
        #endif
        return "VoiceiQ/\(version) (\(platform) \(os.majorVersion).\(os.minorVersion)\(channel))"
    }()

    /// The message of an error body: `{"error": "..."}` on the speech API,
    /// `{"message": ..., "metadata": {"errors": [...]}}` on the gateway.
    static func errorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let errors = (json["metadata"] as? [String: Any])?["errors"] as? [String], let first = errors.first {
            return first
        }
        if let error = json["error"] as? String { return error }
        if let error = (json["error"] as? [String: Any])?["message"] as? String { return error }
        return json["message"] as? String
    }
}
