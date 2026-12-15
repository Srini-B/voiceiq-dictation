import XCTest
@testable import VoiceIQCore

/// Which transcript a dictation's writer gets since the move to non-live
/// STT-3.7 (2026-12-07): the recording's, with the stream only as the draft
/// and the stand-in when the recording can't be had.
final class DictationTranscriptTests: XCTestCase {
    private final class Drafts: @unchecked Sendable {
        private let lock = NSLock()
        private var shown: [String] = []
        func add(_ text: String) { lock.withLock { shown.append(text) } }
        var all: [String] { lock.withLock { shown } }
    }

    private static let recorded = AssemblyAIConfig.transcribeModel

    func testEachProviderKeepsItsOwnMode() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(CloudDictationMode.selected(for: .assemblyAI, defaults: defaults), .live)
        XCTAssertEqual(CloudDictationMode.selected(for: .gemini, defaults: defaults), .standard)
        let changed = expectation(forNotification: .gtSettingDidChange, object: nil) {
            $0.object as? String == CloudDictationMode.key(for: .gemini)
        }
        CloudDictationMode.standard.save(for: .assemblyAI, defaults: defaults)
        CloudDictationMode.live.save(for: .gemini, defaults: defaults)
        wait(for: [changed], timeout: 1)
        XCTAssertEqual(CloudDictationMode.selected(for: .assemblyAI, defaults: defaults), .standard)
        XCTAssertEqual(CloudDictationMode.selected(for: .gemini, defaults: defaults), .live)
        for provider in CloudProvider.allCases {
            XCTAssertFalse(CloudDictationMode.standard.streams(provider, language: .english))
            XCTAssertTrue(CloudDictationMode.live.streams(provider, language: .english))
        }
        let detect = try XCTUnwrap(DictationLanguage.all.first { $0.code == nil })
        XCTAssertFalse(CloudDictationMode.live.streams(.assemblyAI, language: detect))
        XCTAssertTrue(CloudDictationMode.live.streams(.gemini, language: detect))
        XCTAssertFalse(CloudDictationMode.live.streams(.assemblyAI, language: try XCTUnwrap(DictationLanguage.all.first { !$0.streams })))
    }

    private static func waitForDraft(_ signal: AsyncStream<Void>) async throws {
        try await AssemblyAIClient.withDeadline(seconds: 3) {
            for await _ in signal { break }
        }
    }

    func testGeminiLiveDraftNeverReplacesTheRecording() async throws {
        let drafts = Drafts()
        let shown = AsyncStream.makeStream(of: Void.self)
        let heard = try await CloudTranscriptionService.heard(recording: {
            try await Self.waitForDraft(shown.stream)
            return ("Send it tomorrow.", "gemini-transcribe-1", "en")
        }, stream: { "Send it" }, provider: .gemini, overStream: 0, onStream: {
            drafts.add($0)
            shown.continuation.finish()
        })
        XCTAssertEqual(drafts.all, ["Send it"])
        XCTAssertTrue(heard.streamed)
        XCTAssertEqual(heard.text, "Send it tomorrow.")
        XCTAssertEqual(heard.model, "gemini-transcribe-1")
    }

    func testGeminiLiveStopsOnlyOnFinalSpeech() throws {
        let setup = try GeminiLiveTranscription.setup(languages: ["en-IN"], vocabulary: ["VoiceiQ"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(setup.utf8)) as? [String: [String: Any]])
        XCTAssertEqual(json["setup"]?["model"] as? String, "models/gemini-transcribe-live-1")
        let input = try XCTUnwrap(json["setup"]?["inputAudioTranscription"] as? [String: Any])
        XCTAssertEqual(input["mode"] as? String, "VERBATIM")
        XCTAssertEqual(input["languageCodes"] as? [String], ["en-IN"])
        XCTAssertEqual(input["customVocabulary"] as? [String], ["VoiceiQ"])
        let phrase = try XCTUnwrap(StopPhrase("finish now"))
        var turns = GeminiLiveTurns()
        XCTAssertNil(turns.receive(["interimInputTranscription": ["text": "Finish now"]], phrase: phrase))
        XCTAssertNil(turns.receive(["inputTranscription": ["text": "Finish now or wait?"]], phrase: phrase))
        let stop = turns.receive(["inputTranscription": ["text": "Wait. Finish now!"]], phrase: phrase)
        XCTAssertEqual(stop?.body, "Finish now or wait? Wait.")
    }

    func testGeminiPauseBeforeStopNeedsNoSecondCompletion() throws {
        var turns = GeminiLiveTurns()
        turns.sentAudio(ArraySlice(repeating: 500, count: 1600))
        _ = turns.receive(["inputTranscription": ["text": "Send it."]], phrase: nil)
        _ = turns.receive(["generationComplete": true], phrase: nil)
        _ = turns.receive([:], activity: "ACTIVITY_END", offset: "0.100s", phrase: nil)
        turns.sentAudio(ArraySlice(repeating: 0, count: 3200))
        XCTAssertThrowsError(try turns.draft())
        turns.flushed()
        XCTAssertEqual(try turns.draft(), "Send it.")
        _ = turns.receive([:], activity: "ACTIVITY_START", phrase: nil)
        XCTAssertThrowsError(try turns.draft())
        _ = turns.receive(["interimInputTranscription": ["text": "Tomorrow"]], phrase: nil)
        XCTAssertThrowsError(try turns.draft())
        _ = turns.receive(["inputTranscription": ["text": "Tomorrow."]], phrase: nil)
        XCTAssertEqual(try turns.draft(), "Send it. Tomorrow.")
    }

    func testGeminiDraftIgnoresBriefClickButWaitsForAudibleTail() throws {
        var turns = GeminiLiveTurns()
        turns.sentAudio(ArraySlice(repeating: 500, count: 1600))
        _ = turns.receive(["inputTranscription": ["text": "Send it."]], phrase: nil)
        _ = turns.receive([:], activity: "ACTIVITY_END", offset: "0.100s", phrase: nil)

        var click = turns
        click.sentAudio([-1000])
        click.sentAudio(ArraySlice(repeating: 0, count: 159))
        click.flushed()
        XCTAssertEqual(try click.draft(), "Send it.")

        var speech = turns
        speech.sentAudio(ArraySlice(repeating: 110, count: 80))
        speech.sentAudio(ArraySlice(repeating: -110, count: 80))
        speech.flushed()
        XCTAssertThrowsError(try speech.draft())

        turns.sentAudio(ArraySlice(repeating: 500, count: 40))
        turns.flushed()
        XCTAssertThrowsError(try turns.draft())
    }

    func testGeminiDraftRejectsTailBeforeAnyEventForThatSpeechArrives() throws {
        var turns = GeminiLiveTurns()
        turns.sentAudio(ArraySlice(repeating: 500, count: 1600))
        _ = turns.receive(["inputTranscription": ["text": "Send it."]], phrase: nil)
        _ = turns.receive([:], activity: "ACTIVITY_END", offset: "0.100s", phrase: nil)
        turns.sentAudio(ArraySlice(repeating: -500, count: 1600))
        turns.flushed()
        XCTAssertThrowsError(try turns.draft())
        _ = turns.receive(["inputTranscription": ["text": "Tomorrow."]], phrase: nil)
        _ = turns.receive([:], activity: "ACTIVITY_END", offset: "0.200s", phrase: nil)
        XCTAssertEqual(try turns.draft(), "Send it. Tomorrow.")
    }

    func testGeminiStreamFailureDiscardsSettledTextEvenIfSendCompletesLater() {
        var turns = GeminiLiveTurns()
        _ = turns.receive(["inputTranscription": ["text": "Previous turn."]], phrase: nil)
        _ = turns.receive([:], activity: "ACTIVITY_END", offset: "1s", phrase: nil)
        var flushed = turns
        flushed.flushed()
        flushed.fail()
        XCTAssertThrowsError(try flushed.draft())
        turns.fail()
        turns.flushed()
        XCTAssertThrowsError(try turns.draft())
    }

    func testGeminiRecordingFailureBeforeAndAfterDraft() async throws {
        for draftFirst in [false, true] {
            let drafts = Drafts()
            let shown = AsyncStream.makeStream(of: Void.self)
            do {
                _ = try await CloudTranscriptionService.heard(recording: {
                    if draftFirst { try await Self.waitForDraft(shown.stream) }
                    throw TranscriptionError.network("recording_failed")
                }, stream: {
                    if !draftFirst { try await Self.waitForDraft(shown.stream) }
                    return "Incomplete"
                }, provider: .gemini, overStream: 1, onStream: {
                    drafts.add($0)
                    shown.continuation.finish()
                })
                XCTFail("A draft must never rescue a failed Gemini recording")
            } catch {
                XCTAssertEqual(error as? TranscriptionError, .network("recording_failed"))
            }
            XCTAssertEqual(drafts.all, draftFirst ? ["Incomplete"] : [])
        }
    }

    func testTheWriterGetsTheRecordingWhileTheStreamIsTheDraft() async throws {
        let drafts = Drafts()
        let heard = try await CloudTranscriptionService.heard(
            recording: { try await Task.sleep(nanoseconds: 50_000_000); return ("Ask Smyth to review.", Self.recorded, nil) },
            stream: { "Ask Smith to review." }, overStream: 5, onStream: drafts.add)
        XCTAssertEqual(heard.text, "Ask Smyth to review.")
        XCTAssertEqual(heard.model, Self.recorded)
        XCTAssertTrue(heard.streamed)
        XCTAssertEqual(drafts.all, ["Ask Smith to review."])
    }

    func testTheStreamStandsInForARecordingThatFailsOrIsSlow() async throws {
        let failed = try await CloudTranscriptionService.heard(
            recording: { throw TranscriptionError.network("http_503") },
            stream: { "Ask Smith to review." }, overStream: 5, onStream: { _ in })
        XCTAssertEqual(failed.text, "Ask Smith to review.")
        XCTAssertEqual(failed.model, AssemblyAIConfig.realtimeModel)

        let started = Date()
        let slow = try await CloudTranscriptionService.heard(
            recording: { try await Task.sleep(nanoseconds: 5_000_000_000); return ("late", Self.recorded, nil) },
            stream: { "Ask Smith to review." }, overStream: 0.2, onStream: { _ in })
        XCTAssertEqual(slow.text, "Ask Smith to review.")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    /// A recording in before the stream goes to the writer at once, with no
    /// draft that would be swapped out straight away (Neon on #303).
    func testARecordingInFirstNeedsNoDraft() async throws {
        let drafts = Drafts()
        let started = Date()
        let heard = try await CloudTranscriptionService.heard(
            recording: { ("Ask Smyth to review.", Self.recorded, nil) },
            stream: { try await Task.sleep(nanoseconds: 3_000_000_000); return "Ask Smith to review." },
            overStream: 5, onStream: drafts.add)
        XCTAssertEqual(heard.text, "Ask Smyth to review.")
        XCTAssertFalse(heard.streamed)
        XCTAssertEqual(drafts.all, [])
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    /// Esc while the stream stands in for a failed recording ends the wait at
    /// once and shows no draft (Neon on 0.12.0).
    func testEscWhileWaitingForTheStreamEndsAtOnce() async {
        let drafts = Drafts()
        let started = Date()
        let task = Task {
            try await CloudTranscriptionService.heard(
                recording: { throw TranscriptionError.offline },
                stream: { try? await Task.sleep(nanoseconds: 3_000_000_000); return "Ask Smith to review." },
                overStream: 5, onStream: drafts.add)
        }
        try? await Task.sleep(nanoseconds: 200_000_000)
        task.cancel()
        let result = await task.result
        XCTAssertThrowsError(try result.get())
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
        XCTAssertEqual(drafts.all, [])
    }

    /// The stream writes noise as words; the recording says there was no speech.
    func testARecordingWithNoSpeechIsNoSpeechWhateverTheStreamHeard() async {
        do {
            _ = try await CloudTranscriptionService.heard(
                recording: { throw TranscriptionError.emptyTranscript },
                stream: { "Auto." }, overStream: 5, onStream: { _ in })
            XCTFail("expected no speech")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .emptyTranscript)
        }
    }

    /// Detect, Universal-2's languages and a failed stream wait for the
    /// recording however long it takes, and show no draft of their own.
    func testWithoutAStreamOnlyTheRecordingCounts() async throws {
        let drafts = Drafts()
        let failed: @Sendable () async throws -> String = { throw TranscriptionError.network("realtime_closed") }
        let blank: @Sendable () async throws -> String = { " " }
        let streams: [(@Sendable () async throws -> String)?] = [nil, failed, blank]
        for stream in streams {
            let heard = try await CloudTranscriptionService.heard(
                recording: { try await Task.sleep(nanoseconds: 300_000_000); return ("நாளைக்கு client call இருக்கு.", "universal-2", nil) },
                stream: stream, overStream: 0.05, onStream: drafts.add)
            XCTAssertEqual(heard.text, "நாளைக்கு client call இருக்கு.")
            XCTAssertFalse(heard.streamed)
        }
        XCTAssertEqual(drafts.all, [])
    }

    /// A Dictionary rule never undoes a word spelled out in the dictation.
    func testDictionaryRulesSpareSpelledWords() {
        func kept(_ rules: [(String, String)], _ transcript: String) -> [String] {
            CloudTranscriptionService.rules(rules.map { ReplacementEngine.Rule(wrong: $0.0, right: $0.1) }, sparing: transcript)
                .map(\.wrong)
        }
        // Worked out by the code, heard spelled already, a possessive, a lowercase note.
        XCTAssertEqual(kept([("Smyth", "Smith"), ("Jira", "JIRA")], "Ask Smith, with a Y, to review."), ["Jira"])
        XCTAssertEqual(kept([("Smyth", "Smith")], "Ask Smyth, with a Y, to review."), [])
        XCTAssertEqual(kept([("Hanna", "Anna")], "Ask Hannah with two Ns without the H."), [])
        XCTAssertEqual(kept([("Smyth", "Smith")], "Ask Smith's, with a Y, team to review."), [])
        XCTAssertEqual(kept([("Smyth's", "Smith's")], "Ask Smith, with a Y, about Smith's PR."), [])
        XCTAssertEqual(kept([("kiran", "Kiran")], "Her handle is Kiran, with a lowercase k."), [])
        // Worked out by the writer: no rule may write the heard word back (Neon on 0.12.0).
        for (rule, transcript) in [(("Kris", "Chris"), "Ask Chris, with a K, to review."),
                                   (("Philip", "Phillip"), "Ask Phillip, without an L, to review."),
                                   (("Katy", "Katie"), "Ask Katie, with a Y, to review."),
                                   (("Kris", "Chris"), "Ask Chris's, with a K, team to review."),
                                   (("Kris's", "Chris's"), "Ask Chris, with a K, about Chris's PR."),
                                   (("Kris's", "Chris's"), "Ask Chris’s, with a K, team to review.")] {
            XCTAssertEqual(kept([rule], transcript), [], transcript)
        }
        // Without a note every rule applies.
        XCTAssertEqual(kept([("Smyth", "Smith"), ("Kris", "Chris")], "Ask Smith and Chris to review."), ["Smyth", "Kris"])
    }
}
