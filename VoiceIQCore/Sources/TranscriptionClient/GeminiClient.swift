import Foundation
import VoiceIQBridge

/// Models and limits of the Gemini provider. The writing model can be pinned
/// in Settings › Advanced.
public struct GeminiConfig: Sendable, Equatable {
    /// Writes a dictation by the writing rules, and meeting notes and chat:
    /// the model VoiceiQ used before AssemblyAI (0.7.18 and earlier).
    public var writingModel: String = GeminiConfig.defaultWritingModel
    public var dictation: GeminiDictationMode = .writer

    public init() {}

    public static let defaultWritingModel = "gemini-3.8-flash"
    /// Pre-recorded transcription (ai.google.dev/gemini-api/docs/transcribe,
    /// read 2026-12-11). Gemini Transcribe Live 1 provides the optional draft.
    public static let transcribeModel = "gemini-transcribe-1"

    public static let api = URL(string: "https://generativelanguage.googleapis.com")!

    /// Speaker labels cover recordings up to 15 minutes, of up to 8 voices.
    public static let diarizationLimit: TimeInterval = 15 * 60
    /// `custom_vocabulary` takes up to 1,000 terms.
    public static let vocabularyLimit = 1000
    /// A request with inline audio may hold 20 MB in all, and base64 adds a
    /// third; larger audio goes up through the Files API first.
    static let inlineAudioLimit = 14_000_000
    /// Audio longer than this runs as a background interaction, polled, so no
    /// HTTP request has to stay open while an hour is transcribed (the docs'
    /// advice for recordings of an hour or more).
    static let backgroundAfter: TimeInterval = 10 * 60
}

/// Paid-tier list prices, USD per million tokens, from
/// ai.google.dev/gemini-api/docs/pricing (read 2026-12-11). Transcribe 1 bills
/// 25 audio tokens a second and about 175 text tokens a minute: $0.0032 a
/// minute, $0.19 an hour. Gemini 3.8 Flash doubles on 2027-01-01 (`PriceBook`).
public enum GeminiPrices {
    public static let transcribeAudioIn = 1.25
    public static let transcribeTextOut = 7.50
}

/// What one Gemini Transcribe 1 request asks for (`transcription_config`).
public struct GeminiTranscribeRequest: Sendable, Equatable {
    /// BCP-47 hints; empty detects the language and follows code-switching.
    public var languageCodes: [String] = []
    /// Terms to bias spelling toward, at most `GeminiConfig.vocabularyLimit`.
    public var vocabulary: [String] = []
    /// Smart transcription: no fillers, spoken corrections and edits applied,
    /// lists, dates and numbers formatted. Can't be combined with the next two.
    public var smart = false
    /// Speaker labels, on audio up to 15 minutes.
    public var speakers = false
    /// A start and end time for each word.
    public var wordTimestamps = false

    public init(languageCodes: [String] = [], vocabulary: [String] = [], smart: Bool = false,
                speakers: Bool = false, wordTimestamps: Bool = false) {
        self.languageCodes = languageCodes
        self.vocabulary = vocabulary
        self.smart = smart
        self.speakers = speakers
        self.wordTimestamps = wordTimestamps
    }

    var transcriptionConfig: [String: Any] {
        var config: [String: Any] = [:]
        if !languageCodes.isEmpty { config["language_codes"] = languageCodes }
        let terms = vocabulary.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if !terms.isEmpty { config["custom_vocabulary"] = Array(terms.prefix(GeminiConfig.vocabularyLimit)) }
        if smart {
            config["mode"] = "smart"
        } else if speakers || wordTimestamps {
            var mode: [String: Any] = ["type": "verbatim"]
            if wordTimestamps { mode["timestamp_granularities"] = ["word"] }
            if speakers { mode["diarization_mode"] = "speaker" }
            config["mode"] = mode
        }
        return config
    }
}

