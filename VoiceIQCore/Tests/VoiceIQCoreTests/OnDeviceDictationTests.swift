import XCTest
import VoiceIQBridge
import VoiceIQSpeech
import Combine
@testable import VoiceIQCore

final class OnDeviceDictationTests: XCTestCase {
    private let service = CloudTranscriptionService(clients: .keyless)

    override func setUp() {
        UserDefaults.standard.removeObject(forKey: "dictionaryEntries")
        UserDefaults.standard.removeObject(forKey: "cleanupSource")
        UserDefaults.standard.removeObject(forKey: "outputScript")
        for key in ["dictationLanguage", "transcriptionSource", "cloudProvider", "geminiDictationMode"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.removeObject(forKey: "tidyStyle")
        UserDefaults.standard.removeObject(forKey: "onDeviceSpeechLanguage")
        UserDefaults.standard.removeObject(forKey: "onDeviceSpeechModel")
        UserDefaults.standard.removeObject(forKey: "screenContextEnabled")
    }

    override func tearDown() { setUp() }

    func testWriterCorrectionReplies() async throws {
        SettingsStore().setCleanupSource(.cloud)
        SettingsStore().setTidyStyle(.asSpoken)
        func replay(_ reply: String, before: String, transcript: String, fallback: Bool = false) async throws {
            let field = FocusedFieldCapture()
            field.set(nil, surroundingText: SurroundingText(before: before, after: ""))
            let input = TranscriptionResult(rawTranscript: transcript, cleanedTranscript: transcript, modelID: "universal-3-7")
            let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, _ in (reply, .sameLine) }
            }
            XCTAssertEqual(result.cleanedTranscript, fallback ? transcript : reply, transcript)
            XCTAssertEqual(result.notice, fallback ? CloudTranscriptionService.changedNotice : nil, transcript)
        }
        let tag = "Tag Priya, I mean, Arun, on the PR."
        try await replay("Tag Priya, Arun, on the PR.", before: "Priya has the file.", transcript: tag, fallback: true)
        try await replay("Tag Arun on the PR.", before: "Sounds good.", transcript: tag, fallback: true)
        let field = "Raghav and Priya are on call."
        for said in ["I'm running late, sorry. I'll join in five.", "Thanks for catching that, sorry. I'll push a fix.",
                     "Good catch. So, wait, is that in prod too?", "It's a small change. Okay, I mean, we can ship it today.",
                     "Did you check the logs? Actually, no, I haven't yet.", "Did you check the logs? Actually, no. I'll check now.",
                     "I checked the logs. Actually, no, it failed on CI."] {
            try await replay(said, before: field, transcript: said)
        }
        try await replay("Please tell Priya yes.", before: field,
                         transcript: "Tell Priya no, scratch that, please tell Priya yes.", fallback: true)
        for (written, said) in [("Ask Raghav, ask Imran.", "Ask Raghav, actually, no, scratch that, ask Imran."),
                                ("Looks okay, needs work.", "Looks okay, scratch that, needs work."),
                                ("Say no, say yes.", "Say no, scratch that, say yes."),
                                ("Run it on the whole repo, only on the changed files.",
                                 "Run it on the whole repo, scratch that only on the changed files."),
                                ("Ask Raghav – ask Imran to look.", "Ask Raghav – wait – ask Imran to look."),
                                ("Ask Raghav - ask Imran to look.", "Ask Raghav - wait - ask Imran to look."),
                                ("Send it to Priya. Send it to Arun.", "Send it to Priya. No wait, send it to Arun."),
                                (#"Label it "beta." Label it "alpha.""#, #"Label it "beta." Scratch that, label it "alpha.""#)] {
            try await replay(written, before: field, transcript: said, fallback: true)
        }
        try await replay("Send it to Arun.", before: field,
                         transcript: "Send it to Priya. No wait, send it to Arun.", fallback: true)
        try await replay("Meet on Tuesday.", before: "Monday is busy.",
                         transcript: "Meet on Monday, sorry Tuesday.")
        let devika = "Hi Devika, thanks for the draft."
        for (written, said) in [("Tell her it looks good.", "Tell Devika it looks good, actually."),
                                ("Tell her I'll be late. I'll call later.", "Tell Devika I'll be late, sorry. I'll call later."),
                                ("Tell her, no need to rush.", "No, tell Devika, no need to rush.")] {
            try await replay(written, before: devika, transcript: said, fallback: true)
        }
        try await replay("Send it to him, no rush.", before: "Karthik and Imran have the draft.",
                         transcript: "Send it to Karthik, no Imran, no rush.", fallback: true)
        try await replay("Tell her, no, we're good.", before: devika,
                         transcript: "No, tell Devika, no, we're good.", fallback: true)
        let hold = "The tests are green. So, on second thought, let's hold the deploy."
        try await replay("The tests are green. Let's hold the deploy.", before: field, transcript: hold)
        try await replay("Tell Imran, sorry, I missed your ping.", before: "Karthik and Imran have the draft.",
                         transcript: "Tell Karthik, sorry, I meant Imran, sorry, I missed your ping.", fallback: true)
        let sorry = "Send it to Priya. Sorry, never mind, send it to Arun."
        try await replay("Send it to Arun.", before: "Priya has the file.", transcript: sorry, fallback: true)
        try await replay("Send it to Priya. Send it to Arun.", before: "Priya has the file.", transcript: sorry, fallback: true)
        try await replay("Ask Raghav, wait, ask Imran to look at the pager alert.",
                         before: "Raghav is on call this week.",
                         transcript: "Ask Raghav, hmm, wait, ask Imran to look at the pager alert.", fallback: true)
        for said in ["Did you check the logs? Okay, never mind.", "Did you check the logs? Sorry, never mind.",
                     "Did you check the logs? So, actually no."] {
            try await replay(said, before: field, transcript: said)
        }
        try await replay("Ask Jones.", before: "Smith is available.",
                         transcript: "Ask Smith. No, wait, ask Jones.", fallback: true)
        try await replay("Ask Smith. Ask Jones.", before: "Smith is available.",
                         transcript: "Ask Smith. No, wait, ask Jones.", fallback: true)
        for (written, before, said, fallback) in [
            ("Ask Jones to review it.", "Reviewers: Smith, Jones.", "Ask Smith to review the draft. No, wait. Ask Jones to review it.", true),
            ("Push the release Tomorrow.", "Release: Today", "Push the release Today. I mean Tomorrow.", false),
            ("Send the invoice to Aaron before Friday.", "Owner: Priya", "Send the invoice to Priya- I mean Aaron- before Friday.", false),
            ("Let's meet on Wednesday.", "Notes: Tuesday sync.", "Let's meet on Tuesday. Not Tuesday, Wednesday.", false),
            ("Book the Green Room for the review.", "Rooms: Blue Room, Green Room.", "Book the Blue Room for the review. Not the Blue Room, the Green Room.", true),
            ("The bug is in the Signup screen.", "Status: Login screen done.", "The bug is in the Login screen. Not that one, the Signup screen.", true),
            ("I tested it on the MacBook, and it froze.", "Devices: Mac Mini, MacBook.", "I tested it on the Mac Mini- oh, I mean on the MacBook, and it froze.", true),
        ] {
            try await replay(written, before: before, transcript: said, fallback: fallback)
        }
        try await replay("We meet to plan.", before: "Notes: Tuesday sync.",
                         transcript: "We meet on Tuesday, not Monday, to plan.", fallback: true)
        try await replay("Ask her to review it on Tuesday.", before: "Owner: Priya.",
                         transcript: "Ask Priya to review it on Monday, I mean, on Tuesday.", fallback: true)
        for (written, said) in [("We should ship it today, the tests are already green.", "We should ship it today, I mean, the tests are already green."),
                                ("It's a small change, sorry, we can ship it today.", "It's a small change, sorry, we can ship it today."),
                                ("We should ship it today, wait, the tests are already green.", "We should ship it today, wait, the tests are already green."),
                                ("Ship it today, or rather, the tests are green so we can.", "Ship it today, or rather, the tests are green so we can."),
                                ("We should ship it today, we already tested everything.", "We should ship it today, I mean, we already tested everything."),
                                ("It's a small change, it only touches two files.", "It's a small change, I mean, it only touches two files."),
                                ("I'm running late, sorry, I hit traffic on the highway.", "I'm running late, sorry, I hit traffic on the highway."),
                                ("It's a small change, so we can ship it today.", "It's a small change, I mean, so, we can ship it today."),
                                ("It's a small change, okay.", "It's a small change, I mean, okay."),
                                ("I'm running late, sorry, traffic is bad.", "I'm running late, sorry, traffic is bad."),
                                ("It's a small change, sorry, we're ready.", "It's a small change, sorry, we're ready."),
                                ("It's a small change, okay. Thanks.", "It's a small change, I mean, okay. Thanks."),
                                ("Send it to Priya, okay. Send it to Arun too.", "Send it to Priya, I mean, okay. Send it to Arun too."),
                                ("It's a small change, sorry, okay. Thanks.", "It's a small change, sorry, okay. Thanks."),
                                ("I'm running late, sorry, 5 minutes behind.", "I'm running late, sorry, five minutes behind."),
                                ("It's a small change, sorry, we're ready.", "It's a small change, sorry, we are ready."),
                                ("I'm running late, sorry, I'm stuck in traffic.", "I'm running late, sorry, I'm stuck in traffic."),
                                ("I can't go, sorry, I won't be back in time.", "I can't go, sorry, I won't be back in time."),
                                ("It's pretty small, it's only two files.", "It's pretty small, I mean, it's only two files."),
                                ("Step by step, take it one step at a time.", "Step by step, I mean, take it one step at a time.")] {
            try await replay(written, before: "Sounds good.", transcript: said)
        }
        let mean = "It's a small change, I mean, we can ship it today."
        try await replay("It's a small change, we can ship it today.",
                         before: "Thanks, that fixed the build.", transcript: mean)
        try await replay("Forward it to Arun.", before: "Priya has the file.",
                         transcript: "Send it to Priya, I mean, forward it to Arun.", fallback: true)
        try await replay("Arun should review it.", before: "Priya has the file.",
                         transcript: "Send it to Priya, I mean, Arun should review it.", fallback: true)
        try await replay("Arun should review it.", before: "Priya has the file.",
                         transcript: "Ask Priya to send it, I mean, Arun should review it.", fallback: true)
        for (written, said) in [("Tell her, we can ship it today.", "Tell Devika, I mean, we can ship it today."),
                                ("Tell her we need 5, we can order more tomorrow.", "Tell Devika we need five, I mean, we can order more tomorrow.")] {
            try await replay(written, before: "Hi Devika, thanks for the draft.", transcript: said, fallback: true)
        }
        try await replay("Tell her it's a small change, we can ship it today.",
                         before: "Hi Devika, thanks for the draft.",
                         transcript: "Tell Devika it's a small change, I mean, we can ship it today.", fallback: true)
        for (written, said) in [("Send it to Priya, send it to Arun.", "Send it to Priya, I mean, send it to Arun."),
                                ("Send it to Priya, send it to Arun on Monday.", "Send it to Priya, no, I mean, send it to Arun on Monday."),
                                ("So send it to Priya, send it to Arun on Monday.", "So send it to Priya, I mean, send it to Arun on Monday."),
                                ("I asked Priya, I asked Arun about it.", "I asked Priya, I mean, I asked Arun about it."),
                                ("It's on Monday, it's on Tuesday this week.", "It's on Monday, I mean, it's on Tuesday this week."),
                                ("Send it to Priya, forward it to Arun.", "Send it to Priya, I mean, forward it to Arun."),
                                ("Send it to Priya, forward it to Arun.", "Send it to Priya, sorry, forward it to Arun.")] {
            try await replay(written, before: "Priya has the file.", transcript: said, fallback: true)
        }
        try await replay("Tell her, no rush. Ask Arun.", before: "Hi Devika, thanks for the draft.",
                         transcript: "No, tell Devika, no rush. Send it to Priya, scratch that, ask Arun.", fallback: true)
        let chain = "Ask Raghav. No, scratch that, ask Imran."
        try await replay("Ask Raghav. Ask Imran.", before: field, transcript: chain, fallback: true)
        try await replay("Ask Imran.", before: field, transcript: chain, fallback: true)
        try await replay("Ask Raghav, ask Imran.", before: field,
                         transcript: "Ask Raghav, ok, scratch that, ask Imran.", fallback: true)
        for said in ["Did you check the logs? Actually no.", "Did you check the logs? Never mind.", "Tell Devika, sorry I'm late."] {
            try await replay(said, before: field, transcript: said)
        }
    }

