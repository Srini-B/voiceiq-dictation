import XCTest
@testable import VoiceIQCore

extension CloudClients {
    /// Both clients without a key: every request fails as `.auth`.
    static let keyless = CloudClients(assemblyAI: AssemblyAIClient(apiKey: { nil }), gemini: GeminiClient(apiKey: { nil }))
}

/// Gemini Transcribe 1 and the writer against replies in the documented
/// shapes (Fixtures/gemini/README.md): what each request asks for, how a
/// reply is read, and what each refusal means to the user.
final class GeminiClientTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("GeminiClientTests-\(UUID().uuidString)")
        FileLayout.overrideRoot = root
    }

    override func tearDownWithError() throws {
        TransportLog.flush()
        FileLayout.overrideRoot = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func fixture(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/gemini"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// A dictation goes inline, unstored, with the language hint and the
    /// Dictionary; the key rides in a header and never in the URL. The reply's
    /// segment annotations (no offsets without word timestamps) give the text
    /// and the language, and no timed words.
    func testDictationRequestAndReply() async throws {
        let server = try ScriptedServer(reply: try fixture("interaction-dictation"))
        defer { server.stop() }
        let client = GeminiClient(apiKey: { "test-key" }, endpoint: server.url)
        let audio = Data([0x66, 0x4C, 0x61, 0x43, 1, 2, 3])

        let transcript = try await client.transcribe(
            audio: audio, seconds: 20,
            request: GeminiTranscribeRequest(languageCodes: ["en-IN"], vocabulary: ["Kiran", " ", "VoiceiQ"]),
            deadline: 10, stage: .transcribe)

        XCTAssertEqual(transcript.text, "so tell Kiran the client call moved to Thursday")
        XCTAssertEqual(transcript.language, "en-IN")
        XCTAssertTrue(transcript.words.isEmpty)
        let request = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(request.line, "POST /v1beta/interactions")
        XCTAssertEqual(request.headers["x-goog-api-key"], "test-key")
        XCTAssertFalse(request.line.contains("test-key"))
        let body = try XCTUnwrap(request.json)
        XCTAssertEqual(body["model"] as? String, "gemini-transcribe-1")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertNil(body["background"])
        let part = try XCTUnwrap((body["input"] as? [[String: Any]])?.first)
        XCTAssertEqual(part["mime_type"] as? String, "audio/flac")
        XCTAssertEqual(part["data"] as? String, audio.base64EncodedString())
        let config = try XCTUnwrap((body["generation_config"] as? [String: Any])?["transcription_config"] as? [String: Any])
        XCTAssertEqual(config["language_codes"] as? [String], ["en-IN"])
        XCTAssertEqual(config["custom_vocabulary"] as? [String], ["Kiran", "VoiceiQ"])
        XCTAssertNil(config["mode"], "a dictation for the writer is plain verbatim")
    }

    /// Smart mode can't carry diarization or timestamps (docs, Limitations:
    /// mode compatibility), and the Dictionary is cut at 1,000 terms.
    func testSmartModeDropsVerbatimOptionsAndVocabularyIsCapped() throws {
        let terms = (0..<1005).map { "term\($0)" }
        let smart = GeminiTranscribeRequest(vocabulary: terms, smart: true, speakers: true, wordTimestamps: true)
            .transcriptionConfig
        XCTAssertEqual(smart["mode"] as? String, "smart")
        XCTAssertEqual((smart["custom_vocabulary"] as? [String])?.count, 1000)
        XCTAssertEqual((smart["custom_vocabulary"] as? [String])?.last, "term999")

        let meeting = GeminiTranscribeRequest(speakers: true, wordTimestamps: true).transcriptionConfig
        let mode = try XCTUnwrap(meeting["mode"] as? [String: Any])
        XCTAssertEqual(mode["type"] as? String, "verbatim")
        XCTAssertEqual(mode["diarization_mode"] as? String, "speaker")
        XCTAssertEqual(mode["timestamp_granularities"] as? [String], ["word"])
    }

    /// A meeting window under 15 minutes asks for speaker labels and word
    /// times in one request and gets words with offsets and labels back.
    func testMeetingWindowGetsSpeakersAndWordTimes() async throws {
        let server = try ScriptedServer(reply: try fixture("interaction-meeting"))
        defer { server.stop() }
        let client = GeminiClient(apiKey: { "test-key" }, endpoint: server.url)

        let words = try await client.transcribeSpeakers(audio: Data([1, 2, 3]), seconds: 300, speakerLabels: true, deadline: 10)

        XCTAssertEqual(words.map(\.text), ["Hello", "Priya.", "Hi,", "ready", "when", "you", "are."])
        XCTAssertEqual(words.map(\.speaker), ["spk:0", "spk:0", "spk:1", "spk:1", "spk:1", "spk:1", "spk:1"])
        XCTAssertEqual(words[2].start, 1.25)
        XCTAssertEqual(words[4].end, 2.0)
        let mode = (server.requests.first?.json?["generation_config"] as? [String: Any])
            .flatMap { $0["transcription_config"] as? [String: Any] }?["mode"] as? [String: Any]
        XCTAssertEqual(mode?["diarization_mode"] as? String, "speaker")
    }

    /// Audio over 15 minutes goes without speaker labels (docs, Speaker
    /// diarization: "disable diarization"), and over 10 minutes runs in the
    /// background: polled until done, then its stored interaction is deleted.
    func testLongAudioRunsInBackgroundWithoutLabelsAndIsDeleted() async throws {
        let done = try fixture("interaction-meeting")
        let server = try ScriptedServer(route: { line in
            if line.hasPrefix("POST") { return (200, #"{"id": "v1_meeting123", "status": "in_progress"}"#, [:]) }
            return (200, done, [:])
        })
        defer { server.stop() }
        let client = GeminiClient(apiKey: { "test-key" }, endpoint: server.url)

        let words = try await client.transcribeSpeakers(audio: Data([1, 2, 3]), seconds: 1200, speakerLabels: true, deadline: 30)

        XCTAssertEqual(words.count, 7)
        let body = try XCTUnwrap(server.requests.first?.json)
        XCTAssertEqual(body["background"] as? Bool, true)
        XCTAssertEqual(body["store"] as? Bool, true)
        let mode = (body["generation_config"] as? [String: Any])
            .flatMap { $0["transcription_config"] as? [String: Any] }?["mode"] as? [String: Any]
        XCTAssertNil(mode?["diarization_mode"])
        XCTAssertEqual(mode?["timestamp_granularities"] as? [String], ["word"])
        XCTAssertEqual(server.requests[1].line, "GET /v1beta/interactions/v1_meeting123")
        for _ in 0..<50 where !server.requests.contains(where: { $0.line == "DELETE /v1beta/interactions/v1_meeting123" }) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(server.requests.contains { $0.line == "DELETE /v1beta/interactions/v1_meeting123" })
    }

    func testPollDeadlinePreservesOfflineForReconnect() async {
        do {
            _ = try await GeminiClient.poll(until: Date().addingTimeInterval(5)) { _ in
                throw TranscriptionError.offline
            }
            XCTFail("An offline poll cannot finish the job")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .offline)
        }
    }

    func testPollDoesNotAskAgainBeforeRetryAfter() async throws {
        let server = try ScriptedServer(route: { line in
            if line.hasPrefix("POST") { return (200, #"{"id":"job","status":"queued"}"#, [:]) }
            return (429, "{}", ["Retry-After": "60"])
        })
        defer { server.stop() }
        let client = GeminiClient(apiKey: { "test-key" }, endpoint: server.url)
        do {
            _ = try await client.transcribeSpeakers(audio: Data([1]), seconds: 700, speakerLabels: true, deadline: 10)
            XCTFail("Throttled job succeeded")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .timeout)
        }
        XCTAssertEqual(server.requests.filter { $0.line.hasPrefix("GET") }.count, 1)
    }

    /// Each documented refusal reads as what the user must do: a wrong key,
    /// no billing, a day's quota spent, or a minute's limit that clears.
    func testRefusalsMapToWhatTheUserMustDo() async throws {
        let cases: [(String, Int, TranscriptionError)] = [
            ("error-key-invalid", 400, .auth),
            ("error-billing", 400, .noBalance),
            ("error-quota-daily", 429, .rateLimitedDaily),
            ("error-rate-minute", 429, .rateLimitedTransient(retryAfter: nil)),
        ]
        for (name, status, expected) in cases {
            let server = try ScriptedServer(status: status, reply: try fixture(name))
            defer { server.stop() }
            let client = GeminiClient(apiKey: { "test-key" }, endpoint: server.url)
            do {
                _ = try await client.transcribe(audio: Data([1]), seconds: 5, request: .init(), deadline: 10, stage: .transcribe)
                XCTFail("\(name) succeeded")
            } catch {
                XCTAssertEqual(error as? TranscriptionError, expected, name)
            }
            XCTAssertEqual(server.requests.count, 1, "\(name) must not be retried")
        }
    }

    /// The writer: the model by name, JSON output, thinking low, and the
    /// answer read from the first candidate.
    func testWriterRequestAndAnswer() async throws {
        let server = try ScriptedServer(reply: try fixture("generate-dictation"))
        defer { server.stop() }
        let client = GeminiClient(apiKey: { "test-key" }, endpoint: server.url)

        let answer = try await client.write(prompt: "rules and transcript", model: "gemini-3.8-flash", deadline: 10)

        XCTAssertEqual(answer.text, "Tell Kiran the client call moved to Thursday.")
        let request = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(request.line, "POST /v1beta/models/gemini-3.8-flash:generateContent")
        let generation = try XCTUnwrap(request.json?["generationConfig"] as? [String: Any])
        XCTAssertEqual(generation["responseMimeType"] as? String, "application/json")
        XCTAssertNotNil(generation["responseJsonSchema"])
        XCTAssertEqual((generation["thinkingConfig"] as? [String: Any])?["thinkingLevel"] as? String, "low")
    }

    /// English follows the device's region; a language the Transcribe 1
    /// table lacks, or Detect, sends no hint so the model detects it.
    func testLanguageHints() {
        XCTAssertEqual(GeminiLanguage.codes(for: .english, region: "IN"), ["en-IN"])
        XCTAssertEqual(GeminiLanguage.codes(for: .english, region: "GB"), ["en-GB"])
        XCTAssertEqual(GeminiLanguage.codes(for: .english, region: "DE"), ["en-US"])
        XCTAssertEqual(GeminiLanguage.codes(for: DictationLanguage(code: nil, name: "Detect", streams: true), region: "IN"), [])
        XCTAssertEqual(GeminiLanguage.codes(for: DictationLanguage(code: "de", name: "German", streams: true), region: "IN"), ["de-DE"])
        XCTAssertEqual(GeminiLanguage.codes(for: DictationLanguage(code: "xx", name: "Unlisted", streams: false), region: "IN"), [])
    }

    /// 20 s of audio is 500 tokens at $1.25/M, and 60 words out at $7.50/M:
    /// $0.000625 + $0.00045. Smart mode is booked under its own label at the
    /// same price.
    func testTranscribeCost() throws {
        let usage = TokenUsage(audioIn: 500, textOut: 60)
        XCTAssertEqual(try XCTUnwrap(PriceBook.cost(model: "gemini-transcribe-1-smart", usage: usage)), 0.001075, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(PriceBook.cost(model: "gemini-transcribe-1", usage: usage)), 0.001075, accuracy: 1e-9)
    }

    func testGeminiWindowsFitWithSilenceAndReferenceClips() throws {
        let regions = (0..<1200).map { index -> ClosedRange<Double> in
            let start = Double(index * 3)
            return start...(start + 1)
        }
        let windows = MeetingTranscriber(client: CloudClients.keyless.gemini).windows(regions)
        XCTAssertEqual(windows.flatMap { $0 }, regions)
        func samples(_ range: ClosedRange<Double>) -> [Int16] {
            Array(repeating: 0, count: Int((range.upperBound - range.lowerBound) * TrackAudio.sampleRate))
        }
        for (index, window) in windows.enumerated() {
            var request = AssembledAudio()
            if index > 0 {
                for speaker in 0..<7 {
                    try request.appendAnchor(id: "s\(speaker)", clips: [0...20], source: samples)
                }
            }
            try request.appendBody(window, source: samples)
            XCTAssertLessThanOrEqual(request.duration, 900)
        }
        XCTAssertEqual(MeetingTranscriber(client: CloudClients.keyless.assemblyAI).windows(regions).count, 1)
    }

    /// A Gemini request holds at most 8 voices (docs, Speaker diarization),
    /// so a window carries reference clips of the 7 speakers heard longest
    /// and leaves one label for a new voice.
    func testGeminiWindowsAnchorAtMostSevenSpeakers() {
        var words: [TimedWord] = []
        var at = 0.0
        for speaker in 0..<9 {
            // Speaker n talks for n + 2 seconds: speakers 0 and 1 are heard least.
            words.append(TimedWord(text: "Sentence \(speaker).", speaker: "S\(speaker)", start: at, end: at + Double(speaker + 2)))
            at += Double(speaker + 3)
        }
        let anchored = SpeakerLinker.anchorClips(words, speakers: GeminiClient(apiKey: { nil }).speakersPerRequest.map { $0 - 1 })
        XCTAssertEqual(Set(anchored.keys), Set((2..<9).map { "S\($0)" }))
        XCTAssertEqual(SpeakerLinker.anchorClips(words).count, 9, "AssemblyAI has no published limit")
    }
}
