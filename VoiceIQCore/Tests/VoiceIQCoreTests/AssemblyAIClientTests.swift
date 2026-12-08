import XCTest
@testable import VoiceIQCore

/// The AssemblyAI transport's reading of the gateway's refusals.
final class AssemblyAIClientTests: XCTestCase {
    private var root: URL!

    /// `send` appends every attempt to transport.jsonl under the data folder;
    /// without this the suite wrote its 400s into the real one.
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("AssemblyAIClientTests-\(UUID().uuidString)")
        FileLayout.overrideRoot = root
    }

    override func tearDownWithError() throws {
        TransportLog.flush()
        FileLayout.overrideRoot = nil
        try? FileManager.default.removeItem(at: root)
    }

    /// An account without an LLM Gateway balance gets a 400 that names the
    /// model; it must read as no balance, so the dictation goes in tidied
    /// with the balance notice instead of failing as a bad request.
    func testGatewayRefusalWithoutBalanceIsNoBalance() async throws {
        let body = #"{"metadata":{"errors":["Your account does not have access to this LLM Gateway model"]},"message":"invalid request body","code":400}"#
        let server = try ScriptedServer(status: 400, reply: body)
        defer { server.stop() }
        let error = try await refusal(from: server)
        XCTAssertEqual(error, .noBalance)
        XCTAssertEqual(server.requests.first?.headers["authorization"], "test")
        XCTAssertTrue(server.requests.first?.headers["user-agent"]?.hasPrefix("VoiceiQ/") == true)
    }

    /// The speech API's 400 once the free credit is spent reads as no
    /// balance too, not as a bad request.
    func testSpentCreditIsNoBalance() async throws {
        let body = #"{"error": "Your current account balance is negative. Please top up to continue using the API."}"#
        let server = try ScriptedServer(status: 400, reply: body)
        defer { server.stop() }
        let error = try await refusal(from: server)
        XCTAssertEqual(error, .noBalance)
    }

    /// Only a status that means the key is wrong blocks onboarding; a moved
    /// endpoint, a captive portal or a proxy lets it continue.
    func testOnlyKeyErrorsRejectAKey() {
        for status in [400, 401, 403, 422] {
            XCTAssertEqual(AssemblyAIClient.keyCheck(status: status, body: Data(#"{"error":"Invalid API key"}"#.utf8)),
                           .rejected("Invalid API key"), "\(status)")
        }
        for status in [404, 405, 407, 410, 429, 451, 500, 503] {
            XCTAssertEqual(AssemblyAIClient.keyCheck(status: status, body: Data()), .unreachable, "\(status)")
        }
        XCTAssertEqual(AssemblyAIClient.keyCheck(status: 200, body: Data()), .valid)
    }

    /// A dictation uploads as it is recorded: a WAV of the samples sent, and
    /// key-up gets the upload's URL.
    func testRecordingUploadsWhileRecorded() async throws {
        let server = try ScriptedServer(reply: #"{"upload_url": "https://cdn.example/abc"}"#)
        defer { server.stop() }
        let upload = RecordingUpload(apiKey: "test", url: server.url.appendingPathComponent("v2/upload"))
        upload.append([1, -2])
        upload.append([300])
        let url = try await upload.finish()
        XCTAssertEqual(url, "https://cdn.example/abc")
        let request = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(request.headers["authorization"], "test")
        XCTAssertEqual(request.body.prefix(4), Data("RIFF".utf8))
        XCTAssertEqual(Array(request.body[24..<28]), [0x80, 0x3E, 0, 0], "16 kHz")
        XCTAssertEqual(Array(request.body.dropFirst(44)), [1, 0, 0xFE, 0xFF, 0x2C, 0x01])
    }

    /// A refused upload fails key-up's wait, so the recording goes up instead.
    func testARefusedRecordingUploadFails() async throws {
        let server = try ScriptedServer(status: 500, reply: #"{"error": "nope"}"#)
        defer { server.stop() }
        let upload = RecordingUpload(apiKey: "test", url: server.url.appendingPathComponent("v2/upload"))
        upload.append([1, 2, 3])
        do {
            _ = try await upload.finish()
            XCTFail("expected a failure")
        } catch {}
    }

    /// A dropped upload is a cancel, and one nobody finishes or cancels goes
    /// away with its connection rather than holding it open.
    func testADroppedRecordingUploadEnds() async throws {
        let server = try ScriptedServer(reply: #"{"upload_url": "https://cdn.example/abc"}"#)
        defer { server.stop() }
        let upload = RecordingUpload(apiKey: "test", url: server.url.appendingPathComponent("v2/upload"))
        upload.append([1, 2, 3])
        upload.cancel()
        do {
            _ = try await upload.finish()
            XCTFail("expected a cancel")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        weak var abandoned: RecordingUpload?
        do {
            let upload = RecordingUpload(apiKey: "test", url: server.url.appendingPathComponent("v2/upload"))
            upload.append([1, 2, 3])
            abandoned = upload
        }
        // Its queued writes may hold it for a moment while they run.
        for _ in 0..<50 where abandoned != nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNil(abandoned)
    }

    /// A stalled or failed streamed upload doesn't hold the dictation up: the
    /// recording goes up too, and the first answer wins.
    func testAStalledStreamedUploadIsOvertakenByTheRecording() async throws {
        struct Refused: Error {}
        final class Calls: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func add() { lock.withLock { count += 1 } }
            var total: Int { lock.withLock { count } }
        }
        @Sendable func pause(_ ms: UInt64) async throws { try await Task.sleep(nanoseconds: ms * 1_000_000) }
        let flacCalls = Calls()
        // Answers in time: the recording never goes up.
        var url = try await AssemblyAIClient.firstUploadURL(
            streamed: { try await pause(50); return "streamed" }, flac: { flacCalls.add(); return "flac" }, after: 0.5)
        XCTAssertEqual(url, "streamed")
        XCTAssertEqual(flacCalls.total, 0)
        // Stalls: the recording overtakes it.
        url = try await AssemblyAIClient.firstUploadURL(
            streamed: { try await pause(5_000); return "streamed" }, flac: { "flac" }, after: 0.2)
        XCTAssertEqual(url, "flac")
        // Fails at once: the recording goes up without waiting.
        let started = Date()
        url = try await AssemblyAIClient.firstUploadURL(streamed: { throw Refused() }, flac: { "flac" }, after: 5)
        XCTAssertEqual(url, "flac")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        // The recording's upload fails: a late streamed answer still counts.
        url = try await AssemblyAIClient.firstUploadURL(
            streamed: { try await pause(400); return "streamed" }, flac: { throw Refused() }, after: 0.1)
        XCTAssertEqual(url, "streamed")
        // Both fail, in either order: the recording's (mapped) error is thrown.
        for streamedFirst in [true, false] {
            do {
                _ = try await AssemblyAIClient.firstUploadURL(
                    streamed: { try await pause(streamedFirst ? 0 : 400); throw Refused() },
                    flac: { throw TranscriptionError.offline }, after: 0.1)
                XCTFail("expected a failure")
            } catch {
                XCTAssertEqual(error as? TranscriptionError, .offline, "streamed failed first: \(streamedFirst)")
            }
        }
    }

    /// A cancelled request (Esc) is a cancel, not a network failure to retry.
    func testACancelledRequestIsACancel() {
        XCTAssertTrue(AssemblyAIClient.error(for: URLError(.cancelled)) is CancellationError)
        XCTAssertEqual(AssemblyAIClient.error(for: URLError(.notConnectedToInternet)) as? TranscriptionError, .offline)
        XCTAssertEqual(AssemblyAIClient.error(for: URLError(.cannotFindHost)) as? TranscriptionError,
                       .network(URLError.Code.cannotFindHost.rawValue.description))
    }

    private func refusal(from server: ScriptedServer) async throws -> TranscriptionError? {
        let client = AssemblyAIClient(apiKey: { "test" })
        do {
            _ = try await client.send(url: server.url.appendingPathComponent("v2/transcript"), body: Data("{}".utf8),
                                      deadline: 10, modelLabel: "assemblyai-stt-3-7", stage: .cleanup)
            XCTFail("expected a failure")
            return nil
        } catch {
            return error as? TranscriptionError
        }
    }

    /// English streams with max_accuracy and a 1 s minimum pause; Detect
    /// and other languages send neither (activities/2026-12-03-realtime-or-uh.md).
    func testRealtimeTurnSettingsGoWithEnglishOnly() {
        func query(_ language: String?) -> [String: String] {
            let items = URLComponents(url: RealtimeTranscription.url(languageCode: language), resolvingAgainstBaseURL: false)?.queryItems ?? []
            return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        }
        let english = query("en")
        XCTAssertEqual(english["mode"], "max_accuracy")
        XCTAssertEqual(english["min_turn_silence"], "1000")
        XCTAssertEqual(english["language_codes"], "[\"en\"]")
        for language in [nil, "es"] {
            let other = query(language)
            XCTAssertNil(other["mode"], "\(language ?? "Detect")")
            XCTAssertNil(other["min_turn_silence"], "\(language ?? "Detect")")
            XCTAssertEqual(other["speech_model"], AssemblyAIConfig.realtimeModel)
        }
        XCTAssertNil(query(nil)["language_codes"])
        XCTAssertEqual(query("es")["language_codes"], "[\"es\"]")
    }
}
