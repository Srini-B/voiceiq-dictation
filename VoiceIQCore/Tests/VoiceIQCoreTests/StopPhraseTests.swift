import XCTest
@testable import VoiceIQCore

final class StopPhraseTests: XCTestCase {
    func testOnlyAFreshTurnCanStopRecording() throws {
        let command = try XCTUnwrap(StopPhrase("finish now"))
        var turns = FinalTurns()
        XCTAssertNil(turns.record(order: 1, text: "When will the race finish?", phrase: command))
        XCTAssertNil(turns.record(order: 2, text: "Now?", phrase: command))
        let stop = turns.record(order: 3, text: "Yes, finish now!", phrase: command)
        XCTAssertEqual(stop?.body, "When will the race finish? Now? Yes,")
        XCTAssertNil(turns.record(order: 3, text: "Yes, finish now!", phrase: command))
        XCTAssertNil(turns.record(order: 4, text: "", phrase: command))
        XCTAssertNil(turns.record(order: 0, text: "Finish now!", phrase: command))
        XCTAssertEqual(turns.transcript, "Finish now! When will the race finish? Now? Yes, finish now!")
    }

    func testCommandsDoNotSplitNamesCompoundsOrURLs() throws {
        for (word, text) in [("stop", "non-stop."), ("done", "well-done."), ("out", "take-out"),
                             ("end", "back-end"), ("Connor", "O'Connor"), ("Connor", "O’Connor"),
                             ("stop", "example.com/stop"), ("stop", "full_stop"), ("K", "U.K.")] {
            XCTAssertNil(try XCTUnwrap(StopPhrase(word)).removingSuffix(from: text), text)
        }
        let command = try XCTUnwrap(StopPhrase("café"))
        XCTAssertEqual(command.removingSuffix(from: "Send it—CAFE\u{301}!"), "Send it—")
    }

    func testQuoteStyleDoesNotChangeTheCommandOrRewriteTheBody() throws {
        let body = "O’Connor said “yes.”"
        for setting in ["that’s all", "that's all", "“that's all”", "\"that’s all\""] {
            let command = try XCTUnwrap(StopPhrase(setting))
            for spoken in ["That's all.", "THAT’S ALL!", "“That's all”", "\"That’s all\""] {
                XCTAssertEqual(command.removingSuffix(from: "\(body) \(spoken)"), body)
            }
            XCTAssertNil(command.removingSuffix(from: "That's all for now."))
        }
    }

    func testStopPhraseNeedsASeparatorOrItsOwnTurn() throws {
        let command = try XCTUnwrap(StopPhrase("停止"))
        XCTAssertEqual(command.removingSuffix(from: "停止。"), "")
        XCTAssertEqual(command.removingSuffix(from: "发送报告，停止。"), "发送报告，")
        XCTAssertEqual(command.removingSuffix(from: "レポートを送って 停止。"), "レポートを送って")
        XCTAssertNil(command.removingSuffix(from: "发送报告停止。"))
        XCTAssertNil(command.removingSuffix(from: "レポートを送って停止。"))
        XCTAssertNil(command.removingSuffix(from: "停止发送报告。"))
        XCTAssertNil(command.removingSuffix(from: "example.com/停止"))
        XCTAssertNil(try XCTUnwrap(StopPhrase("止")).removingSuffix(from: "停止。"))
    }

    func testOnlyQuotesAroundTheCommandLeaveWithIt() throws {
        let finish = try XCTUnwrap(StopPhrase("finish now"))
        let stop = try XCTUnwrap(StopPhrase("停止"))
        for (open, close) in [("\"", "\""), ("'", "'"), ("“", "”"), ("‘", "’")] {
            let body = "She said \(open)yes,\(close)"
            for ending in [" finish now.", "finish now.", " \(open) finish now.\(close)", " \(open)(finish now).\(close)"] {
                XCTAssertEqual(finish.removingSuffix(from: body + ending), body)
            }
            for mark in ["。", "！", "？", "，"] {
                let quoted = "她说\(open)好\(mark)\(close)"
                XCTAssertEqual(stop.removingSuffix(from: quoted + "停止。"), quoted)
                let report = "发送报告\(mark)"
                XCTAssertEqual(stop.removingSuffix(from: report + "\(open)停止\(close)"), report)
                XCTAssertEqual(stop.removingSuffix(from: report + "\(open) 停止\(close)"), report)
            }
        }
    }

    func testStrayQuoteAfterCommandDoesNotClaimTheClosingQuoteBeforeIt() throws {
        let finish = try XCTUnwrap(StopPhrase("finish now"))
        XCTAssertEqual(finish.removingSuffix(from: "Ask the bosses' finish now.'"), "Ask the bosses'")
        let stop = try XCTUnwrap(StopPhrase("停止"))
        XCTAssertEqual(stop.removingSuffix(from: "她说\"好。\"停止。\""), "她说\"好。\"")
        for quote in ["\"", "'"] {
            let body = "She said \(quote)yes.\(quote)"
            XCTAssertEqual(finish.removingSuffix(from: "\(body) Finish now.\(quote)"), body)
            XCTAssertEqual(finish.removingSuffix(from: "\(body)(Finish now.)\(quote)"), body)
            let spaced = "She said \(quote)yes. \(quote)"
            XCTAssertEqual(finish.removingSuffix(from: "\(spaced) Finish now.\(quote)"), spaced)
            XCTAssertEqual(finish.removingSuffix(from: "\(body)\n(Finish now.)\(quote)"), body)
            XCTAssertEqual(finish.removingSuffix(from: "\(body) (\(quote) Finish now.\(quote))"), body)
            let measurement = "Cut the 12\(quote) board."
            XCTAssertEqual(finish.removingSuffix(from: "\(measurement) \(quote) Finish now.\(quote)"), measurement)
            XCTAssertEqual(finish.removingSuffix(from: "Cut to 12\(quote) Finish now.\(quote)"), "Cut to 12\(quote)")
            let number = "She said \(quote)42\(quote)"
            XCTAssertEqual(finish.removingSuffix(from: "\(number) Finish now.\(quote)"), number)
        }
        XCTAssertEqual(finish.removingSuffix(from: "It's 'yes.' Finish now.'"), "It's 'yes.'")
        XCTAssertEqual(finish.removingSuffix(from: "Read James' report. ' Finish now.'"), "Read James' report.")
        XCTAssertEqual(finish.removingSuffix(from: "James' answer was 'yes.' Finish now.'"), "James' answer was 'yes.'")
    }

