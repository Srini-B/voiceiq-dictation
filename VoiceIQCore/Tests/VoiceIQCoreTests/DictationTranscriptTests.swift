import XCTest
@testable import VoiceIQCore

final class DictationTranscriptTests: XCTestCase {
    func testEachProviderKeepsItsOwnMode() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(CloudDictationMode.selected(for: .assemblyAI, defaults: defaults), .standard)
        XCTAssertEqual(CloudDictationMode.selected(for: .gemini, defaults: defaults), .standard)
        defaults.set("live", forKey: "assemblyaiDictationTiming")
        XCTAssertEqual(CloudDictationMode.selected(for: .assemblyAI, defaults: defaults), .live)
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

    func testCompleteLiveStreamNeverStartsARecordingJob() async throws {
        for provider in CloudProvider.allCases {
            let heard = try await CloudTranscriptionService.heard(recording: {
                XCTFail("A second transcription can be billed")
                throw TranscriptionError.timeout
            }, stream: { "Send it today." }, provider: provider)
            XCTAssertEqual(heard.text, "Send it today.")
            XCTAssertEqual(heard.model, provider == .assemblyAI ? "assemblyai-stt-3-7-realtime" : "gemini-transcribe-live-1")
        }
    }

    func testStandardAndUnusableStreamsTranscribeTheRecordingOnce() async throws {
        let streams: [(@Sendable () async throws -> String)?] = [
            nil, { " \n" }, { throw TranscriptionError.timeout }, { throw TranscriptionError.network("live_incomplete") }
        ]
        for provider in CloudProvider.allCases {
            for stream in streams {
                var calls = 0
                let heard = try await CloudTranscriptionService.heard(recording: {
                    calls += 1
                    return ("Send it tomorrow.", "recording", "en")
                }, stream: stream, provider: provider)
                XCTAssertEqual(calls, 1)
                XCTAssertEqual(heard.text, "Send it tomorrow.")
                XCTAssertEqual(heard.language, "en")
            }
        }
    }