/// The Gemini API with the user's own key: Gemini Transcribe 1 through the
/// Interactions API, and the writing model through generateContent. Live
/// dictation streams separately through `GeminiLiveTranscription`.
public actor GeminiClient {
    private let apiKey: @Sendable () -> String?
    nonisolated var hasKey: Bool { apiKey() != nil }
    private let endpoint: URL

    public init(apiKey: @escaping @Sendable () -> String?, endpoint: URL = GeminiConfig.api) {
        self.apiKey = apiKey
        self.endpoint = endpoint
    }

    // MARK: - Transcription

    /// Transcribes `audio` (FLAC) with Gemini Transcribe 1. Audio past
    /// `inlineAudioLimit` is uploaded through the Files API and deleted after;
    /// audio longer than `backgroundAfter` runs in the background and is
    /// polled, then its stored interaction is deleted. Shorter requests ask
    /// Google not to store them (`store: false`).
    public func transcribe(audio: Data, seconds: Double, request: GeminiTranscribeRequest, deadline: TimeInterval,
                           stage: UsageStage) async throws -> AssemblyAIClient.Transcript {
        let end = Date().addingTimeInterval(deadline)
        func left() throws -> TimeInterval {
            let left = end.timeIntervalSinceNow
            guard left > 0 else { throw TranscriptionError.timeout }
            return left
        }
        let model = GeminiConfig.transcribeModel
        var part: [String: Any] = ["type": "audio", "mime_type": "audio/flac"]
        var uploaded: String?
        if audio.count <= GeminiConfig.inlineAudioLimit {
            part["data"] = audio.base64EncodedString()
        } else {
            let file = try await upload(audio, mimeType: "audio/flac", deadline: try left(), stage: stage)
            part["uri"] = file.uri
            uploaded = file.name
        }
        defer {
            // Files are kept 48 hours otherwise; the audio isn't needed once heard.
            if let uploaded { Task { await self.delete(path: "v1beta/\(uploaded)") } }
        }
        let background = seconds > GeminiConfig.backgroundAfter
        var body: [String: Any] = [
            "model": model,
            "input": [part],
            // Background interactions must be stored; they are deleted below once read.
            "store": background,
        ]
        let config = request.transcriptionConfig
        if !config.isEmpty { body["generation_config"] = ["transcription_config": config] }
        if background { body["background"] = true }
        let label = request.smart ? "\(model)-smart" : model
        let (data, _) = try await send(path: "v1beta/interactions", body: try JSONSerialization.data(withJSONObject: body),
                                       deadline: try left(), modelLabel: label, stage: stage)
        var json = try Self.object(data)
        if background {
            guard let id = json["id"] as? String else { throw TranscriptionError.network("interaction_unparseable") }
            Log.transcription.notice("gemini: background interaction for \(Int(seconds), privacy: .public) s of audio")
            defer { Task { await self.delete(path: "v1beta/interactions/\(id)") } }
            if Self.isRunning(json) {
                let url = endpoint.appendingPathComponent("v1beta/interactions/\(id)")
                json = try await Self.poll(until: end) { deadline in
                    try await self.send(url: url, body: nil, deadline: deadline, modelLabel: label,
                                        stage: stage, retryShortThrottle: false).0
                }
            }
        }
        try Self.checkFinished(json)
        let transcript = Self.transcript(from: json, model: label, seconds: seconds)
        UsageMeter.record(stage: stage, model: label, usage: Self.usage(fromInteraction: json, seconds: seconds,
                                                                         text: transcript.text))
        guard !transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranscriptionError.emptyTranscript
        }
        return transcript
    }

    static func poll(until end: Date, fetch: @Sendable (TimeInterval) async throws -> Data) async throws -> sending [String: Any] {
        var wait: TimeInterval = 2
        var offline = false
        while true {
            let expired = offline ? TranscriptionError.offline : .timeout
            guard wait + 1 < end.timeIntervalSinceNow else { throw expired }
            try await Task.sleep(for: .seconds(wait))
            wait = min(wait * 1.5, 15)
            let remaining = end.timeIntervalSinceNow
            guard remaining > 0 else { throw expired }
            do {
                let data = try await fetch(min(30, remaining))
                offline = false
                let json = try object(data)
                if !isRunning(json) { return json }
            } catch TranscriptionError.offline {
                offline = true
            } catch TranscriptionError.rateLimitedTransient(let retryAfter) {
                offline = false
                wait = max(wait, retryAfter ?? 0)
            } catch TranscriptionError.network(let detail) {
                // A transport error or a stall doesn't establish that we're back online.
                if Int(detail) == nil, detail != "non-http" { offline = false }
            } catch TranscriptionError.timeout {
                continue
            }
        }
    }

    static func isRunning(_ json: [String: Any]) -> Bool {
        guard let status = json["status"] as? String else { return false }
        return status == "in_progress" || status == "queued" || status == "pending"
    }

    /// Throws for an interaction that ended without a transcript. Unknown
    /// statuses are retryable (`.network`): a dictation stays recoverable.
    static func checkFinished(_ json: [String: Any]) throws {
        let status = json["status"] as? String ?? "completed"
        guard status != "completed" else { return }
        let errors = (json["errors"] as? [[String: Any]]) ?? (json["error"] as? [String: Any]).map { [$0] } ?? []
        let detail = errors.compactMap { ($0["code"] as? String) ?? ($0["status"] as? String) }.joined(separator: ",")
        let message = errors.compactMap { $0["message"] as? String }.joined(separator: " ")
        Log.transcription.error("gemini interaction \(status, privacy: .public) (\(detail, privacy: .public)): \(message, privacy: .private)")
        let lowered = (detail + " " + message).lowercased()
        if ["safety", "prohibited", "blocklist", "spii", "recitation", "content_blocked"].contains(where: lowered.contains) {
            throw TranscriptionError.safetyBlocked
        }
        if lowered.contains("resource_exhausted") || lowered.contains("quota") || lowered.contains("rate_limit") {
            throw lowered.contains("perday") || lowered.contains("daily") || lowered.contains("quota_exceeded")
                ? TranscriptionError.rateLimitedDaily : TranscriptionError.rateLimitedTransient(retryAfter: nil)
        }
        if lowered.contains("payment_required") || lowered.contains("billing") { throw TranscriptionError.noBalance }
        throw TranscriptionError.network("interaction_\(status)")
    }

    /// The transcript in a completed interaction: the text of its
    /// `model_output` steps, and their `word_info` annotations as words. A
    /// word without offsets (a segment, when no timestamps were asked for)
    /// carries no time. The language is the one most words were heard in.
    static func transcript(from json: [String: Any], model: String, seconds: Double) -> AssemblyAIClient.Transcript {
        var texts: [String] = []
        var words: [AssemblyAIClient.Transcript.Word] = []
        var languages: [String: Int] = [:]
        for step in json["steps"] as? [[String: Any]] ?? [] where (step["type"] as? String ?? "model_output") == "model_output" {
            for content in step["content"] as? [[String: Any]] ?? [] where content["type"] as? String == "text" {
                if let text = content["text"] as? String { texts.append(text) }
                for annotation in content["annotations"] as? [[String: Any]] ?? [] where annotation["type"] as? String == "word_info" {
                    if let language = annotation["language_code"] as? String, !language.isEmpty {
                        languages[language, default: 0] += 1
                    }
                    guard let text = annotation["text"] as? String,
                          let start = offset(annotation["start_offset"]), let end = offset(annotation["end_offset"])
                    else { continue }
                    words.append(.init(text: text, start: start, end: end, speaker: annotation["speaker"] as? String))
                }
            }
        }
        let language = languages.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key
        return AssemblyAIClient.Transcript(text: texts.joined(separator: "\n"), words: words, model: model,
                                           audioSeconds: seconds, language: language)
    }

    /// "1.500s" (a protobuf Duration as JSON), or a number of seconds.
    static func offset(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        guard var text = value as? String else { return nil }
        if text.hasSuffix("s") { text.removeLast() }
        return Double(text)
    }

    /// `usage` of an interaction, by modality. Without one (it is output
    /// only, and a background poll may omit it) the audio is priced at the
    /// published 25 tokens a second and the text at its characters over four.
    static func usage(fromInteraction json: [String: Any], seconds: Double, text: String) -> TokenUsage {
        guard let usage = json["usage"] as? [String: Any] else {
            return TokenUsage(audioIn: Int(seconds * 25), textOut: text.count / 4, isEstimated: true)
        }
        func int(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        func modality(_ key: String, _ name: String) -> Int {
            (usage[key] as? [[String: Any]] ?? []).filter { $0["modality"] as? String == name }
                .compactMap { ($0["tokens"] as? NSNumber)?.intValue }.reduce(0, +)
        }
        let audio = modality("input_tokens_by_modality", "audio")
        let cached = int("total_cached_tokens")
        return TokenUsage(textIn: max(0, int("total_input_tokens") - audio - cached), audioIn: audio, cachedIn: cached,
                          textOut: int("total_output_tokens"), thoughtOut: int("total_thought_tokens"))
    }

    /// Words with request-local speaker labels for a meeting window, as
    /// `AssemblyAIClient.transcribeSpeakers` gives them. Labels need audio
    /// of 15 minutes or less; a longer window goes without them, as the
    /// docs' "Limitations" say ("disable diarization"). Windows are sized to
    /// stay under it (`meetingWindowSpeech`), so this is the fallback.
    func transcribeWords(audio: Data, seconds: Double, speakerLabels: Bool, deadline: TimeInterval) async throws -> [DiarizedWord] {
        let request = GeminiTranscribeRequest(
            languageCodes: GeminiLanguage.codes(for: SettingsStore().dictationLanguage),
            vocabulary: DictionaryStore().sanitizedVocabulary(),
            speakers: speakerLabels && seconds <= GeminiConfig.diarizationLimit, wordTimestamps: true)
        let transcript = try await transcribe(audio: audio, seconds: seconds, request: request, deadline: deadline,
                                              stage: .meetingTranscribe)
        return transcript.words.map { DiarizedWord(text: $0.text, speaker: $0.speaker, start: $0.start, end: $0.end) }
    }

    // MARK: - Files API

    struct UploadedFile: Equatable { var name: String; var uri: String }

    /// A resumable upload in one go: start, then upload and finalize. Waits
    /// for a file still `PROCESSING` to turn `ACTIVE`.
    func upload(_ data: Data, mimeType: String, deadline: TimeInterval, stage: UsageStage) async throws -> UploadedFile {
        let end = Date().addingTimeInterval(deadline)
        let start = try JSONSerialization.data(withJSONObject: ["file": ["display_name": "voiceiq-audio"]])
        let (_, response) = try await send(path: "upload/v1beta/files", body: start, deadline: deadline,
                                           modelLabel: "files", stage: stage, headers: [
                                               "X-Goog-Upload-Protocol": "resumable",
                                               "X-Goog-Upload-Command": "start",
                                               "X-Goog-Upload-Header-Content-Length": String(data.count),
                                               "X-Goog-Upload-Header-Content-Type": mimeType,
                                           ])
        guard let target = response.value(forHTTPHeaderField: "X-Goog-Upload-URL").flatMap(URL.init(string:)) else {
            throw TranscriptionError.network("upload_url_missing")
        }
        let (answer, _) = try await send(url: target, body: data, contentType: mimeType,
                                         deadline: max(1, end.timeIntervalSinceNow), modelLabel: "files", stage: stage,
                                         headers: ["X-Goog-Upload-Offset": "0", "X-Goog-Upload-Command": "upload, finalize"])
        var file = try Self.object(answer)["file"] as? [String: Any] ?? [:]
        guard let name = file["name"] as? String, let uri = file["uri"] as? String else {
            throw TranscriptionError.network("upload_unparseable")
        }
        while file["state"] as? String == "PROCESSING" {
            guard end.timeIntervalSinceNow > 3 else { throw TranscriptionError.timeout }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            file = try Self.object(try await send(path: "v1beta/\(name)", body: nil, deadline: min(30, end.timeIntervalSinceNow),
                                                  modelLabel: "files", stage: stage).0)
        }
        if file["state"] as? String == "FAILED" { throw TranscriptionError.badRequest("file_processing_failed") }
        return UploadedFile(name: name, uri: uri)
    }

    /// Best effort: what is left behind expires on its own (files after 48
    /// hours, stored interactions after the project's retention).
    private func delete(path: String) async {
        _ = try? await send(path: path, body: nil, method: "DELETE", deadline: 20, modelLabel: "cleanup", stage: .meetingTranscribe)
    }

    // MARK: - Writing model

    /// Writes a dictation: `prompt` carries the writing rules and the
    /// transcript, and the model answers `{"text": ...}` (PromptV1's schema).
    /// The same contract as `AssemblyAIClient.write`.
    public func write(prompt: String, model: String, deadline: TimeInterval) async throws -> (text: String, start: LineStart) {
        let reply = try await generate(
            contents: [["role": "user", "parts": [["text": prompt]]]], system: nil, model: model,
            schema: PromptV1.dictationSchema, deadline: deadline, stage: .cleanup)
        guard let (text, start) = PromptV1.dictationAnswer(fromJSON: reply) else {
            Log.transcription.warning("dictation reply was not the JSON answer")
            throw TranscriptionError.network("malformed_answer")
        }
        if text.contains(PromptV1.noSpeechToken) { return ("", .sameLine) }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranscriptionError.network("blank_answer")
        }
        return (text, start)
    }

    public func chat(system: String, turns: [(user: String, model: String)], question: String,
                     model: String, deadline: TimeInterval, stage: UsageStage) async throws -> String {
        let history: [[String: Any]] = turns.flatMap { turn in
            [["role": "user", "parts": [["text": turn.user]]], ["role": "model", "parts": [["text": turn.model]]]]
        }
        return try await generate(contents: history + [["role": "user", "parts": [["text": question]]]],
                                  system: system, model: model, schema: nil, deadline: deadline, stage: stage)
    }

    public func notesJSON(prompt: String, model: String, deadline: TimeInterval) async throws -> String {
        try await generate(contents: [["role": "user", "parts": [["text": prompt]]]], system: nil, model: model,
                           schema: AssemblyAIClient.notesSchema, deadline: deadline, stage: .meetingSummary)
    }

    /// One generateContent call, the request shape 0.7.18 and earlier used
    /// with this model: thinking level low (Gemini 3.8 Flash refused
    /// "minimal"), JSON Schema output when `schema` is set.
    func generate(contents: [[String: Any]], system: String?, model: String, schema: [String: Any]?,
                  deadline: TimeInterval, stage: UsageStage) async throws -> String {
        var generation: [String: Any] = [
            "thinkingConfig": model.hasPrefix("gemini-2") ? ["thinkingBudget": 0] : ["thinkingLevel": "low"],
            "maxOutputTokens": stage == .meetingSummary ? 32_000 : 8_000,
        ]
        if let schema {
            generation["responseMimeType"] = "application/json"
            generation["responseJsonSchema"] = schema
        }
        if stage == .cleanup { generation["temperature"] = 0 }
        var body: [String: Any] = ["contents": contents, "generationConfig": generation]
        if let system { body["systemInstruction"] = ["parts": [["text": system]]] }
        let (data, _) = try await send(path: "v1beta/models/\(model):generateContent",
                                       body: try JSONSerialization.data(withJSONObject: body),
                                       deadline: deadline, modelLabel: model, stage: stage)
        if let usage = Self.usage(fromGenerateContent: data) {
            UsageMeter.record(stage: stage, model: model, usage: usage)
        }
        return try Self.text(fromGenerateContent: data)
    }

    /// The first candidate's text, without thought parts. A safety stop is
    /// `.safetyBlocked`; a reply cut off at the token limit is a failure,
    /// since asking again cuts it off again.
    static func text(fromGenerateContent data: Data) throws -> String {
        let json = try object(data)
        if let block = (json["promptFeedback"] as? [String: Any])?["blockReason"] as? String, !block.isEmpty {
            throw TranscriptionError.safetyBlocked
        }
        guard let candidate = (json["candidates"] as? [[String: Any]])?.first else {
            throw TranscriptionError.network("unparseable_response")
        }
        switch candidate["finishReason"] as? String {
        case "SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII", "RECITATION": throw TranscriptionError.safetyBlocked
        case "MAX_TOKENS": throw TranscriptionError.network("output_truncated")
        default: break
        }
        let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        return parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
    }

    /// `usageMetadata` of a generateContent reply.
    static func usage(fromGenerateContent data: Data) -> TokenUsage? {
        guard let meta = (try? object(data))?["usageMetadata"] as? [String: Any] else { return nil }
        func int(_ key: String) -> Int { (meta[key] as? NSNumber)?.intValue ?? 0 }
        let cached = int("cachedContentTokenCount")
        return TokenUsage(textIn: max(0, int("promptTokenCount") - cached), cachedIn: cached,
                          textOut: int("candidatesTokenCount"), thoughtOut: int("thoughtsTokenCount"))
    }

    // MARK: - Warm connections and the key check

    /// Nothing to warm: each Gemini call opens its own connection, as every
    /// call did through 0.7.18. Kept so the service treats both providers alike.
    public func warmUp() async {}

    /// Lists one model with the key: 200 is a working key, Google's answers
    /// for a wrong one are 400 (API_KEY_INVALID), 401 or 403, and anything
    /// else says nothing about the key.
    public func validateKey() async -> KeyCheck {
        guard let key = apiKey() else { return .rejected(nil) }
        var request = URLRequest(url: endpoint.appendingPathComponent("v1beta/models")
            .appending(queryItems: [URLQueryItem(name: "pageSize", value: "1")]))
        request.timeoutInterval = 10
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue(AssemblyAIClient.userAgent, forHTTPHeaderField: "User-Agent")
        let session = AssemblyAIClient.makeSession()
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return .unreachable }
        switch http.statusCode {
        case 200: return .valid
        case 400, 401, 403: return .rejected(Self.errorMessage(from: data))
        default: return .unreachable
        }
    }

    // MARK: - Transport

    func send(path: String, body: Data?, method: String? = nil, deadline: TimeInterval, modelLabel: String,
              stage: UsageStage, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        try await send(url: endpoint.appendingPathComponent(path), body: body, method: method, deadline: deadline,
                       modelLabel: modelLabel, stage: stage, headers: headers)
    }

    /// Every Gemini call: the key in a header (never the URL, so no log holds
    /// it), the true deadline, and the HTTP status → `TranscriptionError`
    /// mapping, which covers both the Interactions API's `{"error": {"code":
    /// "quota_exceeded"}}` and generateContent's `{"error": {"code": 429,
    /// "status": "RESOURCE_EXHAUSTED"}}`.
    func send(url: URL, body: Data?, method: String? = nil, contentType: String = "application/json",
              deadline: TimeInterval, modelLabel: String, stage: UsageStage, headers: [String: String] = [:],
              retryShortThrottle: Bool = true) async throws -> (Data, HTTPURLResponse) {
        guard let key = apiKey() else { throw TranscriptionError.missingKey(for: stage, submitting: body != nil) }
        guard deadline > 0 else { throw TranscriptionError.timeout }
        var request = URLRequest(url: url)
        request.httpMethod = method ?? (body == nil ? "GET" : "POST")
        if let body {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue(AssemblyAIClient.userAgent, forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await AssemblyAIClient.perform(request, deadline: deadline, stage: stage, modelLabel: modelLabel)
        } catch is AssemblyAIClient.DeadlineExceeded {
            throw TranscriptionError.timeout
        } catch let error as URLError {
            throw AssemblyAIClient.error(for: error)
        }
        guard let http = response as? HTTPURLResponse else { throw TranscriptionError.network("non-http") }
        let status = http.statusCode
        if (200...299).contains(status) { return (data, http) }
        let message = Self.errorMessage(from: data) ?? "http_\(status)"
        let code = Self.errorCode(from: data)
        Log.transcription.error("Gemini: \(status) \(code, privacy: .public) on \(url.path, privacy: .public) (\(modelLabel, privacy: .public)) — \(message, privacy: .private)")
        if status == 429, retryShortThrottle {
            let retryAfter = Self.retryDelay(from: data, response: http)
            if let delay = retryAfter, delay <= 8, delay + 1 < deadline, !Self.isDaily(data) {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                try Task.checkCancellation()
                return try await send(url: url, body: body, method: method, contentType: contentType,
                                      deadline: deadline - delay, modelLabel: modelLabel, stage: stage, headers: headers,
                                      retryShortThrottle: false)
            }
        }
        throw Self.error(status: status, code: code, message: message, data: data, response: http, model: modelLabel)
    }

    /// What a refusal means to the callers. A wrong key comes back as 400
    /// API_KEY_INVALID, 401, or 403 naming the key; a project without billing
    /// or with its prepaid credit spent as 400 FAILED_PRECONDITION or 402.
    static func error(status: Int, code: String, message: String, data: Data, response: HTTPURLResponse,
                      model: String) -> TranscriptionError {
        let lowered = (code + " " + message).lowercased()
        let body = String(decoding: data, as: UTF8.self).lowercased()
        let keyIsWrong = body.contains("api_key_invalid") || lowered.contains("api key not valid")
            || lowered.contains("api key expired") || lowered.contains("unregistered callers") || code == "authentication"
        switch status {
        case 401:
            return .auth
        case 402:
            return .noBalance
        case 429:
            return isDaily(data) ? .rateLimitedDaily : .rateLimitedTransient(retryAfter: retryDelay(from: data, response: response))
        case 400 where keyIsWrong, 403 where keyIsWrong:
            return .auth
        case 400 where lowered.contains("failed_precondition") || lowered.contains("billing") || lowered.contains("free tier"):
            return .noBalance
        case 400:
            return .badRequest(message)
        case 403, 404:
            return .modelUnavailable(model: model, detail: message)
        case 500...599:
            return .network("http_\(status)")
        default:
            return .network(message)
        }
    }

    /// A daily quota (or the Interactions API's `quota_exceeded`) stays used
    /// up until it resets; a per-minute limit clears on its own.
    static func isDaily(_ data: Data) -> Bool {
        let body = String(decoding: data, as: UTF8.self)
        return body.range(of: #""quotaId"\s*:\s*"[^"]*PerDay"#, options: .regularExpression) != nil
            || errorCode(from: data) == "quota_exceeded"
    }

    /// Retry-After, or google.rpc.RetryInfo's "retryDelay": "21s".
    static func retryDelay(from data: Data, response: HTTPURLResponse) -> TimeInterval? {
        if let header = response.value(forHTTPHeaderField: "Retry-After"), let seconds = Double(header), seconds >= 0 {
            return seconds
        }
        let body = String(decoding: data, as: UTF8.self)
        guard let range = body.range(of: #""retryDelay"\s*:\s*"[0-9.]+s""#, options: .regularExpression) else { return nil }
        let match = body[range]
        guard let digits = match.range(of: #"[0-9.]+(?=s")"#, options: .regularExpression) else { return nil }
        return Double(match[digits])
    }

    static func errorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = json["error"] as? [String: Any] { return error["message"] as? String }
        return json["message"] as? String
    }

    /// The Interactions API's `code` ("quota_exceeded"), or generateContent's `status` ("RESOURCE_EXHAUSTED").
    static func errorCode(from data: Data) -> String {
        guard let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
        else { return "" }
        return error["code"] as? String ?? error["status"] as? String ?? ""
    }

    static func object(_ data: Data) throws -> [String: Any] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranscriptionError.network("unparseable_response")
        }
        return json
    }
}