    func testCommandSeparatorsLeaveSentencePunctuationIntact() throws {
        let command = try XCTUnwrap(StopPhrase("finish now"))
        for separator in [" \"", " (", " '", " (\""] {
            XCTAssertEqual(command.removingSuffix(from: "Send it\(separator)finish now!"), "Send it")
        }
        for mark in [",", ";", ":", " —", "–"] {
            XCTAssertEqual(command.removingSuffix(from: "Send it\(mark) finish now!"), "Send it\(mark)")
        }
        for sentence in ["Send it.", "Send it?", "Send it!", "Send it…", "Say \"yes\"", "Say 'yes'", "Send (it)"] {
            XCTAssertEqual(command.removingSuffix(from: "\(sentence) finish now."), sentence)
        }
        for text in ["... Finish now.", "— Finish now.", "\"Finish now.\""] {
            XCTAssertEqual(command.removingSuffix(from: text), "")
        }
    }

    func testRecordingKeepsBetterSpellingUnlessItMissesTheCommand() throws {
        var context = DictationContext()
        let recording = "Send it to Marc. Finish now!"
        XCTAssertEqual(context.withoutStopPhrase(recording), recording)
        XCTAssertEqual(context.withoutStopPhrase("Finish now or wait?"), "Finish now or wait?")
        let phrase = try XCTUnwrap(StopPhrase("finish now"))
        context.voiceStop = VoiceStop(phrase: phrase, body: "Send it to Mark.")
        XCTAssertEqual(context.withoutStopPhrase(recording), "Send it to Marc.")
        XCTAssertEqual(context.withoutStopPhrase("Send it to Marc. Finnish now!"), "Send it to Mark.")
        XCTAssertEqual(context.withoutStopPhrase("Finish now!"), "Send it to Mark.")
    }

    func testGeminiKeepsWordsTheLiveStopMissed() throws {
        var context = DictationContext()
        let phrase = try XCTUnwrap(StopPhrase("finish now"))
        context.voiceStop = VoiceStop(phrase: phrase, body: "Send it")
        XCTAssertNil(phrase.removingSuffix(from: "Send it tomorrow. Finnish now!"))
        for suffix in [" Finish now!", " Finnish now!", ""] {
            let text = "Send it tomorrow." + suffix
            XCTAssertEqual(context.withoutStopPhrase(text, recordingProvider: .gemini), "Send it tomorrow.")
            let transcript = AssemblyAIClient.Transcript(text: text, words: [], model: "smart", audioSeconds: 2)
            let result = try CloudTranscriptionService.smartResult(transcript, context: context, replacements: [])
            XCTAssertEqual(result.cleanedTranscript, "Send it tomorrow.")
        }
    }

    func testSmartRetryRemovesCommandBeforeDictionary() throws {
        var context = DictationContext()
        context.voiceStop = VoiceStop(phrase: try XCTUnwrap(StopPhrase("finish now")), body: "Send the report.")
        let rules = [ReplacementEngine.Rule(wrong: "report", right: "summary"), .init(wrong: "now", right: "immediately")]
        for command in ["Finish now.", "Finnish now."] {
            let transcript = AssemblyAIClient.Transcript(text: "Send the report. \(command)", words: [], model: "smart", audioSeconds: 2)
            let result = try CloudTranscriptionService.smartResult(transcript, context: context, replacements: rules)
            XCTAssertEqual(result.rawTranscript, "Send the report.")
            XCTAssertEqual(result.cleanedTranscript, "Send the summary.")
        }
    }

    func testOnlyTheLastWholePhraseIsRemoved() throws {
        let command = try XCTUnwrap(StopPhrase("  Finish now!"))
        XCTAssertNil(StopPhrase(" ... "))
        XCTAssertNil(command.removingSuffix(from: "Finish now or wait?"))
        XCTAssertNil(command.removingSuffix(from: "Refinish now"))
        XCTAssertEqual(command.removingSuffix(from: "Finish now or wait? FINISH, now…"), "Finish now or wait?")
        XCTAssertEqual(command.removingSuffix(from: "Finish—now!"), "")
        XCTAssertEqual(command.removingSuffix(from: "(Finish now)"), "")
        XCTAssertEqual(command.removingSuffix(from: "“Finish now!”"), "")
        XCTAssertEqual(command.removingSuffix(from: "Send it. “Finish now!”"), "Send it.")
        XCTAssertEqual(command.removingSuffix(from: "Hi 👋. Finish now. Finish now."), "Hi 👋. Finish now.")
    }
}