    func testEscNeverStartsFallback() async {
        let task = Task {
            try await CloudTranscriptionService.heard(recording: {
                XCTFail("Cancelled dictation uploaded")
                throw TranscriptionError.timeout
            }, stream: {
                withUnsafeCurrentTask { $0?.cancel() }
                throw CancellationError()
            }, provider: .assemblyAI)
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    func testLiveSpeechEvidenceDoesNotRequireAFinalTranscript() throws {
        var assembly = FinalTurns()
        assembly.partial(order: 0, text: " \n")
        XCTAssertFalse(assembly.heardSpeech)
        assembly.partial(order: 0, text: "Hello")
        XCTAssertTrue(assembly.heardSpeech)
        XCTAssertThrowsError(try assembly.completedTranscript())

        var gemini = GeminiLiveTurns(smart: true)
        _ = try gemini.receive(["interimInputTranscription": ["text": " "]], activity: "ACTIVITY_START", phrase: nil)
        XCTAssertFalse(gemini.heardSpeech)
        _ = try gemini.receive(["interimInputTranscription": ["text": "Hello"]], phrase: nil)
        XCTAssertTrue(gemini.heardSpeech)
        _ = try gemini.receive([:], activity: "ACTIVITY_END", offset: "1s", phrase: nil)
        _ = try gemini.receive(["inputTranscription": ["text": ""]], phrase: nil)
        gemini.flushed()
        XCTAssertThrowsError(try gemini.draft())
    }

    func testAssemblyAIRejectsUnfinishedSpeech() throws {
        var turns = FinalTurns()
        _ = turns.record(order: 0, text: "Send it.", phrase: nil)
        XCTAssertTrue(turns.heardSpeech)
        turns.partial(order: 1, text: "Tomorrow")
        XCTAssertThrowsError(try turns.completedTranscript())
        _ = turns.record(order: 1, text: "Tomorrow.", phrase: nil)
        XCTAssertEqual(try turns.completedTranscript(), "Send it. Tomorrow.")
    }

    func testGeminiSmartReplacesEarlierTextAndStopsOnFinalCommand() async throws {
        let setup = try GeminiLiveTranscription.setup(languages: [], vocabulary: [], smart: true)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(setup.utf8)) as? [String: [String: Any]])
        let input = try XCTUnwrap(json["setup"]?["inputAudioTranscription"] as? [String: Any])
        XCTAssertEqual(input["mode"] as? String, "SMART")
        let phrase = try XCTUnwrap(StopPhrase("finish now"))
        var turns = GeminiLiveTurns(smart: true)
        _ = try turns.receive(["inputTranscription": ["text": "Send it today."]], phrase: phrase)
        XCTAssertTrue(turns.heardSpeech)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "1s", phrase: phrase)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "2s", phrase: phrase)
        turns.flushed()
        XCTAssertThrowsError(try turns.draft())
        let stop = try turns.receive(["inputTranscription": ["text": "Send it tomorrow. Finish now!"]], phrase: phrase)
        XCTAssertEqual(stop?.body, "Send it tomorrow.")
        XCTAssertEqual(try turns.draft(), "Send it tomorrow. Finish now!")
        _ = try turns.receive(["inputTranscription": [:]], phrase: phrase)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "3s", phrase: phrase)
        let cleared = try turns.draft()
        let result = try await CloudTranscriptionService.heard(recording: {
            XCTFail("Replaying the recording can undo a spoken deletion")
            throw TranscriptionError.timeout
        }, stream: { cleared }, provider: .gemini, smart: true)
        XCTAssertEqual(result.text, "")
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
        XCTAssertNil(try turns.receive(["interimInputTranscription": ["text": "Finish now"]], phrase: phrase))
        XCTAssertNil(try turns.receive(["inputTranscription": ["text": "Finish now or wait?"]], phrase: phrase))
        let stop = try turns.receive(["inputTranscription": ["text": "Wait. Finish now!"]], phrase: phrase)
        XCTAssertEqual(stop?.body, "Finish now or wait? Wait.")
    }

    func testGeminiMissingFinalFailsOnNextStart() throws {
        for smart in [false, true] {
            var turns = GeminiLiveTurns(smart: smart)
            _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "1s", phrase: nil)
            XCTAssertThrowsError(try turns.receive([:], activity: "ACTIVITY_START", phrase: nil))
        }
    }

    func testGeminiEmptyVerbatimFinalPreservesEarlierWords() throws {
        for endFirst in [false, true] {
            var turns = GeminiLiveTurns()
            _ = try turns.receive(["inputTranscription": ["text": "Send it."]], phrase: nil)
            _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "1s", phrase: nil)
            _ = try turns.receive([:], activity: "ACTIVITY_START", phrase: nil)
            if endFirst { _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "2s", phrase: nil) }
            XCTAssertNil(try turns.receive(["inputTranscription": [:]], phrase: nil))
            if !endFirst { _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "2s", phrase: nil) }
            turns.flushed()
            XCTAssertEqual(try turns.draft(), "Send it.")
        }
    }

    func testGeminiEmptyVerbatimFinalWithoutStartAllowsNextPhrase() throws {
        var turns = GeminiLiveTurns()
        XCTAssertNil(try turns.receive(["inputTranscription": [:]], phrase: nil))
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "1s", phrase: nil)
        XCTAssertFalse(turns.heardSpeech)
        _ = try turns.receive([:], activity: "ACTIVITY_START", phrase: nil)
        _ = try turns.receive(["inputTranscription": ["text": "Send it."]], phrase: nil)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "2s", phrase: nil)
        turns.flushed()
        XCTAssertEqual(try turns.draft(), "Send it.")
    }

    func testGeminiPauseBeforeStopNeedsNoSecondCompletion() throws {
        var turns = GeminiLiveTurns()
        turns.sentAudio(ArraySlice(repeating: 500, count: 1600))
        _ = try turns.receive(["inputTranscription": ["text": "Send it."]], phrase: nil)
        _ = try turns.receive(["generationComplete": true], phrase: nil)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "0.100s", phrase: nil)
        turns.sentAudio(ArraySlice(repeating: 0, count: 3200))
        XCTAssertThrowsError(try turns.draft())
        turns.flushed()
        XCTAssertEqual(try turns.draft(), "Send it.")
        _ = try turns.receive([:], activity: "ACTIVITY_START", phrase: nil)
        XCTAssertThrowsError(try turns.draft())
        _ = try turns.receive(["interimInputTranscription": ["text": "Tomorrow"]], phrase: nil)
        XCTAssertThrowsError(try turns.draft())
        _ = try turns.receive(["inputTranscription": ["text": "Tomorrow."]], phrase: nil)
        XCTAssertThrowsError(try turns.draft())
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "0.300s", phrase: nil)
        XCTAssertEqual(try turns.draft(), "Send it. Tomorrow.")
    }

    func testGeminiDraftIgnoresBriefClickButWaitsForAudibleTail() throws {
        var turns = GeminiLiveTurns()
        turns.sentAudio(ArraySlice(repeating: 500, count: 1600))
        _ = try turns.receive(["inputTranscription": ["text": "Send it."]], phrase: nil)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "0.100s", phrase: nil)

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
        _ = try turns.receive(["inputTranscription": ["text": "Send it."]], phrase: nil)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "0.100s", phrase: nil)
        turns.sentAudio(ArraySlice(repeating: -500, count: 1600))
        turns.flushed()
        XCTAssertThrowsError(try turns.draft())
        _ = try turns.receive(["inputTranscription": ["text": "Tomorrow."]], phrase: nil)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "0.200s", phrase: nil)
        XCTAssertEqual(try turns.draft(), "Send it. Tomorrow.")
    }

    func testGeminiStreamFailureDiscardsSettledTextEvenIfSendCompletesLater() throws {
        var turns = GeminiLiveTurns()
        _ = try turns.receive(["inputTranscription": ["text": "Previous turn."]], phrase: nil)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "1s", phrase: nil)
        var flushed = turns
        flushed.flushed()
        flushed.fail()
        XCTAssertThrowsError(try flushed.draft())
        turns.fail()
        turns.flushed()
        XCTAssertThrowsError(try turns.draft())
    }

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
