import XCTest
import VoiceIQBridge
@testable import VoiceIQCore

final class NeutralVoiceTests: XCTestCase {
    private let settings = SettingsStore()
    private let service = CloudTranscriptionService(clients: .keyless)
    private var saved: [(String, Any?)] = []

    override func setUp() {
        for key in ["neutralVoice", "dictionaryEntries", "dictionaryTombstones", "customWritingRules", "tidyStyle",
                    "outputScript", "dictationLanguage", "cloudProvider", "screenContextEnabled", "cleanupSource",
                    "transcriptionSource", "geminiDictationMode"] {
            saved.append((key, UserDefaults.standard.object(forKey: key)))
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
    }

    private func write(_ raw: String, answer: String, before: String = "") async throws -> String {
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: before, after: ""))
        let context = DictationContext(focusedField: field)
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "assemblyai")
        let result = try await service.write(input, context: context, onHeard: nil) { _ in
            { _, _, _ in (answer, .sameLine) }
        }
        XCTAssertNil(result.notice, raw)
        return result.cleanedTranscript
    }

    func testSameRequestAndOnlyWholeWordsChange() async throws {
        let raw = "I'm gonna ask Ada not to send 42 crates."
        let legacy = [PromptV1.rules, PromptV1.examples, PromptV1.layoutReminder,
                      PromptV1.transcriptSection(raw), PromptV1.answerFormat].joined(separator: "\n\n")
        XCTAssertTrue(PromptV1.dictationPrompt(transcript: raw).utf8.elementsEqual(legacy.utf8))
        XCTAssertFalse(settings.neutralVoice)
        let context = DictationContext()
        let expected = service.dictationPrompt(context: context, transcript: raw)
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "assemblyai")
        for enabled in [false, true, false] {
            settings.setNeutralVoice(enabled)
            let result = try await service.write(input, context: context, onHeard: nil) { _ in
                { prompt, _, _ in
                    XCTAssertTrue(prompt.utf8.elementsEqual(expected.utf8))
                    return (raw, .sameLine)
                }
            }
            XCTAssertEqual(result.cleanedTranscript, enabled ? "I am gonna ask Ada not to send 42 crates." : raw)
        }
        settings.setNeutralVoice(true)
        let contractions = "We’re ready. I've checked, you're sure it isn't late. We didn't leave. We gotta cancel. I wanna coffee."
        let plain = try await write(contractions, answer: contractions)
        XCTAssertEqual(plain, "We are ready. I have checked, you are sure it isn't late. We didn't leave. We gotta cancel. I wanna coffee.")
        settings.setTidyStyle(.asSpoken)
        let unchanged = try await write(raw, answer: raw)
        XCTAssertEqual(unchanged, raw)
        settings.setTidyStyle(.sentences)
        settings.setNeutralVoice(false)
        let off = try await service.write(input, context: context, onHeard: nil) { _ in nil }
        XCTAssertEqual(off.cleanedTranscript, "I'm going to ask Ada not to send 42 crates.")
        settings.setNeutralVoice(true)
        let on = try await service.write(input, context: context, onHeard: nil) { _ in nil }
        XCTAssertEqual(on.cleanedTranscript, off.cleanedTranscript)
    }

    func testNegativeQuestionsKeepTheirWordOrder() async throws {
        settings.setNeutralVoice(true)
        for question in ["Can't you call?", "aren't we?", "It's fine, isn't it.", "Can't Priya call?",
                         "Why won't they answer?", "We can't call?", "Can’t Priya call."] {
            let result = try await write(question, answer: question)
            XCTAssertEqual(result, question)
        }
        for text in ["Don't the people in the U.S. agree?", "Isn't the call at 3:30 today?",
                     "Isn't the price 3.50 today?", "Doesn't example.com work?", "Isn't the view lovely!",
                     "We can't call.", "Lemme and Nope. Yeah, yep, nope, gonna, lemme."] {
            XCTAssertEqual(NeutralVoice.apply(to: text, protected: []), text)
        }
    }

    func testProseBoundariesAndCapitalization() {
        for (text, expected) in [
            ("let them know we're ready; they'll come.", "let them know we are ready; they will come."),
            ("from here <west> you're close.", "from here <west> you are close."),
            ("In the '90s\nwe're here.", "In the '90s\nwe are here."),
            ("The parents' notes say they've left.", "The parents' notes say they have left."),
            ("“The parents’ notes say we’re here.”", "“The parents’ notes say we’re here.”"),
            ("(We're ready) [you've seen]—they're here.", "(We are ready) [you have seen]—they are here."),
            ("Read We're Here and THEY'LL Stay.", "Read We're Here and THEY'LL Stay."),
            ("I'll go. You've seen it. We'll call. They'll stay.", "I will go. You have seen it. We will call. They will stay."),
            ("We've heard you'll join.", "We have heard you will join."),
        ] {
            XCTAssertEqual(NeutralVoice.apply(to: text, protected: []), expected, text)
        }
    }

    func testDictionaryProtectsOnlyMatchingSpans() {
        let text = "We’re Here Studio says we're ready. We’re Here Studio agrees."
        XCTAssertEqual(NeutralVoice.apply(to: text, protected: ["We're Here Studio"]),
                       "We’re Here Studio says we are ready. We’re Here Studio agrees.")
    }

    func testFinalSpellingsCorrectionsAndLayout() async throws {
        settings.setNeutralVoice(true)
        DictionaryStore().add(term: "Lakshmi", misspelling: "Laxmi")
        let name = try await write("I'll call Laxmi tomorrow.", answer: "I'll call Laxmi tomorrow.")
        XCTAssertEqual(name, "I will call Lakshmi tomorrow.")
        let spelled = try await write("I'll ask Smith with a Y tomorrow.", answer: "I'll ask Smyth tomorrow.")
        XCTAssertEqual(spelled, "I will ask Smyth tomorrow.")
        let corrected = try await write("Please ask Priya, I mean Laxmi to call Maya today.",
                                        answer: "Please ask Lakshmi to call Maya today.", before: "Priya and Lakshmy.")
        XCTAssertEqual(corrected, "Please ask Lakshmi to call Maya today.")
        let item = try await write("Three, rent a car.", answer: "Rent a car.", before: "2. Reserve the hotel.")
        XCTAssertEqual(item, "3. Rent a car.")
        let list = try await write("Call Ada. Book the flights.", answer: "1. Call Ada.\n2. Book the flights.")
        XCTAssertEqual(list, "1. Call Ada.\n2. Book the flights.")
        let marks = try await write("Hello comma Ada new line I'll call period", answer: "Hello, Ada\nI'll call.")
        XCTAssertEqual(marks, "Hello, Ada\nI will call.")
    }

    func testWriterAmountsAndSignsStayIntact() async throws {
        settings.setNeutralVoice(true)
        settings.setDictationLanguage(try XCTUnwrap(DictationLanguage.all.first { $0.id == "auto" }))
        let raw = "I'll pay eighty euros, 5 dollars and nine pounds fifty for two boxes in forty two minutes."
        let result = try await write(raw, answer: "I'll pay €80, $5 and £9.50 for two boxes in 42 minutes.")
        XCTAssertEqual(result, "I will pay €80, $5 and £9.50 for two boxes in 42 minutes.")
        settings.setDictationLanguage(.english)
        let amounts = try await write("I'll send three thousand crates at 12 percent off.", answer: "I'll send 3,000 crates at 12% off.")
        XCTAssertEqual(amounts, "I will send 3,000 crates at 12% off.")
        let signs = "I'll keep −5, -6, ₹600, $12.50 and €12,50 — today."
        let kept = try await write(signs, answer: signs)
        XCTAssertEqual(kept, "I will keep −5, -6, ₹600, $12.50 and €12,50 — today.")
    }

    func testLiteralSpansAndDictionaryStayIntact() async throws {
        settings.setNeutralVoice(true)
        DictionaryStore().add(term: "Gonna Studio")
        let literal = "Gonna Studio said “I'm gonna go” and \"we're ready\". Visit https://example.com/(we're) or `echo we're`."
        let text = try await write("I'll call. " + literal, answer: "I'll call. " + literal)
        XCTAssertEqual(text, "I will call. " + literal)
        let code = "Use this:\n```swift\nwe're ready\n```\nnot_we're we're@example.org we're.com we're-2 we're2"
        let result = try await write(code, answer: code)
        XCTAssertEqual(result, code)
        let wrapped = try await write("\"I'm ready.\"", answer: "\"I'm ready.\"")
        XCTAssertEqual(wrapped, "I'm ready.")
    }

    func testSyncedPreferenceRoundTrips() throws {
        let shared = try XCTUnwrap(SharedSetting.both.first { $0.key == "neutralVoice" })
        shared.apply(.bool(true))
        XCTAssertTrue(settings.neutralVoice)
        settings.setNeutralVoice(false)
        XCTAssertEqual(shared.value, .bool(false))
    }
}