/// The BCP-47 code Gemini Transcribe 1 gets for a dictation language: a
/// locale its supported-language table lists. A language the table doesn't
/// list, or Detect, sends none, so the model detects it and follows
/// code-switching.
public enum GeminiLanguage {
    public static func codes(for language: DictationLanguage, region: String? = Locale.current.region?.identifier) -> [String] {
        guard let code = language.code else { return [] }
        if code == "en" {
            switch region {
            case "IN": return ["en-IN"]
            case "GB", "IE": return ["en-GB"]
            default: return ["en-US"]
            }
        }
        return locales[code].map { [$0] } ?? []
    }

    /// From ai.google.dev/gemini-api/docs/transcribe#supported-languages,
    /// read 2026-12-11.
    static let locales: [String: String] = [
        "hi": "hi-IN", "mr": "mr-IN", "zh": "cmn-Hans-CN", "ja": "ja-JP", "ko": "ko-KR", "es": "es-US",
        "fr": "fr-FR", "de": "de-DE", "it": "it-IT", "pt": "pt-BR", "nl": "nl-NL", "ru": "ru-RU", "tr": "tr-TR",
        "vi": "vi-VN", "fa": "fa-IR", "he": "he-IL", "te": "te-IN", "kn": "kn-IN", "ml": "ml-IN", "bn": "bn-IN",
        "gu": "gu-IN", "pa": "pa-IN",
    ]
}