    func testTidyKeepsDistinctNames() async throws {
        SettingsStore().setCleanupSource(.none)
        SettingsStore().setLocalSpeechLanguage("en-US")
        for term in ["Kiran", "Vaanya"] { _ = DictionaryStore().add(term: term, misspelling: nil) }
        for text in ["Karan and Harsh will meet Vanya Petrova.", "Ask Karen and Vanya to join.", "Ask Karan and Vanya to join."] {
            var input = TranscriptionResult(rawTranscript: text, cleanedTranscript: text, modelID: "universal-3-7")
            input.language = "en"
            let result = try await service.write(input, context: DictationContext())
            XCTAssertEqual(result.cleanedTranscript, text)
        }
    }

    func testTidyReadsNormalizedStackedNotes() async throws {
        let settings = SettingsStore()
        settings.setCleanupSource(.none)
        settings.setLocalSpeechLanguage("en-US")
        let raw = "Ask Hannah with two ends without the H to join."
        _ = DictionaryStore().add(term: "Hannah", misspelling: "Hanna")
        let digits = SpokenNumbers.digits(in: raw, language: "en")
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: digits, modelID: "cohere-transcribe-2-local")
        let result = try await service.write(input, context: DictationContext())
        XCTAssertEqual(result.cleanedTranscript, "Ask Hanna to join.")
        XCTAssertEqual(result.rawTranscript, raw)
        settings.setTidyStyle(.asSpoken)
        let literal = try await service.write(input, context: DictationContext())
        XCTAssertEqual(literal.cleanedTranscript, digits)
        _ = DictionaryStore().add(term: "Smith", misspelling: "Smyth")
        let spelled = "Ask Smyth, with a Y, to join."
        let local = TranscriptionResult(rawTranscript: spelled, cleanedTranscript: spelled, modelID: "cohere-transcribe-2-local")
        let preserved = try await service.write(local, context: DictationContext())
        XCTAssertEqual(preserved.cleanedTranscript, spelled)
        settings.setTidyStyle(.messages)
        let swap = "Ask Priya, I mean Arun."
        let message = TranscriptionResult(rawTranscript: swap, cleanedTranscript: swap, modelID: "cohere-transcribe-2-local")
        let styled = try await service.write(message, context: DictationContext())
        XCTAssertEqual(styled.cleanedTranscript, "ask Arun")
    }

    func testTidyAsSpokenProtectsResolvedNameAfterWriterRejection() async throws {
        SettingsStore().setCleanupSource(.cloud)
        SettingsStore().setTidyStyle(.asSpoken)
        _ = DictionaryStore().add(term: "Hannah", misspelling: "Hanna")
        let raw = "Ask Hannah with two Ns without the H to join."
        for model in ["universal-3-7", "cohere-transcribe-2-local"] {
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: model)
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in ("Ask Hannah to join.", .sameLine) }
            }
            XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice)
            XCTAssertEqual(result.cleanedTranscript, "Ask Hanna to join.", model)
            XCTAssertEqual(result.rawTranscript, raw)
        }

        _ = DictionaryStore().add(term: "Smith", misspelling: "Smyth")
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "Draft ready.", after: ""))
        let text = "Please ask Smyth, with a Y, to send the report before lunch."
        let input = TranscriptionResult(rawTranscript: text, cleanedTranscript: text, modelID: "universal-3-7")
        let retry = expectation(description: "Retry without the field")
        let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { prompt, _, deadline in
                if deadline == 15 {
                    XCTAssertTrue(prompt.contains("Draft ready."))
                    return ("Smyth.", .sameLine)
                }
                XCTAssertEqual(deadline, 8)
                XCTAssertFalse(prompt.contains("Draft ready."))
                retry.fulfill()
                return ("Please ask Smith to send the report before lunch.", .sameLine)
            }
        }
        await fulfillment(of: [retry], timeout: 1)
        XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice)
        XCTAssertEqual(result.cleanedTranscript, text)
    }

    func testTidyProtectsTheScreenSpellingFromDictionaryChanges() async throws {
        SettingsStore().setCleanupSource(.none)
        SettingsStore().setScreenContextEnabled(true)
        let raw = "WMIR, web with 2 Bs, dot west. Ask Dock to join. Open Webb."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "cohere-transcribe-2-local")
        let context = DictationContext(screen: ScreenTextCapture(["WMIR Webb Dock West"]))
        _ = DictionaryStore().add(term: "Web", misspelling: nil)
        _ = DictionaryStore().add(term: "Doc", misspelling: "Dock")
        let result = try await service.write(input, context: context)
        XCTAssertEqual(result.cleanedTranscript, "WMIR Webb Dock West. Ask Doc to join. Open Web.")
    }

    func testTidyReadsScreenPhraseAcrossPauses() async throws {
        SettingsStore().setCleanupSource(.none)
        SettingsStore().setScreenContextEnabled(true)
        let station = "WMIR Webb Dock West"
        let context = DictationContext(screen: ScreenTextCapture([station, "KXLU Webb Harbor East"]))
        for text in ["wmirweb with 2 Bs, .west.", "wmirweb with 2 Bs dot west.", "wmir, web with 2 Bs, .west.",
                     "WMIR, web with 2 Bs, dot west.", "wmirweb with 2 Bs, doc West.", "WMIR Web with two B's Doc West."] {
            let model = text.hasPrefix("WMIR Web") ? "cohere-transcribe-2-local" : "universal-3-7"
            var input = TranscriptionResult(rawTranscript: text, cleanedTranscript: text, modelID: model)
            input.language = "en"
            let result = try await service.write(input, context: context)
            XCTAssertEqual(result.cleanedTranscript, station + ".", text)
        }
        let raw = "wmirweb with 2 Bs, .west."
        for shown in [["KXLU Webb Harbor East"], [station, "WMIR Webb Dot West"], ["WMIR Webb", "Dock West"]] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: shown), raw)
        }
        for text in ["Spell wmirweb with 2 Bs, .west.", "wmirweb with 2 Bs, .west.com", "wmiweb with 2 Bs dot west."] {
            XCTAssertEqual(PromptV1.withShownSpellings(text, shown: [station]), text)
        }
    }

    func testOutputScriptFollowsSelectedLanguageAndWriter() throws {
        let settings = SettingsStore()
        settings.setDictationSource(.cloud)
        settings.setCloudProvider(.assemblyAI)
        settings.setOutputScript(.roman)
        for code in ["ta", "en", "es", "auto", "ja", "ta"] {
            settings.setDictationLanguage(try XCTUnwrap(DictationLanguage.all.first { $0.id == code }))
            let expected: OutputScript? = code == "ta" || code == "ja" ? .roman : nil
            XCTAssertEqual(settings.availableOutputScript, expected, code)
            XCTAssertEqual(DictationContext().outputScript, expected ?? .native, code)
        }
        settings.setCloudProvider(.gemini)
        settings.setGeminiDictationMode(.smart)
        XCTAssertNil(settings.availableOutputScript)
        XCTAssertEqual(DictationContext().outputScript, .native)
        settings.setGeminiDictationMode(.writer)
        XCTAssertEqual(DictationContext().outputScript, .roman)
    }

    func testCohereOutputScriptUsesModelLanguageAndRequiresWriterKey() throws {
        let settings = SettingsStore()
        settings.setDictationSource(.onDevice)
        try XCTSkipUnless(settings.localTranscriptionEnabled)
        settings.setCleanupSource(.cloud)
        settings.setDictationLanguage(.english)
        settings.setLocalSpeechLanguage("el-GR")
        XCTAssertEqual(settings.availableOutputScript(hasModelKey: true), .native)
        settings.setOutputScript(.roman)
        XCTAssertEqual(settings.availableOutputScript(hasModelKey: true), .roman)
        XCTAssertNil(settings.availableOutputScript(hasModelKey: false))
        settings.setCleanupSource(.none)
        XCTAssertNil(settings.availableOutputScript(hasModelKey: true))
        XCTAssertEqual(DictationContext().outputScript, .native)
        settings.setCleanupSource(.cloud)
        settings.setDictationLanguage(try XCTUnwrap(DictationLanguage.all.first { $0.id == "ta" }))
        for code in ["auto", "en-US", "es-ES"] {
            settings.setLocalSpeechLanguage(code)
            XCTAssertNil(settings.availableOutputScript(hasModelKey: true), code)
        }
    }

    func testOutputScriptChangesOnlyOneWriterRule() throws {
        let raw = "நாளை meeting இருக்கு."
        let original = [PromptV1.rules, PromptV1.examples, PromptV1.layoutReminder,
                        PromptV1.transcriptSection(raw), PromptV1.answerFormat].joined(separator: "\n\n")
        XCTAssertEqual(Array(PromptV1.dictationPrompt(transcript: raw).utf8), Array(original.utf8))
        let settings = SettingsStore()
        settings.setDictationSource(.cloud)
        settings.setCloudProvider(.assemblyAI)
        settings.setDictationLanguage(try XCTUnwrap(DictationLanguage.all.first { $0.id == "ta" }))
        XCTAssertEqual(settings.outputScript, .native)
        let native = service.dictationPrompt(context: DictationContext(), transcript: raw)
        settings.setOutputScript(.roman)
        let roman = DictationContext()
        settings.setOutputScript(.native)
        XCTAssertEqual(Array(service.dictationPrompt(context: DictationContext(), transcript: raw).utf8), Array(native.utf8))
        let rule = "Transliterate CLEAN into Roman letters. This overrides keeping words exactly as spoken, writing each language in its own script and the ban on transliteration. Even if the text needs no other edits, spell each non-Latin word by sound, the casual way people type it in chat, without accents or diacritics. Keep the words in order and keep the punctuation. Keep English words in English as spoken. Never translate any word into English or another language."
        let expected = native.replacingOccurrences(of: PromptV1.answerFormat, with: rule + "\n\n" + PromptV1.answerFormat)
        let prompt = service.dictationPrompt(context: roman, transcript: raw)
        XCTAssertTrue(prompt.utf8.elementsEqual(expected.utf8), "Expected only the Roman letters rule before the answer format")
        let field = SurroundingText(before: "Ask Priya", after: "")
        XCTAssertTrue(service.dictationPrompt(context: roman, transcript: raw, field: field).contains("<field>Ask Priya</field>"))
        XCTAssertFalse(prompt.contains(PromptV1.fieldBeforeLabel))
    }

    func testRomanLettersDoNotRewriteWithWritingOff() async throws {
        let settings = SettingsStore()
        settings.setCleanupSource(.none)
        let raw = "நாளை meeting இருக்கு."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "cohere-transcribe-2-local")
        let native = try await service.write(input, context: DictationContext())
        settings.setOutputScript(.roman)
        let roman = try await service.write(input, context: DictationContext())
        XCTAssertEqual(roman.cleanedTranscript, native.cleanedTranscript)
        XCTAssertTrue(roman.cleanedTranscript.contains("நாளை"))
    }

    /// With AssemblyAI writing off, an on-device transcript is tidied on the
    /// device, never sent to the network, and the Dictionary still fixes it,
    /// sound-alike spellings included.
    func testWritingOffKeepsTranscriptAndAppliesDictionary() async throws {
        SettingsStore().setCleanupSource(.none)
        SettingsStore().setLocalSpeechLanguage("en-US")
        _ = DictionaryStore().add(term: "Srini", misspelling: "Sreenie")
        _ = DictionaryStore().add(term: "Stacey", misspelling: nil)
        let transcript = TranscriptionResult(rawTranscript: "ping sreenie on Slack", cleanedTranscript: "Ping Sreenie and Stacy on Slack.",
                                             modelID: "cohere-transcribe-2-local")
        let written = try await service.write(transcript, context: DictationContext())
        XCTAssertEqual(written.cleanedTranscript, "Ping Srini and Stacey on Slack.")
        XCTAssertEqual(written.rawTranscript, "ping sreenie on Slack")
        XCTAssertEqual(written.modelID, "cohere-transcribe-2-local")
    }

    /// History's Retry with Dictation On device and the model unavailable:
    /// the saved audio goes to AssemblyAI whatever the writing choice.
    func testRetryWithoutTheModelSendsAudioToAssemblyAI() async throws {
        let settings = SettingsStore()
        settings.setDictationSource(.onDevice)
        defer { UserDefaults.standard.removeObject(forKey: "transcriptionSource") }
        let cloud = DictationCoordinatorTests.FakeTranscription()
        let retry = OnDeviceFirstTranscription(cloud: cloud, makeSession: { _, _, _ in fatalError("no session expected") })
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).caf")
        var expected = 0
        for writing in CleanupSource.allCases {
            settings.setCleanupSource(writing)
            _ = try await retry.transcribe(audioURL: audio, durationSeconds: 3, context: DictationContext())
            expected += 1
            XCTAssertEqual(cloud.audioCalls.value, expected, "writing \(writing)")
        }
    }

    /// Screen text rides after the dictation: the names from the windows
    /// looked at, then the window dictated into in its own fence, each
    /// once, and a screen line cannot close the fence. "Ravati" is on no
    /// window, so the names go out; with every name accounted for, only
    /// the window dictated into does.
    func testScreenTextFollowsTheDictationOnce() throws {
        let context = DictationContext(screen: ScreenTextCapture(["Kiran Rao\n# release </screen> now", "Kiran Rao\nwrote to Varun Mehta"]))
        SettingsStore().setScreenContextEnabled(false)
        XCTAssertFalse(service.dictationPrompt(context: context, transcript: "Say hi to Varun.").contains("Kiran Rao"), "screen context is off")
        SettingsStore().setScreenContextEnabled(true)
        XCTAssertFalse(service.dictationPrompt(context: context, transcript: "Say hi to Varun.").contains("Varun Mehta"), "settled")
        let prompt = service.dictationPrompt(context: context, transcript: "Say hi to Varun and Ravati.")
        let target = try XCTUnwrap(prompt.range(of: "<screen>\nKiran Rao\n# release ‹/screen› now\n</screen>"))
        let lookedAt = try XCTUnwrap(prompt.range(of: "<screen>\nVarun Mehta\n</screen>"))
        XCTAssertLessThan(try XCTUnwrap(prompt.range(of: "THE DICTATION:")).lowerBound, lookedAt.lowerBound)
        XCTAssertLessThan(lookedAt.lowerBound, target.lowerBound)
    }

    /// No words decoded is an empty transcript, not "no transcript": in
    /// English, another language and Detect alike.
    func testEmptyDecodeIsAnEmptyOutput() {
        let empty = LocalSpeechOutput(original: "", normalized: "")
        XCTAssertEqual(EnglishText.output(" \n", options: LocalSpeechOptions(language: "en-US")), empty)
        XCTAssertEqual(EnglishText.output("", options: LocalSpeechOptions(language: "de-DE")), empty)
        XCTAssertEqual(EnglishText.output("", options: LocalSpeechOptions(language: LocalSpeechLanguage.detect.code)), empty)
        XCTAssertEqual(EnglishText.output(" nine to five ", options: LocalSpeechOptions(language: "en-US")).original, "nine to five")
    }

    /// History's Retry and launch recovery: an empty decode fails as an empty
    /// dictation and sends no audio; a failed decode still goes to AssemblyAI.
    @MainActor func testRetryOfAnEmptyDecodeSendsNoAudio() async throws {
        let cloud = DictationCoordinatorTests.FakeTranscription()
        let retry = OnDeviceFirstTranscription(cloud: cloud, makeSession: { _, _, _ in NoSession() })
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("retry-\(UUID()).caf")
        let empty = DictationCoordinatorTests.decoding(EnglishText.output("", options: LocalSpeechOptions()))
        do {
            _ = try await retry.transcribe(audioURL: audio, durationSeconds: 1, frames: 16_000,
                                           context: DictationContext(), start: .started(empty))
            XCTFail("expected emptyTranscript")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .emptyTranscript)
        }
        XCTAssertEqual(cloud.audioCalls.value, 0, "an empty decode must not upload the recording")

        let failed = DictationCoordinatorTests.decoding(nil)
        _ = try await retry.transcribe(audioURL: audio, durationSeconds: 1, frames: 16_000,
                                       context: DictationContext(), start: .started(failed))
        XCTAssertEqual(cloud.audioCalls.value, 1)
    }

    /// A decode with no words is an empty dictation, judged by the
    /// coordinator like an empty AssemblyAI transcript, not an empty insert.
    func testEmptyTranscriptIsAnEmptyDictation() async {
        let transcript = TranscriptionResult(rawTranscript: "", cleanedTranscript: "  ", modelID: "cohere-transcribe-2-nano-local")
        do {
            _ = try await service.write(transcript, context: DictationContext())
            XCTFail("expected emptyTranscript")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .emptyTranscript)
        }
    }

    /// A Mac with 16 GB or more gets the full model; 8 GB gets Nano.
    func testMacMemoryPicksTheModel() {
        XCTAssertEqual(LocalSpeechModel.suggested(physicalMemory: 8 << 30), .cohereTranscribe2Nano)
        XCTAssertEqual(LocalSpeechModel.suggested(physicalMemory: 16 << 30), .cohereTranscribe2)
        XCTAssertEqual(LocalSpeechModel.suggested(physicalMemory: 32 << 30), .cohereTranscribe2)
    }

    /// A model chosen in an earlier build reads as this device's suggested
    /// Cohere model, and a language Cohere lacks reads as English.
    func testRetiredChoicesReadAsCohere() {
        for retired in ["parakeet", "fluidSpeechPro", "nemotron"] {
            UserDefaults.standard.set(retired, forKey: "onDeviceSpeechModel")
            XCTAssertEqual(SettingsStore().localSpeechModel, LocalSpeechModel.suggested)
        }
        UserDefaults.standard.set("sv-SE", forKey: "onDeviceSpeechLanguage")
        XCTAssertEqual(SettingsStore().localSpeechLanguage.code, "en-US")
        UserDefaults.standard.set("ja-JP", forKey: "onDeviceSpeechLanguage")
        XCTAssertEqual(SettingsStore().localSpeechLanguage.cohereCode, "ja")
    }

    /// Detect is a stored choice, and what the dictation reads as decides the
    /// English-only formatting.
    func testDetectKeepsItsChoiceAndReadsTheTranscriptsLanguage() {
        UserDefaults.standard.set("auto", forKey: "onDeviceSpeechLanguage")
        XCTAssertEqual(SettingsStore().localSpeechLanguage, .detect)
        XCTAssertEqual(LocalSpeechLanguage.detected(in: "Can you send the invoice to the client before lunch tomorrow?"), "en")
        XCTAssertEqual(LocalSpeechLanguage.detected(in: "Peux-tu envoyer la facture au client avant le déjeuner demain ?"), "fr")
        XCTAssertEqual(LocalSpeechLanguage.detected(in: "明日の昼までに請求書を送ってください。"), "ja")
        UserDefaults.standard.set("en-US", forKey: "onDeviceSpeechLanguage")
    }

    /// iPhone's check before a load, as in Hex: 1,000 MiB free or more loads,
    /// less (0 included) does not, and nil (the Mac and the Simulator, no
    /// limit) always loads. A model that isn't downloaded is reported as
    /// unavailable, never as a memory problem, however little is free.
    @MainActor func testTooLittleMemorySkipsTheModel() {
        XCTAssertTrue(LocalTranscriber.hasRoomToLoad(available: nil))
        XCTAssertFalse(LocalTranscriber.hasRoomToLoad(available: 0))
        XCTAssertFalse(LocalTranscriber.hasRoomToLoad(available: 999 << 20))
        XCTAssertTrue(LocalTranscriber.hasRoomToLoad(available: 1_000 << 20))

        SettingsStore().setDictationSource(.onDevice)
        defer { UserDefaults.standard.removeObject(forKey: "transcriptionSource") }
        // The store's first access schedules cleanup of its real folder; make
        // that happen before the empty root stands in, so the cleanup never
        // outlives the override and reads the real folder by mistake.
        _ = LocalModelStore.store(for: SettingsStore().localSpeechModel)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        FileLayout.overrideRoot = root
        defer { FileLayout.overrideRoot = nil }
        var memoryEvents = 0
        LocalTranscriber.onLoadEvent = { if case .notEnoughMemory = $0 { memoryEvents += 1 } }
        defer { LocalTranscriber.onLoadEvent = nil }
        let start = LocalTranscriber.makeFromSettings(
            audioURL: FileManager.default.temporaryDirectory, cloudOnColdLoad: true, freeMemory: 700 << 20,
            makeSession: { _, _, _ in NoSession() }
        )
        guard case .unavailable = start else { return XCTFail("expected unavailable, got \(start)") }
        XCTAssertEqual(memoryEvents, 0)
    }

    /// A speaker-model download that failed (offline, say) is tried again by
    /// the next meeting instead of skipping speakers until a relaunch, and
    /// its row stays in Settings with Retry.
    @MainActor func testAFailedSpeakerModelDownloadIsTriedAgainByTheNextMeeting() async throws {
        let store = LocalModelStore.speakerDiarizer
        try XCTSkipIf(store.state == .unsupported, "no on-device models here")
        XCTAssertTrue(LocalModelRow.isVisible(.failed("offline"), offered: false))
        // A file where the data folder should be: every download fails at once, with no network.
        let blocked = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: blocked)
        FileLayout.overrideRoot = blocked
        defer {
            FileLayout.overrideRoot = nil
            try? FileManager.default.removeItem(at: blocked)
        }
        _ = store.canAcquire() // a model on the real disk reads as not downloaded here
        store.download()
        for _ in 0..<100 where !isFailed(store.state) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(isFailed(store.state), "\(store.state)")

        var states: [LocalModelState] = []
        let watch = store.$state.sink { states.append($0) }
        defer { watch.cancel() }
        let nextMeeting = MeetingEngine.farSideDiarizer { _ in
            XCTFail("no model to run")
            throw CancellationError()
        }
        let heard = try await nextMeeting(blocked)

        XCTAssertNil(heard)
        XCTAssertTrue(states.contains { if case .downloading = $0 { return true } else { return false } }, "\(states)")
    }

    private func isFailed(_ state: LocalModelState) -> Bool {
        if case .failed = state { return true } else { return false }
    }

    /// Launch cleanup deletes the retired models' folders, keeps the Cohere
    /// and diarizer folders, and asks for a replacement download only when a
    /// downloaded (verified) retired speech model was there.
    func testRetiredModelsAreRemoved() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        FileLayout.overrideRoot = root
        LocalModelStore.replacementDue = false
        defer {
            FileLayout.overrideRoot = nil
            LocalModelStore.replacementDue = false
            try? FileManager.default.removeItem(at: root)
        }
        let models = root.appendingPathComponent("Models", isDirectory: true)
        func make(_ name: String) throws {
            try FileManager.default.createDirectory(at: models.appendingPathComponent("\(name)/rev", isDirectory: true),
                                                    withIntermediateDirectories: true)
        }
        try ["english-tools", "cohere-transcribe-2-nano-gguf", "cohere-transcribe-2-gguf", "speaker-diarization-community-1"].forEach(make)
        XCTAssertFalse(FileLayout.removeRetiredModels(), "the English tools alone need no replacement")
        try make("parakeet-v3")
        XCTAssertFalse(FileLayout.removeRetiredModels(), "a cancelled download left no model to replace")
        XCTAssertFalse(LocalModelStore.replacementDue)
        try ["parakeet-v3", "fluid-speech-pro"].forEach(make)
        FileManager.default.createFile(atPath: models.appendingPathComponent("fluid-speech-pro/rev/.verified").path, contents: Data())
        XCTAssertTrue(FileLayout.removeRetiredModels())
        // Recorded by the deletion itself, so a launch killed right after it
        // still downloads the replacement next time.
        XCTAssertTrue(LocalModelStore.replacementDue)
        let left = try FileManager.default.contentsOfDirectory(atPath: models.path).sorted()
        XCTAssertEqual(left, ["cohere-transcribe-2-gguf", "cohere-transcribe-2-nano-gguf", "speaker-diarization-community-1"])
        XCTAssertFalse(FileLayout.removeRetiredModels(), "a second launch finds nothing to replace")

        let nano = LocalModelManifest.cohereTranscribe2NanoCoreML
        try make(nano.directoryName)
        let kept = (left + [nano.directoryName]).sorted()
        for downloaded in ["cohere-transcribe-2", "cohere-transcribe-2-nano"] {
            LocalModelStore.replacementDue = false
            try ["cohere-transcribe-2", "cohere-transcribe-2-nano"].forEach(make)
            FileManager.default.createFile(atPath: models.appendingPathComponent("\(downloaded)/rev/.verified").path, contents: Data())
            XCTAssertTrue(FileLayout.removeRetiredModels(), downloaded)
            XCTAssertTrue(LocalModelStore.replacementDue, downloaded)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: models.path).sorted(), kept)
        }
        LocalModelStore.replacementDue = false
        XCTAssertFalse(FileLayout.removeRetiredModels())
        XCTAssertFalse(LocalModelStore.replacementDue)
    }

    func testNanoDownloadsNeuralEngineSafeExports() {
        let nano = LocalModelManifest.cohereTranscribe2NanoCoreML
        let paths = nano.files.map { nano.remoteURL(for: $0).path }
        let prefix = "/FluidInference/cohere-transcribe-2.0-nano-coreml/resolve/98f452ae43451bd13c66d9a9ef697f439c5e8a61/q8/"
        let parts = ["analytics/coremldata.bin", "coremldata.bin", "metadata.json", "model.mil", "weights/weight.bin"]
        let bundles = ["cohere_encoder_v3.mlmodelc", "cohere_decoder_cache_external_v4.mlmodelc"]
        let expected = bundles.flatMap { bundle in parts.map { prefix + bundle + "/" + $0 } }
        XCTAssertEqual(paths.sorted(), (expected + [prefix + "vocab.json"]).sorted())
        XCTAssertEqual(nano.totalBytes, 529_766_194)
    }

    #if os(macOS)
    /// The Mac downloads Handy's Q8_0 GGUFs, one file each, into folders of
    /// their own; a stored choice of the full model still reads as it.
    func testMacUsesHandyGGUFs() {
        XCTAssertEqual(LocalSpeechModel.available, [.cohereTranscribe2Nano, .cohereTranscribe2])
        XCTAssertEqual(LocalSpeechModel.cohereTranscribe2.manifest.files.map(\.path), ["cohere-transcribe-2.0-Q8_0.gguf"])
        XCTAssertEqual(LocalSpeechModel.cohereTranscribe2.manifest.totalBytes, 2_352_361_856)
        XCTAssertEqual(LocalSpeechModel.cohereTranscribe2Nano.manifest.directoryName, "cohere-transcribe-2-nano-gguf")
        XCTAssertEqual(LocalSpeechModel.cohereTranscribe2Nano.manifest.remoteURL(for: LocalSpeechModel.cohereTranscribe2Nano.manifest.files[0]).absoluteString,
                       "https://huggingface.co/handy-computer/cohere-transcribe-2.0-nano-gguf/resolve/e964315c3683c5c767418452ccce0819f455ac11/cohere-transcribe-2.0-nano-Q8_0.gguf")
        UserDefaults.standard.set("cohereTranscribe2", forKey: "onDeviceSpeechModel")
        XCTAssertEqual(SettingsStore().localSpeechModel, .cohereTranscribe2)
        UserDefaults.standard.removeObject(forKey: "onDeviceSpeechModel")
    }
    #else
    /// iPhone and iPad offer only Core ML Nano; a stored full-model choice
    /// reads as Nano.
    func testIOSUsesCoreMLNano() {
        XCTAssertEqual(LocalSpeechModel.available, [.cohereTranscribe2Nano])
        XCTAssertEqual(LocalSpeechModel.cohereTranscribe2Nano.manifest.directoryName, LocalModelManifest.cohereTranscribe2NanoCoreML.directoryName)
        UserDefaults.standard.set("cohereTranscribe2", forKey: "onDeviceSpeechModel")
        XCTAssertEqual(SettingsStore().localSpeechModel, .cohereTranscribe2Nano)
        UserDefaults.standard.removeObject(forKey: "onDeviceSpeechModel")
    }
    #endif

    /// Writing Off tidies in the chosen style, after the spoken marks and
    /// before nothing else: the Dictionary's spelling lands inside a styled
    /// list, a transcript of only "um" and "uh" is an empty dictation, and
    /// "As spoken" keeps every word.
    func testWritingOffTidiesInTheChosenStyle() async throws {
        let settings = SettingsStore()
        settings.setCleanupSource(.none)
        settings.setLocalSpeechLanguage("en-US")
        _ = DictionaryStore().add(term: "Srini", misspelling: "Sreenie")
        func written(_ text: String) async throws -> String {
            try await service.write(TranscriptionResult(rawTranscript: text, cleanedTranscript: text, modelID: "cohere-transcribe-2-nano-local"),
                                    context: DictationContext()).cleanedTranscript
        }
        settings.setTidyStyle(.lists)
        let list = try await written("Um, so, first, call Sreenie. And then book the flights exclamation mark")
        XCTAssertEqual(list, "- Call Srini\n- Book the flights!")
        settings.setTidyStyle(.messages)
        let message = try await written("Yeah, I'll ping Sreenie, new line, thanks.")
        XCTAssertEqual(message, "yeah i'll ping Srini\nthanks.")
        settings.setTidyStyle(.asSpoken)
        let spoken = try await written("um ping Sreenie comma")
        XCTAssertEqual(spoken, "um ping Srini comma")
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "Can you send me", after: ""))
        let context = DictationContext(focusedField: field)
        let text = "Can you send me the file?"
        let input = TranscriptionResult(rawTranscript: text, cleanedTranscript: text, modelID: "cohere-transcribe-2-nano-local")
        let literal = try await service.write(input, context: context)
        XCTAssertEqual(literal.cleanedTranscript, text)
        settings.setTidyStyle(.sentences)
        let continuation = try await service.write(input, context: context)
        XCTAssertEqual(continuation.cleanedTranscript, "the file?")
        do {
            _ = try await written("Um, uh.")
            XCTFail("expected emptyTranscript")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .emptyTranscript)
        }
    }

    /// On device writing, retired after 0.7.15, reads as Off: a local-only
    /// choice never starts sending text to AssemblyAI.
    func testRetiredOnDeviceWritingReadsAsOff() {
        UserDefaults.standard.set("onDevice", forKey: "cleanupSource")
        XCTAssertEqual(SettingsStore().cleanupSource, CleanupSource.none)
        UserDefaults.standard.removeObject(forKey: "cleanupSource")
        // Unchosen, it follows whether a key is in use.
        XCTAssertEqual(SettingsStore().cleanupSource, KeychainStore.hasModelKey ? .cloud : CleanupSource.none)
    }

    /// Someone who had set meetings to On device is told once, on their first
    /// recording, that meetings now go to AssemblyAI; a cloud choice says nothing.
    func testRetiredOnDeviceMeetingChoiceIsReportedOnce() {
        UserDefaults.standard.set("onDevice", forKey: "meetingTranscriptionSource")
        XCTAssertTrue(SettingsStore().takeRetiredOnDeviceMeetingChoice())
        XCTAssertFalse(SettingsStore().takeRetiredOnDeviceMeetingChoice())
        UserDefaults.standard.set("gemini", forKey: "meetingTranscriptionSource")
        XCTAssertFalse(SettingsStore().takeRetiredOnDeviceMeetingChoice())
        UserDefaults.standard.removeObject(forKey: "meetingTranscriptionSource")
    }

    /// Core ML's prepared copies of the models (on the Mac, about 1 GB in
    /// `~/Library/Caches/io.blue.voiceiq.localspeech`) go when a model is
    /// deleted, and a launch with no model downloaded removes copies an older
    /// build left behind. While a model is downloaded, the launch keeps them.
    func testPreparedModelsGoWithTheModels() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        FileLayout.overrideRoot = root
        defer {
            FileLayout.overrideRoot = nil
            try? fileManager.removeItem(at: root)
        }
        let cache = LocalModelInstaller.preparedModelCache
        func prepare() throws {
            let bundle = cache.appendingPathComponent("com.apple.e5rt.e5bundlecache/25A1/model.bundle", isDirectory: true)
            try fileManager.createDirectory(at: bundle, withIntermediateDirectories: true)
            try Data("program".utf8).write(to: bundle.appendingPathComponent("main.e5"))
        }

        let manifest = LocalModelManifest.speakerDiarizer
        for file in manifest.files {
            let url = manifest.installDirectory.appendingPathComponent(file.path)
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            XCTAssertTrue(fileManager.createFile(atPath: url.path, contents: nil))
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(file.size))
            try handle.close()
        }
        try Data(manifest.revision.utf8).write(to: manifest.installDirectory.appendingPathComponent(LocalModelManifest.markerName))
        XCTAssertTrue(LocalModelInstaller.isInstalled(manifest))
        try prepare()

        LocalModelInstaller.removeUnusedPreparedModels()
        XCTAssertTrue(fileManager.fileExists(atPath: cache.path), "a downloaded model still uses its prepared copy")

        // What `LocalModelStore.deleteModel` runs. The store itself is a
        // singleton whose launch cleanup could reach the real folder once
        // the override is gone.
        try LocalModelInstaller.removeAll(manifest)
        XCTAssertFalse(fileManager.fileExists(atPath: manifest.rootDirectory.path))
        XCTAssertFalse(fileManager.fileExists(atPath: cache.path))

        try prepare()
        LocalModelInstaller.removeUnusedPreparedModels()
        XCTAssertFalse(fileManager.fileExists(atPath: cache.path))
    }
}

private actor NoSession: LocalSpeechSession {
    func load(from directory: URL) async -> Bool { false }
    func transcribe(framesWritten: Int64) async -> LocalSpeechOutput? { nil }
    func stop() async {}
}
