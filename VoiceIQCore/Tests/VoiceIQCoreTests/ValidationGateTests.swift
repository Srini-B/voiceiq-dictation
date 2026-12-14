import VoiceIQBridge
import XCTest
@testable import VoiceIQCore

final class ValidationGateTests: XCTestCase {
    func testRomanLettersAllowChangedSpellingsButNotLostSpeech() {
        let raw = "நாளை காலை நாங்கள் அனைவரும் இங்கே ஒன்று கூடுவோம் meeting"
        let roman = "Naalai kaalai naangal anaivarum inge ondru kooduvom meeting."
        let before = "நாளை."
        XCTAssertTrue(ValidationGate.writesAgainWithoutField(roman, before: before, transcript: raw))
        XCTAssertFalse(ValidationGate.writesAgainWithoutField(roman, before: before, transcript: raw, outputScript: .roman))
        XCTAssertTrue(ValidationGate.acceptedWithoutField(roman, before: before, transcript: raw, outputScript: .roman))
        XCTAssertFalse(ValidationGate.acceptedWithoutField("Meeting.", before: before, transcript: raw, outputScript: .roman))
        XCTAssertFalse(ValidationGate.acceptedWithoutField("Yes.", before: "Draft.",
            transcript: "Please reply to this email saying yes.", outputScript: .roman))
    }

    func testWriterHonorsExplicitDictionaryReplacements() {
        let heard = "Ask Stacy to review it at nine."
        let answer = "Ask Stacey to review it at 9."
        for before in ["", "Draft."] {
            XCTAssertTrue(ValidationGate.acceptedWithoutField(answer, before: before, transcript: heard, terms: ["Stacey"]))
            XCTAssertFalse(ValidationGate.acceptedWithoutField(answer, before: before, transcript: heard, terms: ["Stacey", "Stacie"]))
            XCTAssertFalse(ValidationGate.acceptedWithoutField(answer, before: before, transcript: heard, terms: ["Stacey", "Stacy"]))
            XCTAssertFalse(ValidationGate.acceptedWithoutField(answer, before: before, transcript: heard, terms: ["Stacey"], protected: ["Stacy"]))
            XCTAssertFalse(ValidationGate.acceptedWithoutField("Ask Kiran to review it.", before: before, transcript: "Ask Karan to review it.", terms: ["Kiran"]))
            XCTAssertFalse(ValidationGate.acceptedWithoutField("Ask her to review it. Stacey agreed.", before: before, transcript: heard, terms: ["Stacey"]))
        }
        let rules = [ReplacementEngine.Rule(wrong: "Voice IQ", right: "VoiceiQ"),
                     ReplacementEngine.Rule(wrong: "Laxmi", right: "Lakshmi")]
        for (raw, written) in [("Please open Voice IQ and send the summary.", "Please open VoiceiQ and send the summary."),
                               ("Ask Laxmi to review the draft.", "Ask Lakshmi to review the draft.")] {
            XCTAssertEqual(ValidationGate.writerDecision(written, before: "", transcript: raw, terms: rules.map(\.right)), .tidy)
            XCTAssertEqual(ValidationGate.writerDecision(written, before: "", transcript: raw, terms: rules.map(\.right), rules: rules), .keep)
            XCTAssertTrue(ValidationGate.acceptedWithoutField(written, before: "Draft.", transcript: raw, terms: rules.map(\.right), rules: rules))
            XCTAssertEqual(ValidationGate.writerDecision(raw, before: "", transcript: raw, terms: rules.map(\.right), rules: rules), .keep)
        }
        XCTAssertEqual(ValidationGate.writerDecision("Ask her to review the draft.", before: "",
                                                     transcript: "Ask Laxmi to review the draft.", rules: rules), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Ask Lakshmi.", before: "", transcript: "Ask Laxmi.",
                                                     protected: ["Laxmi"], rules: rules), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("It works.", before: "", transcript: "Voice IQ works.", rules: rules), .tidy)
        let standup = [ReplacementEngine.Rule(wrong: "standup", right: "stand-up")]
        for (raw, written) in [("Standup at nine.", "Stand-up at 9."), ("Join STANDUP at nine.", "Join STAND-UP at 9.")] {
            XCTAssertEqual(ValidationGate.writerDecision(written, before: "", transcript: raw, terms: ["stand-up"], rules: standup), .keep)
            XCTAssertTrue(ValidationGate.acceptedWithoutField(written, before: "", transcript: raw, rules: standup))
        }
        XCTAssertEqual(ValidationGate.writerDecision("Join stand-up at 9.", before: "", transcript: "Join STANDUP at nine.", rules: standup), .tidy)
        for terms in [["Visual Studio Code", "code"], ["code", "Visual Studio Code"]] {
            let raw = "Open Visual Studio Code at nine."
            let answer = "Open Visual Studio Code at 9."
            XCTAssertEqual(ValidationGate.writerDecision(answer, before: "", transcript: raw, terms: terms), .keep)
            XCTAssertTrue(ValidationGate.acceptedWithoutField(answer, before: "Draft.", transcript: raw, terms: terms))
            XCTAssertEqual(ValidationGate.writerDecision("Open Visual Studio code at 9.", before: "", transcript: raw, terms: terms), .tidy)
            let repeated = "Open Visual Studio Code and review the code."
            XCTAssertEqual(ValidationGate.writerDecision(repeated, before: "", transcript: repeated, terms: terms), .keep)
            XCTAssertEqual(ValidationGate.writerDecision("Open Visual Studio Code and review it.", before: "",
                                                         transcript: repeated, terms: terms), .tidy)
        }
        let overlap = ["Visual Studio Code", "code editor"]
        XCTAssertEqual(ValidationGate.writerDecision("Open Visual Studio Code editor.", before: "",
            transcript: "Open Visual Studio Code editor.", terms: overlap), .keep)
        XCTAssertEqual(ValidationGate.writerDecision("Open Visual Studio Code.", before: "",
            transcript: "Open Visual Studio Code editor.", terms: overlap), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Open Visual Studio Code-editor.", before: "",
            transcript: "Open Visual Studio Code editor.", terms: overlap), .tidy)
    }

    func testStripsCodeFences() {
        XCTAssertEqual(ValidationGate.stripArtifacts("```\nHello there.\n```"), "Hello there.")
    }

    func testStripsLabels() {
        XCTAssertEqual(ValidationGate.stripArtifacts("CLEAN: Hello there."), "Hello there.")
        XCTAssertEqual(ValidationGate.stripArtifacts("Transcript: Hello."), "Hello.")
    }

    func testStripsWrappingQuotes() {
        XCTAssertEqual(ValidationGate.stripArtifacts("\"Hello there.\""), "Hello there.")
    }

    /// The field stops mid-sentence and the speaker said that sentence again:
    /// the words already in the field go in once. After a finished sentence,
    /// or when the speaker didn't restart, the written text stays whole.
    func testARestartOfTheFieldsUnfinishedSentenceGoesInOnce() {
        XCTAssertEqual(ValidationGate.droppingEcho("Can you send me the invoice?", before: "Thanks. Can you send me",
                                                   transcript: "Can you send me the invoice?"), "the invoice?")
        XCTAssertEqual(ValidationGate.droppingEcho("send me the invoice?", before: "Thanks. Can you send me",
                                                   transcript: "um can you send me the invoice"), "the invoice?")
        XCTAssertEqual(ValidationGate.droppingEcho("So, can you send me the invoice?", before: "Thanks. Can you send me",
                                                   transcript: "So, can you send me the invoice?"), "the invoice?")
        XCTAssertEqual(ValidationGate.droppingEcho("so we can ship it.", before: "I said so we",
                                                   transcript: "I said so we can ship it."), "can ship it.")
        XCTAssertEqual(ValidationGate.droppingEcho("Okay, so we can ship it.", before: "I said so we",
                                                   transcript: "Okay, I said so we can ship it."), "can ship it.")
        XCTAssertEqual(ValidationGate.droppingEcho("Tomas knows the API best.", before: "Ask Meera. Tomas",
                                                   transcript: "Tomas knows the API best."), "knows the API best.")
        XCTAssertEqual(ValidationGate.droppingEcho("Tomas knows the API best.", before: "I asked Tomas.",
                                                   transcript: "Tomas knows the API best."), "Tomas knows the API best.")
        XCTAssertEqual(ValidationGate.droppingEcho("that's fine.", before: "Tell Imran that",
                                                   transcript: "Tell Imran that that's fine."), "that's fine.")
        XCTAssertEqual(ValidationGate.droppingEcho("Sahana has the keys.", before: "Call Sahana",
                                                   transcript: "Sahana has the keys."), "Sahana has the keys.")
        XCTAssertEqual(ValidationGate.droppingEcho("Buy milk chocolate too.", before: "Buy milk\n",
                                                   transcript: "Buy milk chocolate too."), "Buy milk chocolate too.")
        XCTAssertEqual(ValidationGate.droppingEcho("I told him that's fine.", before: "I told him that",
                                                   transcript: "I told him that's fine."), "I told him that's fine.")
        XCTAssertEqual(ValidationGate.droppingEcho(". No problem.", before: "No", transcript: "No problem."), ". No problem.")
        XCTAssertEqual(ValidationGate.droppingEcho("Patel needs the file.", before: "Talk to Dr. Patel",
                                                   transcript: "Patel needs the file."), "Patel needs the file.")
        XCTAssertEqual(ValidationGate.droppingEcho("2 is out.", before: "Version 1.2", transcript: "Two is out."), "2 is out.")
        XCTAssertEqual(ValidationGate.droppingEcho("Ravi Kumar is out.", before: "Notes\nRavi", transcript: "Ravi Kumar is out.",
                                                   start: .newLine), "Ravi Kumar is out.")
    }

    /// The field's text changed what was said: words taken back are still
    /// written, a spoken name the field holds is gone, most of the dictation
    /// is gone, or a new sentence lost the word the field ends with. A right
    /// answer, or one with no field, isn't asked for again.
    func testAnAnswerTheFieldChangedIsAskedForAgain() {
        let linter = "Then run the linter on the whole repo, scratch that, only on the changed files."
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Then run the linter on the whole repo, only on the changed files.",
                                                             before: "Start with the API tests.", transcript: linter))
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("Then run the linter only on the changed files.",
                                                              before: "Start with the API tests.", transcript: linter))
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("Then run the linter on the whole repo, only on the changed files.",
                                                              before: "", transcript: linter))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Send it to Priya and Arun.", before: "Draft ready.",
                                                              transcript: "Send it to Priya, scratch that, send it to Priya and Arun."))
        let notice = "The notice period, Devika, it should be thirty days not sixty."
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("the notice period should be 30 days, not 60.",
                                                             before: "Thanks. Devika, one thing I'd change is", transcript: notice))
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("the notice period, Devika, should be 30 days, not 60.",
                                                              before: "Thanks. Devika, one thing I'd change is", transcript: notice))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("A new API key is needed before that.", before: "Deploy to staging.",
                                                             transcript: "Staging needs a new API key before that."))
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("the deck looks good.", before: "Hi Priya,",
                                                              transcript: "so um hi Priya the deck looks good"))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Add Arun.", before: "Ask Priya first.",
                                                              transcript: "Add Priya, scratch that, add Arun."))
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("She said no. Wait for her reply.", before: "Any news?",
                                                              transcript: "She said no. Wait for her reply."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Wait for me, I've got the keys.", before: "On my way.",
                                                             transcript: "I'm going to be late, maybe twenty minutes, the train's stuck, start without me, scratch that, wait for me, I've got the keys."))
        let pager = "Ask Raghav, wait, ask Imran to look at the pager alert."
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask Raghav, wait, ask Imran to look at the pager alert.",
                                                             before: "Raghav is on call this week.", transcript: pager))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask Imran to look at the pager alert.",
                                                              before: "Raghav is on call this week.", transcript: pager))
    }

    /// A correction cue said as content ("delete that helper function")
    /// takes nothing back, so a right answer isn't asked for again.
    func testCueWordsSaidAsContentAreNotCorrections() {
        let field = "Thanks, that fixed the build."
        for said in ["Can you delete that helper function and rerun the tests?",
                     "Don't forget that the review is at three tomorrow.",
                     "We need to start over with the grid layout on the settings page.",
                     "Never mind the noise in the logs, it's from the old worker.",
                     "There's no wait at the clinic on Tuesdays, so book it then.",
                     "The demo changed my mind about the onboarding flow."] {
            XCTAssertFalse(ValidationGate.writesAgainWithoutField(said, before: field, transcript: said), said)
        }
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Send it to Imran instead.", before: "Karthik has the draft.",
                                                              transcript: "Send it to Karthik, sorry, Imran instead."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Book the room for Meera.", before: "Anita is away.",
                                                              transcript: "Book the room for Anita, make that Meera."))
        for said in ["Can you delete that?", "Don't forget that.", "We need to start over.", "There's no wait.",
                     "I checked the logs. Actually, no tests failed.", "Good news, no wait at the clinic today.",
                     "Don't scratch that.", "Can you strike that?", "Did you check the logs? Actually, no.",
                     "I'm running late, sorry.", "Thanks for the update. Sorry, I was in a meeting.",
                     "Good catch. Wait, is that in prod too?", "It's a small change. I mean, we can ship it today."] {
            XCTAssertFalse(ValidationGate.writesAgainWithoutField(said, before: field, transcript: said), said)
        }
        // A cue kept as content doesn't hide a name the writer dropped.
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Tell them there's no need to rush the review.",
                                                             before: "Hi Devika, thanks for the draft.",
                                                             transcript: "Tell Devika, no need to rush the review."))
        let devika = "Hi Devika, thanks for the draft."
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Tell her I'll be late, sorry.", before: devika,
                                                             transcript: "Tell Devika I'll be late, sorry."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Tell her the build is green. It just finished.", before: devika,
                                                             transcript: "Tell Devika the build is green. Actually, it just finished."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Send it to Imran, no rush.", before: "Karthik has the draft.",
                                                              transcript: "Send it to Karthik, no Imran, no rush."))
    }

    /// A correction takes back the clause before it however the transcript
    /// punctuates it: after a hesitation, with dashes, after another cue
    /// word, or after a clause holding "okay", "1.2", "3:30", "Fly.io",
    /// "Dr." or an en-dash range.
    func testACorrectionIsFoundHoweverItIsPunctuated() {
        let field = "Raghav is on call this week."
        for said in ["Ask Raghav, uh, wait, ask Imran to look at the pager alert.",
                     "Ask Raghav, uh wait, ask Imran to look at the pager alert.",
                     "Ask Raghav -- wait -- ask Imran to look at the pager alert.",
                     "Ask Raghav, no, scratch that, ask Imran to look at the pager alert."] {
            XCTAssertTrue(ValidationGate.writesAgainWithoutField(said, before: field, transcript: said), said)
            XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask Imran to look at the pager alert.", before: field,
                                                                  transcript: said), said)
        }
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Deploy to Fly.io, deploy to Vercel.", before: "Build passed.",
                                                             transcript: "Deploy to Fly.io, scratch that, deploy to Vercel."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask Dr. Patel, ask Imran.", before: "Patel is away.",
                                                             transcript: "Ask Dr. Patel, wait, ask Imran."))
        for (written, said) in [("It looks okay to ship, hold the release.", "It looks okay to ship, scratch that, hold the release."),
                                ("Bump the version to 1.2, 1.3 for the release.", "Bump the version to 1.2, no wait, 1.3 for the release."),
                                ("Meet at 3:30 on Monday, at 4:00 on Tuesday.", "Meet at 3:30 on Monday, sorry, at 4:00 on Tuesday."),
                                ("Out Monday–Friday, Tuesday–Thursday.", "Out Monday–Friday, scratch that, Tuesday–Thursday.")] {
            XCTAssertTrue(ValidationGate.writesAgainWithoutField(written, before: "Build passed.", transcript: said), said)
        }
        let mind = "Send it to Priya, I changed my mind, send it to Arun."
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Send it to Priya, send it to Arun.", before: "Priya has the file.",
                                                             transcript: mind))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Send it to Arun.", before: "Priya has the file.", transcript: mind))
    }

    func testProtectedNamesSurviveInsertion() {
        func mentions(_ name: String, in text: String) -> Int {
            let words = text.lowercased().split { !$0.isLetter }
            let term = name.lowercased().split(separator: " ")
            return words.indices.filter { words[$0...].starts(with: term) }.count
        }
        for name in ["Priya", "PRIYA", "priya", "Priya Shah", "PRIYA SHAH", "priya shah"] {
            let prefix = "Ask \(name)"
            for verb in ["call", "tell", "ignore", "notify"] {
                for marker in ["I mean", "actually", "sorry", "no wait", "not \(name)"] {
                    for pause in [", ", "- ", " — ", ": ", "\n"] {
                        let raw = "\(prefix) to \(verb) \(name)\(pause)\(marker), Arun."
                        let resolved = TakebackResolver.resolve(raw, terms: [name])
                        let corrected = "\(prefix) to \(verb) Arun."
                        XCTAssertTrue(resolved.text == raw || resolved.text == corrected, raw)
                        for before in ["", "Owner: \(name).", prefix, prefix + ","] {
                            let restart = before.hasPrefix(prefix)
                            let expected = mentions(name, in: before) + mentions(name, in: resolved.text) - (restart ? 1 : 0)
                            let reply = restart ? "to \(verb) Arun." : "Ask her to \(verb) Arun."
                            let answer = ValidationGate.processedAnswer(reply, start: .sameLine, before: before,
                                transcript: raw, terms: [name], vocabulary: [name])
                            let inserted = answer.decision == .keep ? answer.text : ValidationGate.tidyInsertion(
                                before: before, resolved: resolved, style: .sentences, language: "en", terms: [name], protected: [], rules: []).text
                            let result = before + " " + inserted
                            XCTAssertEqual(mentions(name, in: result), expected, "\(raw) → \(result)")
                            XCTAssertEqual(mentions("Arun", in: result), 1, result)
                        }
                    }
                }
            }
        }
        let boundaries = [("Note: ", ""), ("Note; ", ""), ("Note — ", ""), ("Check (", ")"), ("Check [", "]"),
                          ("Note\n", ""), ("Note: \"", "\""), ("Note. ", "")]
        for name in ["Priya Shah", "Rahul Priya"] {
            for (prefix, suffix) in boundaries + [("", "")] {
                for marker in ["I mean", "actually", "sorry", "no wait"] {
                    let raw = "\(prefix)\(name), \(marker) Arun\(suffix)."
                    let hybrid = "\(prefix)\(name.split(separator: " ")[0]) Arun\(suffix)."
                    XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
                    XCTAssertEqual(ValidationGate.writerDecision(hybrid, before: "Draft.", transcript: raw), .tidy, raw)
                }
            }
        }
        for name in ["Priya", "Devika", "Priya Shah", "Devika Rao"] {
            for terms in [[String](), [name]] {
                for joined in ["ex-", "d'", "d’", "user_", "api.", "Api."] {
                    for raw in ["Email \(joined)\(name), I mean Arun.", "Email Arun, I mean \(joined)\(name)."] {
                        XCTAssertEqual(TakebackResolver.resolve(raw, terms: terms).text, raw)
                    }
                }
                for (prefix, suffix) in boundaries {
                    for verb in ["Ignore", "Block", "ask"] {
                        let raw = "\(prefix)\(verb) \(name), I mean Arun\(suffix)."
                        let clean = "\(prefix)\(verb) Arun\(suffix)."
                        let expected = suffix == "\"" || verb == "Block" ? raw : clean
                        XCTAssertEqual(TakebackResolver.resolve(raw, terms: terms).text, expected, raw)
                        for line in [LineStart.sameLine, .newLine, .newParagraph] {
                            let field = SurroundingText(before: "Hi \(name),", after: "", kind: .document)
                            let answer = ValidationGate.processedAnswer(expected + "\nNotify Morgan.", start: line,
                                before: field.before, transcript: raw, terms: terms, vocabulary: terms)
                            XCTAssertEqual(answer.decision, .tidy, raw)
                            let fallback = ValidationGate.tidyInsertion(before: field.before, resolved: TakebackResolver.resolve(raw, terms: terms),
                                style: .sentences, language: "en", terms: terms, protected: [], rules: [])
                            let result = field.before + field.fitted(fallback.start.prefix + fallback.text)
                            XCTAssertEqual(mentions(name, in: result), 1 + mentions(name, in: expected), raw)
                            XCTAssertEqual(mentions("Arun", in: result), 1, raw)
                            XCTAssertEqual(mentions("Morgan", in: result), 0, raw)
                        }
                    }
                }
            }
        }
    }

    func testCuesStayInsideTheirSentence() {
        let field = "Raghav and Priya are on call."
        for before in ["", "Draft.", "Priya is on call.", "Owner: Priya."] {
            for (raw, bad) in [
                ("Owner: Priya.", "Owner: Morgan."), ("Owner: Priya will review it.", "Owner: She will review it."),
                ("Owner: Priya will review it.", "Owner: Arun will review it."),
                ("Call Devika; Priya has the key.", "Call Devika; she has the key."),
                ("Call Devika; Priya has the key.", "Call Devika; Arun has the key."),
                ("Call Devika. Priya has the key.", "Call Devika. Arun has the key."),
                ("Meet at 5 p.m. Priya will join.", "Meet at 5 PM. She will join."),
                ("Meet at 5 p.m. Priya will join.", "Meet at 5 PM. Arun will join."),
                ("See e.g. Priya.", "See e.g. her."), ("Visit New Line Cinema.", "Visit Cinema.")
            ] {
                XCTAssertEqual(ValidationGate.writerDecision(bad, before: before, transcript: raw), .tidy, raw)
                XCTAssertFalse(ValidationGate.acceptedWithoutField(bad, before: before, transcript: raw), raw)
            }
        }
        XCTAssertEqual(ValidationGate.writerDecision("She sent the deck.", before: "Owner: Priya is away.",
            transcript: "Priya sent the deck."), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Meet at 5 p.m. Meet at 6.", before: "Draft.",
            transcript: "Meet at 5 p.m. Scratch that, meet at 6."), .retry)
        for label in ["Part", "Section", "Appendix", "Grade", "Series"] {
            XCTAssertEqual(ValidationGate.writerDecision("Let's go.", before: "\(label) A. Okay.", transcript: "Okay, let's go."), .keep)
        }
        for cue in ["strike that", "on second thought", "wait, no", "delete that", "forget that", "start over",
                    "changed my mind", "never mind", "no wait", "I changed my mind"] {
            let raw = "Send it to Priya, \(cue), send it to Arun."
            for reply in [raw, "Send it to Priya, send it to Arun."] {
                XCTAssertEqual(ValidationGate.writerDecision(reply, before: "Priya has the file.", transcript: raw), .retry, raw)
                XCTAssertFalse(ValidationGate.acceptedWithoutField(reply, before: "Priya has the file.", transcript: raw), raw)
            }
        }
        for raw in ["Visit St. Louis, I mean Chicago.", "St. Louis, I mean Chicago."] {
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
        }
        for literal in ["That's my final answer, full stop. I'm done.", "Visit New Line Cinema.", "Visit New Line Cinema, please."] {
            XCTAssertEqual(Tidy.spoken(literal, style: .sentences, language: "en"), literal)
        }
        for before in ["", "Draft."] {
            XCTAssertEqual(ValidationGate.writerDecision("Ask Doctor Stacey.", before: before, transcript: "Ask Dr. Stacy.", terms: ["Stacey"]), .keep)
            for (raw, reply) in [
                ("Call me at two P.M.", "Call me at 2 PM."), ("Meet at 5 P.M.", "Meet at 5 PM."),
                ("Meet at 5 P.M.", "Meet at 5 p.m."), ("Meet at 9 A.M.", "Meet at 9 AM."),
                ("100 U.S. dollars", "100 US dollars"), ("Part A. Okay, send it.", "Part A. Send it."),
                ("It's doctor Patel.", "It is Dr. Patel."), ("It is doctor Patel.", "It's Dr. Patel."),
                ("That's Dr. Patel.", "That is Doctor Patel."), ("Ask doctor Patel to review it.", "Ask Dr Patel to review it."),
                ("Budget: Twelve dollars. We are ready.", "Budget: $12. We're ready."),
                ("Budget: Twelve dollars. So, send it.", "Budget: $12. Send it."),
                ("Budget: Twelve dollars when we are ready.", "Budget: $12 when we're ready."),
                ("Budget: Twelve dollars, okay?", "Budget: $12, OK?"),
                ("Hi Priya, Exclamation mark, send it.", "Hi Priya! Send it."),
                ("Hi Priya, Question mark, send it.", "Hi Priya? Send it."),
                ("Hi Priya, Exclamation mark! Send it.", "Hi Priya! Send it."),
                ("Hi Priya, Full stop.", "Hi Priya."), ("Send it, Comma, please.", "Send it, please."),
                ("Hi Priya, New paragraph send it.", "Hi Priya.\n\nSend it."),
                ("Hi Priya, New line, and send it.", "Hi Priya.\nAnd send it."),
                ("Hi Priya New line. Send it.", "Hi Priya\nSend it."), ("New Paragraph, send it.", "Send it.")
            ] {
                XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw), .keep, raw)
                XCTAssertTrue(ValidationGate.acceptedWithoutField(reply, before: before, transcript: raw), raw)
            }
        }
        for (before, raw, reply) in [
            ("We should", "Ask Priya, I mean Arun.", "ask Arun."),
            ("", "Yeah. Ask Priya, I mean Arun.", "Yeah, ask Arun."),
            ("We should", "Check Priya, I mean, we can ship it today.", "check Priya, we can ship it today."),
            ("We should", "Check Priya, sorry, we can ship it today.", "check Priya, we can ship it today."),
            ("Option A.", "Send a hundred files.", "Send 100 files."),
            ("Use 2 L of water.", "Add five liters of milk.", "Add 5 L of milk.")
        ] {
            XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw), .keep, raw)
            XCTAssertTrue(ValidationGate.acceptedWithoutField(reply, before: before, transcript: raw), raw)
        }
        for before in ["Meet at 5 p.m. Okay.", "Meet at 9 a.m. Okay.", "Option A. Okay.", "Plan A. Okay.",
                       "See e.g. Okay.", "See i.e. Okay."] {
            XCTAssertEqual(ValidationGate.writerDecision("Let's go.", before: before, transcript: "Okay, let's go."), .keep, before)
        }
        for before in ["Draft.", "Option A. Draft."] {
            XCTAssertEqual(ValidationGate.writerDecision("Check the slides.", before: before,
                transcript: "Check the draft, I mean the slides."), .retry)
            XCTAssertEqual(ValidationGate.writerDecision("Check the slides before lunch.", before: before,
                transcript: "Check the draft, I mean the slides before lunch."), .keep)
        }
        for before in ["", "Draft."] {
            for (raw, reply) in [
                ("Ask Dr. Patel to review it.", "Ask Dr. Patel to review it."),
                ("Ask doctor Patel to review it.", "Ask Dr. Patel to review it."),
                ("Ask Dr. Patel to review it.", "Ask Doctor Patel to review it."),
                ("mister Smith", "Mr. Smith"), ("missus Rao", "Mrs. Rao"), ("professor Chen", "Prof. Chen"),
                ("Plan A. Send a hundred files.", "Plan A. Send 100 files."),
                ("Ask J. S. Smith if it's ready.", "Ask J. S. Smith if it is ready."),
                ("Ask J. A. Smith to meet at 9 a.m.", "Ask J. A. Smith to meet at 9 AM.")
            ] {
                XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw), .keep, raw)
                XCTAssertTrue(ValidationGate.acceptedWithoutField(reply, before: before, transcript: raw), raw)
            }
            for reply in ["Ask Mr. Patel.", "Ask Dr. Jones.", "Ask Dr. her."] {
                XCTAssertFalse(ValidationGate.acceptedWithoutField(reply, before: before, transcript: "Ask Doctor Patel."), reply)
            }
            XCTAssertFalse(ValidationGate.acceptedWithoutField("Ask J. Smith if it is ready.", before: before,
                transcript: "Ask J. S. Smith if it's ready."))
            XCTAssertFalse(ValidationGate.acceptedWithoutField("A Smith will join.", before: before,
                transcript: "A. Smith will join.", terms: ["Jones"]))
            for (unit, symbol) in [("litres", "L"), ("millilitres", "mL"), ("metres", "m"), ("centimetres", "cm"),
                                   ("millimetres", "mm"), ("kilometres", "km"), ("liters", "L"), ("milliliters", "mL")] {
                let raw = "Ask Priya, I mean Arun to bring five \(unit)."
                for gap in ["", " "] {
                    XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to bring 5\(gap)\(symbol).", before: before,
                        transcript: raw), .keep, unit)
                }
                for gap in [", ", ". ", "  ", "\t", "\n"] {
                    XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to add 5\(gap)\(symbol) and stir.", before: before,
                        transcript: "Ask Priya, I mean Arun to add five \(unit) and stir."), .tidy, unit + gap.debugDescription)
                }
            }
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to bring 3 m.", before: before,
                transcript: "Ask Priya, I mean Arun to bring three metres."), .keep)
        }
        for raw in ["Ask Api.Priya, I mean Arun.", "Ask Priya, I mean Api.Arun."] {
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
        }
        for before in ["", "Smith is available."] {
            for cue in ["scratch that", "ok, scratch that", "wait"] {
                let scratch = "Ask Smith, with a Y, \(cue), ask Jones."
                XCTAssertEqual(ValidationGate.writerDecision("Ask Smyth, ask Jones.", before: before, transcript: scratch), .retry, cue)
                XCTAssertFalse(ValidationGate.acceptedWithoutField("Ask Smyth, ask Jones.", before: before, transcript: scratch), cue)
            }
            let clock = "Ask Priya, I mean Arun to call at two oh five p m."
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to call at 2:05 PM.", before: before, transcript: clock), .keep)
            for time in ["3:05 PM", "2:50 PM", "2:05 AM", "2:05"] {
                XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to call at \(time).", before: before, transcript: clock), .tidy)
            }
        }
        for verb in ["Ask", "Send", "Tell", "Email", "Call", "Message", "Ping", "Text", "Invite", "Remind", "Meet",
                     "Forward", "Ignore", "Note", "Thank", "Thanks", "Hi", "Hello", "Hey", "Dear"] {
            XCTAssertEqual(TakebackResolver.resolve("\(verb) Priya, I mean Arun.").text, "\(verb) Arun.")
        }
        for (name, hybrid) in [("Priya Shah", "Priya Arun."), ("Rahul Priya", "Rahul Arun.")] {
            let raw = "\(name), I mean Arun."
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
            XCTAssertEqual(TakebackResolver.resolve(raw, terms: [name]).text, "Arun.")
            for reply in [hybrid, "Arun."] {
                XCTAssertEqual(ValidationGate.writerDecision(reply, before: "", transcript: raw), .tidy, raw)
            }
        }
        for raw in ["Note: Ignore Priya, I mean Arun.", "Action — Ignore Priya, I mean Arun.",
                    "Check (Ignore Priya, I mean Arun).", "Note; Ignore Priya, I mean Arun.",
                    "Check [Ignore Priya, I mean Arun].", "Note\nIgnore Priya, I mean Arun.",
                    "Ignore Priya, I mean Arun.", "Forward Priya, I mean Arun."] {
            let expected = raw.replacingOccurrences(of: "Priya, I mean Arun", with: "Arun")
            XCTAssertEqual(TakebackResolver.resolve(raw).text, expected, raw)
            XCTAssertEqual(ValidationGate.writerDecision(expected, before: "", transcript: raw), .keep, raw)
        }
        for raw in ["Todo: Block Priya, I mean Arun.", "Rule: Unless Priya, I mean Arun, objects.",
                    "Block Priya, I mean Arun.", "Unless Priya, I mean Arun, objects.",
                    "Neither Priya, I mean Arun, nor Devika.", "Did Priya, I mean Arun, reply?", "Give Priya, I mean Arun, access.",
                    "Note: Stop, I mean, everyone.", "Stop, I mean, everyone.", "Hold, I mean, Arun.",
                    "Email d'Souza, I mean Arun.", "Email d’Souza, I mean Arun.", "Ask ex-Priya, I mean Arun.",
                    "Check user_Priya, I mean Arun.", "Check api.Priya, I mean Arun.",
                    "Ask Priya, I mean D'Souza.", "Ask Priya, I mean Arun-Patel.",
                    "Ask PRIYA VIA DEVIKA, I mean ARUN.", "Ask PRIYA MINUS DEVIKA, I mean ARUN.",
                    "Ask PRIYA, I mean, FIX LOGS.", "Tell DEVIKA, I mean, THAT WORKS.",
                    "OPEN VoiceiQ. ASK PRIYA, I MEAN, SHIP NOW."] {
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
        }
        for (raw, terms) in [("Use my-VoiceiQ, I mean Slack.", ["VoiceiQ"]), ("Use Slack, I mean my-VoiceiQ.", ["VoiceiQ"]),
                             ("Ask devika Rao, I mean Arun.", ["Devika"]), ("Ask devika Rao, I mean Arun.", ["Devika", "Rao"]),
                             ("Ask lee-ann Shah, I mean Patel.", ["Lee-Ann"]), ("Send Devika McDonald, I mean Arun.", ["McDonald"]),
                             ("Send Devika McDonald, I mean Arun.", ["Devika", "McDonald"])] {
            XCTAssertEqual(TakebackResolver.resolve(raw, terms: terms).text, raw)
        }
        for before in ["", "Owner: Priya."] {
            let hope = "Priya, I mean, Hope. I hope it works."
            let stop = "Stop, I mean, everyone. Please stop."
            XCTAssertTrue(ValidationGate.acceptedWithoutField("Hope. I hope it works.", before: before, transcript: hope, terms: ["Priya"]))
            XCTAssertTrue(ValidationGate.acceptedWithoutField("Hope. I think it works.", before: before, transcript: hope, terms: ["Priya"]))
            XCTAssertFalse(ValidationGate.acceptedWithoutField("I hope it works.", before: before, transcript: hope, terms: ["Priya"]))
            XCTAssertTrue(ValidationGate.acceptedWithoutField(stop, before: before, transcript: stop))
            for reply in ["Ask her, ask Priya to review it.", "Ask Priya to review it."] {
                XCTAssertFalse(ValidationGate.acceptedWithoutField(reply, before: before, transcript: "Ask Priya to, ask Priya to review it."))
            }
            XCTAssertFalse(ValidationGate.acceptedWithoutField("Ask Priya and Morgan to review it.", before: before, transcript: "Ask Priya to review it."))
        }
        let mailField = SurroundingText(before: "Hi Priya,", after: "", kind: .document)
        let deck = "Hi Priya, the deck looks good."
        for before in ["Hi Priya,\n", "Hi Priya,\n\n", " \nHi Priya, \n\n "] {
            let padded = " \n\(deck)\n "
            let fallback = ValidationGate.tidyInsertion(before: before, resolved: TakebackResolver.resolve(padded),
                style: .sentences, language: "en", terms: [], protected: [], rules: [])
            XCTAssertEqual(fallback.text, "The deck looks good.")
            for text in [padded, deck, "The deck looks good."] {
                let reply = ValidationGate.processedAnswer(text, start: .newParagraph, before: before, transcript: deck, vocabulary: [])
                XCTAssertEqual(reply.decision, .keep, text)
                XCTAssertEqual(reply.text, "The deck looks good.")
            }
        }
        let fallback = ValidationGate.tidyInsertion(before: mailField.before, resolved: TakebackResolver.resolve(deck),
            style: .sentences, language: "en", terms: [], protected: [], rules: [])
        XCTAssertEqual(mailField.fitted(fallback.start.prefix + fallback.text), "\n\nThe deck looks good.")
        for start in [LineStart.sameLine, .newParagraph] {
            for reply in ["The deck looks good.", deck] {
                let answer = ValidationGate.processedAnswer(reply, start: start, before: mailField.before, transcript: deck, vocabulary: [])
                XCTAssertEqual(answer.decision, .keep)
                XCTAssertEqual(mailField.fitted(answer.start.prefix + answer.text), "\n\nThe deck looks good.")
            }
        }
        for (raw, reply) in [("Ask Priya Shah Priya Shah has the key.", "Ask Priya Shah has the key."),
                             ("Ask Priya Shah, Priya Shah has the key.", "Ask Priya Shah has the key."),
                             ("Call Priya de Silva Priya de Silva can help.", "Call Priya de Silva can help."),
                             ("Stop, I mean, everyone.", "Everyone."),
                             ("Ignore Priya, I mean Arun.", "Priya, Arun."),
                             ("Priya Shah, I mean Arun.", "Shah, Arun."),
                             ("Ask Priya Shah to call.", "Ask Priya to tell Shah to call."),
                             ("Tell Devika Rao Devika Rao will handle it.", "Tell Devika Rao will handle it.")] {
            for before in ["", field] {
                XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw), .tidy)
                XCTAssertFalse(ValidationGate.acceptedWithoutField(reply, before: before, transcript: raw))
            }
        }
        for (tail, rewrite) in [("Ask Priya", "ask her"), ("Tell Devika", "tell her")] {
            let raw = tail + " to review it."
            for before in [tail, tail + ","] {
                for separator in [": ", "- ", " — ", "\n", " "] {
                    let reply = tail + separator + rewrite + " to review it."
                    XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw), .tidy)
                    XCTAssertFalse(ValidationGate.acceptedWithoutField(reply, before: before, transcript: raw))
                    for line in [LineStart.sameLine, .newLine, .newParagraph] {
                        XCTAssertEqual(ValidationGate.processedAnswer(reply, start: line, before: before,
                            transcript: raw, vocabulary: []).decision, .tidy)
                    }
                }
            }
        }
        let greeting = "Hi Priya, "
        let meeting = "The meeting is at three thirty p m."
        let formatted = "the meeting is at 3:30 PM."
        let echoed = ValidationGate.processedAnswer(greeting + formatted, start: .sameLine, before: greeting,
                                                     transcript: meeting, vocabulary: [])
        XCTAssertEqual(echoed.decision, .keep)
        XCTAssertEqual(echoed.text, formatted)
        XCTAssertTrue(ValidationGate.acceptedWithoutField(greeting + formatted, before: greeting, transcript: meeting))
        XCTAssertFalse(ValidationGate.acceptedWithoutField(greeting + "the meeting with Priya is at 3:30 PM.",
                                                          before: greeting, transcript: meeting))
        let paymentTail = "Pay Priya 15,000"
        let paymentRaw = paymentTail + " today."
        XCTAssertEqual(ValidationGate.droppingRestart(paymentRaw, before: paymentTail, transcript: paymentRaw), "today.")
        XCTAssertEqual(ValidationGate.processedAnswer(paymentRaw, start: .sameLine, before: paymentTail,
            transcript: paymentRaw, vocabulary: []).text, "today.")
        let shouted = "SEND DEVIKA RAO, I MEAN ARUN."
        XCTAssertEqual(TakebackResolver.resolve(shouted, terms: ["RAO", "ARUN"]).text, shouted)
        for prefix in ["Ask", "Ask Priya or", "Send"] {
            let raw = "\(prefix) Devika Rao, I mean Arun."
            XCTAssertEqual(TakebackResolver.resolve(raw, terms: ["Devika Rao"]).text, "\(prefix) Arun.")
            for terms in [["Devika"], ["Rao"], ["Devika", "Rao"]] {
                XCTAssertEqual(TakebackResolver.resolve(raw, terms: terms).text, raw)
                for before in ["", "Draft."] {
                    for reply in ["\(prefix) Devika Arun.", "\(prefix) Arun."] {
                        XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw, terms: terms), .tidy)
                    }
                }
            }
        }
        for before in ["", "Draft."] {
            let cost = "The cost is six hundred Indian rupees."
            XCTAssertEqual(ValidationGate.writerDecision("The cost is ₹600.", before: before, transcript: cost), .keep)
            for (amount, formatted, changed) in [("six hundred Indian rupees", "₹600", "¥600"),
                                                 ("three thousand Japanese yen", "¥3,000", "¥300"),
                                                 ("one hundred and two British pounds", "£102", "£102%"),
                                                 ("nine pounds fifty", "£9.50", "£9.05"),
                                                 ("nine pounds fifty five", "£9.55", "$9.55")] {
                let raw = "Ask Priya, I mean Arun to bring \(amount)."
                XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to bring \(formatted).", before: before, transcript: raw), .keep, raw)
                XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to bring \(changed).", before: before, transcript: raw), .tidy, raw)
            }
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to bring £9.50.", before: before,
                transcript: "Ask Priya, I mean Arun to bring nine pounds, fifty."), .tidy)
            XCTAssertEqual(ValidationGate.writerDecision("It costs ¥3,000.", before: before, transcript: "It costs three thousand Japanese yen."), .keep)
            XCTAssertEqual(ValidationGate.writerDecision("Pay Priya £102 today.", before: before,
                transcript: "Pay Priya one hundred and two British pounds today."), .keep)
            for reply in ["The cost is ¥600.", "The cost is ₹60.", "The cost is 600.", "The cost is ₹600%.", "The cost is ₹600, actually ₹60."] {
                XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: cost), .tidy, reply)
            }
            XCTAssertEqual(ValidationGate.writerDecision("Tell ₹600.", before: before, transcript: "Tell Priya six hundred Indian rupees."), .tidy)
        }
        for raw in ["ASK PRIYA BEFORE DEVIKA, I MEAN ARUN.", "ASK PRIYA WITHOUT DEVIKA, I MEAN ARUN.",
                    "TELL PRIYA CALL DEVIKA, I MEAN ARUN.", "Ask PRIYA NOT DEVIKA, I mean ARUN.",
                    "Ask PRIYA AND DEVIKA, I mean ARUN.", "Send PRIYA TO DEVIKA, I mean ARUN."] {
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
            XCTAssertEqual(TakebackResolver.resolve(raw, terms: ["DEVIKA", "ARUN"]).text, raw)
        }
        let adjacent = "Ask Priya Or Devika Rao, I mean Arun."
        XCTAssertEqual(TakebackResolver.resolve(adjacent).text, adjacent)
        XCTAssertEqual(TakebackResolver.resolve(adjacent, terms: ["Devika Rao"]).text, adjacent)
        XCTAssertEqual(TakebackResolver.resolve("Ask DEVIKA, I mean ARUN.", terms: ["DEVIKA", "ARUN"]).text, "Ask ARUN.")
        for replacement in ["Arun", "Slack"] {
            let raw = "Send Priya VoiceiQ, I mean \(replacement)."
            let expected = "Send Priya \(replacement)."
            XCTAssertEqual(TakebackResolver.resolve(raw, terms: ["VoiceiQ"]).text, raw)
            XCTAssertEqual(TakebackResolver.resolve("Send VoiceiQ, I mean \(replacement).", terms: ["VoiceiQ"]).text, "Send \(replacement).")
            for before in ["", field] {
                XCTAssertEqual(ValidationGate.writerDecision(expected, before: before, transcript: raw, terms: ["VoiceiQ"]), .tidy)
                XCTAssertEqual(ValidationGate.writerDecision("Send \(replacement).", before: before, transcript: raw, terms: ["VoiceiQ"]), .tidy)
            }
        }
        let aside = "Ask Priya, I mean, okay, let's ship it."
        let spelling = "With two Bs, I mean Kiran."
        XCTAssertEqual(TakebackResolver.resolve(spelling, terms: ["Bs"]).text, spelling)
        XCTAssertEqual(TakebackResolver.resolve("Send Priya VoiceiQ, I mean Arun.", terms: ["Priya", "VoiceiQ"]).text, "Send Priya VoiceiQ, I mean Arun.")
        XCTAssertEqual(TakebackResolver.resolve(aside, terms: ["OK", "okay"]).text, aside)
        XCTAssertEqual(ValidationGate.writerDecision("Ask OK, let's ship it.", before: "", transcript: aside,
            terms: ["OK"], rules: [.init(wrong: "okay", right: "OK")]), .tidy)
        for raw in ["Not Priya, I mean Arun.", "Skip Priya, I mean Arun.", "Without Priya, I mean Arun, we can't ship.",
                    "Only Priya, I mean Arun, can deploy.", "Review Priya, I mean Arun."] {
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
        }
        for (raw, expected) in [("Ask Priya, I mean Arun.", "ask Arun"), ("Ask Arun.", "ask Arun"),
                                ("Priya, I mean Arun.", "Arun.")] {
            let result = ValidationGate.tidyInsertion(before: "", resolved: TakebackResolver.resolve(raw, terms: ["Priya"]),
                style: .messages, language: "en", terms: ["Priya"], protected: [], rules: [])
            XCTAssertEqual(result.text, expected, raw)
        }
        for before in ["Subject: The deck", "Re: The Q4 plan", "Subject; The deck"] {
            XCTAssertEqual(ValidationGate.writerDecision("The build is green.", before: before, transcript: "Build is green."), .keep)
        }
        for before in ["", "Draft."] {
            for (raw, reply, untitled) in [("Dr. Priya, I mean Arun.", "Dr. Arun.", "Arun."),
                                           ("Ask Mx Priya, I mean Patel.", "Ask Mx Patel.", "Ask Patel."),
                                           ("Ask Dr. Priya, I mean Patel.", "Ask Dr. Patel.", "Ask Patel."),
                                           ("Ask Mr. Smith, I mean Jones.", "Ask Mr. Jones.", "Ask Jones."),
                                           ("Ask Prof. Priya, I mean Arun.", "Ask Prof. Arun.", "Ask Arun.")] {
                XCTAssertEqual(TakebackResolver.resolve(raw).text, reply)
                XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw), .keep)
                XCTAssertEqual(ValidationGate.writerDecision(untitled, before: before, transcript: raw), .tidy)
            }
            for separator in [":", ";"] {
                let prefix = "Budget\(separator) "
                for (amount, edit) in [("A hundred dollars.", "$100."), ("Twelve dollars.", "twelve dollars."),
                                       ("Twelve dollars, it is ready.", "$12, it's ready.")] {
                    XCTAssertEqual(ValidationGate.writerDecision(prefix + edit, before: before, transcript: prefix + amount), .keep, edit)
                }
                XCTAssertEqual(ValidationGate.writerDecision(prefix + "$101.", before: before, transcript: prefix + "A hundred dollars."), .tidy)
            }
            for (command, mark) in [("Exclamation mark", "!"), ("Question mark", "?"), ("Full stop", "."), ("Comma", ",")] {
                let reply = "Hi Priya\(mark) Send it."
                for raw in ["Hi Priya, \(command). Send it.", "Hi Priya \(command.lowercased()). Send it."] {
                    XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw), .keep, raw)
                    let result = ValidationGate.tidyInsertion(before: before, resolved: TakebackResolver.resolve(raw),
                        style: .sentences, language: "en", terms: [], protected: [], rules: [])
                    XCTAssertEqual(result.text, reply, raw)
                }
            }
            let budget = "Budget: Twelve dollars."
            XCTAssertEqual(ValidationGate.writerDecision("Budget: $12.", before: before, transcript: budget), .keep)
            XCTAssertEqual(ValidationGate.writerDecision("People: 25.", before: before, transcript: "People: Twenty five."), .keep)
            for changed in ["Budget: $13.", "Budget: £12.", "Budget: 12.", "Budget: $12 more."] {
                XCTAssertEqual(ValidationGate.writerDecision(changed, before: before, transcript: budget), .tidy, changed)
            }
            XCTAssertEqual(ValidationGate.writerDecision("Budget: $12.", before: before, transcript: budget, terms: ["Twelve"]), .tidy)
            for (command, gap) in [("New paragraph", "\n\n"), ("New line", "\n")] {
                let raw = "Hi Priya, \(command). Send it."
                XCTAssertEqual(ValidationGate.writerDecision("Hi Priya." + gap + "Send it.", before: before, transcript: raw), .keep)
                let result = ValidationGate.tidyInsertion(before: before, resolved: TakebackResolver.resolve(raw),
                    style: .sentences, language: "en", terms: [], protected: [], rules: [])
                XCTAssertEqual(result.text, "Hi Priya." + gap + "Send it.")
            }
            let agreement = "Ask Priya, I mean Arun to check if this tests fails."
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to check if these tests fail.", before: before,
                transcript: agreement), .keep)
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to check if those builds pass.", before: before,
                transcript: "Ask Priya, I mean Arun to check if that builds passes."), .keep)
            for change in ["these tests pass", "those tests fail", "these builds fail", "this test fails", "these tests never fail"] {
                XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to check if \(change).", before: before,
                    transcript: agreement), .tidy, change)
            }
            for (quantity, formatted) in [("five milligrams", "5mg"), ("five milligrams", "5 mg"),
                                          ("one gram", "1g"), ("twenty five kilograms", "25 kg"),
                                          ("two point zero five milligrams", "2.05mg"), ("three centimeters", "3 cm")] {
                let raw = "Ask Priya, I mean Arun to bring \(quantity)."
                XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to bring \(formatted).", before: before, transcript: raw), .keep, raw)
            }
            for wrong in ["5g", "50mg", "5Mg", "5 mg/kg", "5", "-5mg", "5% mg", "5mg%", "$5mg", "5mg extra"] {
                XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to bring \(wrong).", before: before,
                    transcript: "Ask Priya, I mean Arun to bring five milligrams."), .tidy, wrong)
            }
            for (command, gap) in [("New line", "\n"), ("Line break", "\n"), ("New paragraph", "\n\n")] {
                let raw = "Ask Priya, I mean Arun to send nine files. \(command). Check them."
                let reply = "Ask Arun to send 9 files.\(gap)Check them."
                XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw), .keep, raw)
                for wrong in ["Ask Arun to send 9 files. Check them.", "Ask Arun to send 9 files.\(gap)Delete them.",
                              "Ask Arun to send 9\(gap)files. Check them."] {
                    XCTAssertEqual(ValidationGate.writerDecision(wrong, before: before, transcript: raw), .tidy, wrong)
                }
            }
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to type a\ninto the field.", before: before,
                transcript: "Ask Priya, I mean Arun to type a new line into the field."), .tidy)
            for name in ["Arun", "Arun Rao"] {
                let raw = "Ask Priya, I mean \(name) to review it."
                let reply = "Ask \(name) to review it."
                XCTAssertEqual(TakebackResolver.resolve(raw).text, reply)
                XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw), .keep)
                XCTAssertEqual(ValidationGate.writerDecision("Ask \(name) to delete it.", before: before, transcript: raw), .tidy)
            }
        }
        for before in ["", "Draft."] {
            for (raw, reply) in [
                ("Ask Priya, I mean Arun to bring three hundred and five dollars.", "Ask Arun to bring $305."),
                ("Ask Priya, I mean Arun. Bring three hundred and five dollars.", "Ask Arun. Bring $305."),
                ("Ask Priya, I mean Arun to bring three hundred and five dollars and call.", "Ask Arun to bring $305 and call.")
            ] {
                XCTAssertEqual(ValidationGate.writerDecision(reply, before: before, transcript: raw), .keep, raw)
                let changed = reply.replacingOccurrences(of: "$305", with: "$350")
                XCTAssertEqual(ValidationGate.writerDecision(changed, before: before, transcript: raw), .tidy, raw)
            }
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun. Bring $305 call.", before: before,
                transcript: "Ask Priya, I mean Arun. Bring three hundred and five dollars and call."), .tidy)
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun. Bring $305.", before: before,
                transcript: "Ask Priya, I mean Arun. Bring three hundred, and five dollars."), .tidy)
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun. Bring lunch call.", before: before,
                transcript: "Ask Priya, I mean Arun. Bring lunch and call."), .tidy)
        }
        for (spoken, formatted, changed) in [("one point two", "1.2", "1.3"), ("one point zero two", "1.02", "1.2"),
                                             ("twenty one point two five", "21.25", "21.05"), ("1.02", "1.02", "1.2"),
                                             ("minus one point two", "-1.2", "1.2"), ("one point two percent", "1.2%", "1.2")] {
            let raw = "Ask Priya, I mean Arun to read chapter \(spoken)."
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to read chapter \(formatted).", before: "", transcript: raw), .keep, raw)
            XCTAssertEqual(ValidationGate.writerDecision("Ask Arun to read chapter \(changed).", before: "", transcript: raw), .tidy, raw)
        }
        for raw in ["Ask Priya, I mean Arun to Devika.", "Ask Priya, I mean Arun should go to review it.",
                    "Ask Priya, I mean Arun-to-review it.", "Ask Priya, I mean everyone to review it."] {
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
        }
        for (raw, expected) in [
            ("Ask Priya or Devika Rao, I mean Arun.", "Ask Priya or Arun."),
            ("Ask Priya Shah, I mean, Arun.", "Ask Arun."),
            ("Test on the Mac Mini, I mean, MacBook.", "Test on the MacBook."),
            ("Ask Priya Shah, not Priya Shah, Devika Rao.", "Ask Devika Rao."),
            ("Ask Priya, no wait, Devika.", "Ask Devika."),
            ("Ask Priya, actually, Devika.", "Ask Devika."),
            ("Don't ask Priya, I mean Arun.", "Don't ask Arun."),
            ("The clients' notes say ask Priya, I mean Arun.", "The clients' notes say ask Arun."),
            ("She said 'yes'. Ask Priya, I mean Arun.", "She said 'yes'. Ask Arun."),
            ("She said 'yes' and asked Priya, I mean Arun.", "She said 'yes' and asked Arun."),
            ("Ask Priya, I mean Devika Rao.", "Ask Devika Rao."),
            ("Ask May, I mean Arun.", "Ask Arun."),
            ("Ask Priya, I mean Arun, I mean Devika.", "Ask Devika.")
        ] {
            XCTAssertEqual(TakebackResolver.resolve(raw).text, expected, raw)
        }
        for (raw, expected) in [
            ("Dr. Priya, I mean Ms. Devika.", "Ms. Devika."),
            ("Use (Priya), I mean (Arun).", "Use (Arun)."),
            ("Use [ Priya ], I mean ( Arun ).", "Use ( Arun )."),
            (#"Use "Priya", I mean "Arun"."#, #"Use "Arun"."#),
            ("Use [Priya], I mean Arun.", "Use Arun."),
            ("Use (Priya, I mean Arun).", "Use (Arun)."),
            ("Devika, I mean Arun.", "Arun."),
            ("Priya Shah, I mean Arun, will attend.", "Arun, will attend."),
            ("Priya Shah, I mean everyone, will attend.", "everyone, will attend.")
        ] {
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
            let terms = raw.hasPrefix("Use") ? ["Priya", "Arun"] : ["Devika", "Priya Shah", "Dr. Priya", "Ms. Devika"]
            XCTAssertEqual(TakebackResolver.resolve(raw, terms: terms).text, expected)
        }
        for name in ["Juan de la Cruz", "María de los Santos", "Lotte van der Meer", "Ursula von der Leyen",
                     "J. Smith", "Jane A. Smith", "J.R. Smith", "A. J. Smith"] {
            let raw = "Ask \(name), I mean Arun."
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
            XCTAssertEqual(TakebackResolver.resolve(raw, terms: [name]).text, "Ask Arun.")
            let hybrid = "Ask \(name.split(separator: " ").dropLast().joined(separator: " ")) Arun."
            for before in ["", "Draft.", "\(name) is on call."] {
                XCTAssertEqual(ValidationGate.writerDecision(hybrid, before: before, transcript: raw), .tidy, hybrid)
                XCTAssertEqual(ValidationGate.writerDecision(raw, before: before, transcript: raw), .keep, raw)
            }
        }
        for (open, close) in [("open quote", "close quote"), ("quote", "unquote")] {
            let raw = "The exact wording was \(open) ask Priya, I mean Arun. \(close)"
            let written = #"The exact wording was "ask Priya, I mean Arun.""#
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw)
            XCTAssertEqual(Tidy.spoken(raw, style: .sentences, language: "en"), written)
            XCTAssertEqual(TakebackResolver.resolve(raw + ". Ask Maya, I mean Tara.").text, raw + ". Ask Tara.")
            for field in ["", "Priya"] {
                XCTAssertEqual(ValidationGate.writerDecision(written, before: field, transcript: raw), .keep)
            }
        }
        for (open, close) in [("\"", "\""), ("‘", "’"), ("'", "'"), ("«", "»"), ("“", "”")] {
            let raw = "Use label Alpha, I mean \(open)Beta, I mean Gamma.\(close)"
            let resolved = TakebackResolver.resolve(raw).text
            XCTAssertEqual(resolved, raw)
            XCTAssertEqual(Tidy.styled(resolved, style: .sentences, language: "en"), raw)
            XCTAssertEqual(ValidationGate.writerDecision("Use label Gamma.\(close)", before: "", transcript: raw), .tidy)
        }
        for unchanged in [
            "Ask(Priya), I mean Arun.",
            "Use label Alpha, I mean (Beta, see details).",
            #"Use label Alpha, "I mean" Beta."#,
            "Wait, I mean, Arun.", "Maybe, I mean, everyone.",
            "ASK PRIYA, I MEAN, CHECK THE LOGS.", "TELL DEVIKA, I MEAN, NEVER MIND.",
            "Ask Web, with two Bs, I mean, Kiran.", "Ask Hannah, with two Ns, I mean, Kiran.",
            "Ask Brooks, with two Os, I mean, Arun.", "Ask Smith, with a Y, I mean, Kiran.",
            "The exact wording was 'At the clients' request, ask Priya, I mean Arun.'",
            "The exact wording was ‘At the clients’ request, ask Priya, I mean Arun.’",
            "I met John, I mean, Seriously.",
            "We went to Paris, I mean, Wow.",
            "We're meeting Ann, I mean, Hi Ann.",
            "Ask Priya to meet on Monday, no wait, Tuesday.",
            "Ask Priya to send it to Arun, no wait, to Devika.",
            "Ask Priya to test on the Mac Mini, no wait, on the MacBook.",
            "Send Priya 15,000, no wait, 50,000 dollars.",
            "Meet on Tuesday, no wait, Wednesday.",
            "Bump the version to 1.2, no wait, 1.3 for the release.",
            "Hey Priya, I changed my mind, let's keep the venue.",
            "Hi Priya, on second thought, let's wait.",
            "Hey Priya, never mind, we're good.",
            "Did you ask Priya? Actually no, I haven't yet.",
            "Priya finished the draft. Actually wait, check the logs first.",
            "I emailed Priya yesterday. On second thought, let's hold the release.",
            "Ask Smith, with a Y, to review, I mean, Kiran.",
            "Ask Smith, with a Y, to call Arun, not Smith, Kiran.",
            "Send to Smith, with a Y, on Monday, I mean, to Kiran.",
            "We agreed on the Blue Room, I mean, on the surface, it looks fine.",
            "I worked on the Mac Mini, I mean, on the whole, it went well.",
            "Focus on the Launch Plan, I mean, on the budget.",
            "Meet Monday morning, I mean afternoon.",
            "Meet on Monday morning, I mean evening.",
            "Meet tomorrow morning, I mean afternoon.",
            "Meet in Room 5, I mean tomorrow.",
            "Gate 12, I mean, 12 PM.",
            "Book Room 5, I mean 6 PM.",
            "Ship in May 2025, I mean June 2026.",
            "Meet on Monday at 3:30 PM, I mean Tuesday at 4:00 PM.",
            "Ask Priya if she can join, I mean Devika.",
            "Ask Priya to check his draft, I mean Arun.",
            "Ask Priya to call someone, I mean Devika.",
            "Ask Priya to call the manager, I mean Devika.",
            "Check Priya's draft, I mean, Arun's draft is better.",
            "I talked to Priya, I mean, I talked to Devika too.",
            "Ask Priya to call her, I mean Devika.",
            "Ask Priya to email the report to him, I mean Arun.",
            "Ask Priya to call the team on Monday, I mean Arun.",
            "I sent it to the team, I mean to be fair, they did well.",
            "She said ‘Ask Priya, I mean Arun.’",
            "She said ‘Don’t ask Priya, I mean Arun.’",
            "The exact wording was 'Ask Priya, I mean Arun.'",
            "She said 'Don't ask Priya, I mean Arun.'",
            "She said 'Priya, I mean Arun.'",
            "Set the balance to -5, not +5, 6 dollars.",
            "Put it in storage, I mean in general, it is fine.",
            #"The example is "Send it to Priya, scratch that, send it to Arun.""#,
            "The exact wording was, “Ask Priya, I mean Arun.”",
            "She said “Call Priya,\nI mean Arun.”"
        ] {
            XCTAssertEqual(TakebackResolver.resolve(unchanged).text, unchanged)
        }
        for raw in ["Ask Priya to call Arun, scratch that, Devika will handle it.", "Ask Priya, no wait, Devika can do it.",
                    "Priya should go, scratch that, Devika should go."] {
            for before in ["", "Devika is away."] {
                XCTAssertFalse(ValidationGate.acceptedWithoutField("She will handle it.", before: before, transcript: raw))
            }
        }
        for answer in ["Ask Kyran to review.", "Ask Kiran to review."] {
            XCTAssertEqual(ValidationGate.writerDecision(answer, before: "", transcript: "Ask Smith, with a Y, to review, I mean, Kiran."), .tidy)
        }
        XCTAssertEqual(ValidationGate.writerDecision("Ship in June 2026.", before: "", transcript: "Ship in May 2025, I mean June 2026."), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Ask Arun.", before: "", transcript: "Ask Priya Shah, I mean, Arun.", terms: ["Priya Shah"]), .keep)
        XCTAssertEqual(TakebackResolver.resolve("Test on the Mac Mini, I mean, MacBook.", terms: ["Mac Mini"]).text, "Test on the MacBook.")
        XCTAssertEqual(ValidationGate.writerDecision("Wait, may I join?", before: "", transcript: "Wait. May I join?"), .keep)
        XCTAssertEqual(ValidationGate.writerDecision("may I ask Priya?", before: "Sure, ", transcript: "May I ask Priya?"), .keep)
        for before in ["", "Hi May, thanks for the draft.", "May is on call."] {
            XCTAssertEqual(ValidationGate.writerDecision("She sent the deck.", before: before, transcript: "May sent the deck."), .tidy)
            XCTAssertFalse(ValidationGate.acceptedWithoutField("She sent the deck.", before: before, transcript: "May sent the deck."))
            XCTAssertEqual(ValidationGate.writerDecision("Thanks, she sent the deck.", before: before, transcript: "Thanks, May sent the deck."), .tidy)
            XCTAssertEqual(ValidationGate.writerDecision("May sent the deck.", before: before, transcript: "May sent the deck."), .keep)
        }
        XCTAssertEqual(ValidationGate.writerDecision("Ask May and Priya.", before: "Hi May,", transcript: "Ask Priya."), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("I might join.", before: "May 2026.", transcript: "I may join."), .keep)
        for raw in ["May 32 people attend?", "May forty people attend?", "May 100 people attend?", "We May need more time."] {
            XCTAssertEqual(ValidationGate.writerDecision(raw.replacingOccurrences(of: "May", with: "may"), before: "", transcript: raw), .keep, raw)
        }
        for date in ["5 May", "2026 May", "May 31st", "May twenty first"] {
            XCTAssertEqual(ValidationGate.writerDecision("We meet tomorrow.", before: "", transcript: "We meet \(date)."), .tidy)
        }
        for date in ["May 5", "May 2026", "May fifth"] {
            XCTAssertEqual(ValidationGate.writerDecision("Works for me.", before: "", transcript: "\(date) works for me."), .tidy)
        }
        for month in ["May", "April", "June"] {
            XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask her to review it.", before: "Owner: \(month).",
                                                                transcript: "Ask \(month) to review it."))
        }
        let ambiguous = "Priya Shah, I mean Devika Rao, will attend."
        XCTAssertEqual(TakebackResolver.resolve(ambiguous).text, ambiguous)
        XCTAssertEqual(TakebackResolver.resolve(ambiguous, terms: ["Priya Shah"]).text, "Devika Rao, will attend.")
        let payment = "Ask Priya, I mean everyone, to pay five dollars."
        for amount in ["-$5", "$-5", "-5", "€-5", "$5"] {
            XCTAssertEqual(ValidationGate.writerDecision("Ask everyone to set the balance to \(amount).", before: "",
                transcript: "Ask Priya, I mean everyone, to set the balance to $-5."),
                ["-$5", "$-5"].contains(amount) ? .keep : .tidy, amount)
        }
        for amount in ["$5", "$6", "€5", "5"] {
            XCTAssertEqual(ValidationGate.writerDecision("Ask everyone to pay \(amount).", before: "", transcript: payment),
                           amount == "$5" ? .keep : .tidy, amount)
        }
        XCTAssertEqual(ValidationGate.writerDecision("Ask everyone to set the offset to 5.", before: "",
            transcript: "Ask Priya, I mean everyone, to set the offset to -5."), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Ask everyone for a 5-minute break.", before: "",
            transcript: "Ask Priya, I mean everyone, for a five minute break."), .keep)
        for (raw, written) in [
            ("Rely on Priya Shah, I mean, her.", "Rely on her."),
            ("Check on Devika Rao, I mean, them.", "Check on them."),
            ("Check on Priya Shah, I mean, on her.", "Check on her."),
            ("Check on Priya Shah, I mean, on Monday we ship.", "Check on Monday we ship."),
            ("Ask the manager about the Blue Room, I mean, the budget.", "Ask the manager about the budget."),
            ("I tested it on the Mac Mini, I mean, on the office laptop.", "I tested it on the office laptop."),
            ("I spoke to Devika. I mean, Arun can ship it today.", "Arun can ship it today."),
            ("Ask Devika about the report, I mean, Arun needs it today.", "Arun needs it today."),
            ("Tell Devika about the release, I mean, Slack is down.", "Slack is down."),
            ("Tell Devika, I mean, Arun already fixed it.", "Tell Arun already fixed it."),
            ("Tell Devika, I mean, Slack is down.", "Tell Slack is down."),
            ("Tell Devika, I mean, the GitHub build is broken.", "Tell the GitHub build is broken."),
            ("Send the draft to Priya, I mean, the GitHub issue is open.", "Send the GitHub issue is open."),
            ("Ask Priya about the file. Not that one, Notion.", "Ask Notion."),
            ("Email Arun about Devika, I mean, Arun is waiting for the update.", "Arun is waiting for the update."),
            ("Ask Arun about Devika, I mean, Arun needs the slides.", "Ask Arun needs the slides.")
        ] {
            XCTAssertEqual(TakebackResolver.resolve(raw).text, raw, raw)
            XCTAssertEqual(ValidationGate.writerDecision(written, before: field, transcript: raw), .tidy, raw)
            XCTAssertFalse(ValidationGate.acceptedWithoutField(written, before: field, transcript: raw), raw)
        }
        for (raw, written) in [("Push the release Today.", "Push the release today."), ("Meet at 3 PM.", "Meet at 3 p.m."),
                               ("Meet at 3 PM.", "Meet at 3 pm."), ("See you Tomorrow Morning.", "See you tomorrow morning.")] {
            XCTAssertEqual(ValidationGate.writerDecision(written, before: field, transcript: raw), .keep)
            XCTAssertTrue(ValidationGate.acceptedWithoutField(written, before: field, transcript: raw))
        }
        for (raw, written) in [("Open Voice IQ Webb.", "Open Voice IQ Webb."),
                               ("Hi Sam, Open Voice IQ Webb. Best, Dana", "Hi Sam, Open VoiceiQ Webb. Best, Dana")] {
            let result = ValidationGate.processedAnswer(written, start: .sameLine, before: field, transcript: raw,
                vocabulary: [], protected: ["Webb"], rules: [.init(wrong: "Voice IQ", right: "VoiceiQ")])
            XCTAssertEqual(result.decision, .keep)
            XCTAssertTrue(result.text.contains("VoiceiQ Webb"))
        }
        for before in ["", "Hi Devika, thanks for the draft.", "Owner: Priya."] {
            let explanations = ["with", "from", "by", "about"].map {
                ("Check the report \($0) Devika, I mean, the team needs it today.", "Check the report the team needs it today.")
            }
            for (raw, written) in explanations + [
                ("Ask Priya to call her, I mean Devika.", "Ask Devika to call her."),
                ("Ask Priya to email the report to him, I mean Arun.", "Ask Arun to email the report to him."),
                ("Ask Priya about the file, I mean, Notion.", "Ask Notion."),
                ("Ask Priya about Morgan, I mean Arun.", "Ask Arun about Morgan."),
                ("Ask PRIYA AND DEVIKA, I mean ARUN.", "Ask ARUN."),
                ("Ask Priya about room five on floor six, not room six on floor five, Sam.", "Ask Sam."),
                ("Tell Devika, I mean, five thirty.", "Tell 5:30."),
                ("Ask Priya Shah, Priya Shah has the keys.", "Ask Priya Shah, she has the keys."),
                ("Ask Dr. Priya, I mean Ms. Devika.", "Ask Ms. her."),
                ("Tell Dr. Priya Morgan has the key, I mean Arun has the key.", "Tell Arun has the key."),
                ("Ask Dr. Priya, I mean her.", "Ask her."),
                ("Tell Devika the report is ready. Ask Priya to review it, scratch that.", "Tell her the report is ready."),
                ("The report is ready. Ask Priya to review it, sorry.", "The report is ready."),
                ("The report is ready. Ask Priya to review it, scratch that.", "The report is ready. Ask her to review it."),
                ("Send it to Priya and tell the team, I mean send it to Arun and tell the team.", "Send it to Arun tell the team."),
                ("Ask Devika about the report, I mean, the budget.", "Ask the budget."),
                ("Ask Devika directly about the report, I mean about the budget.", "Ask about the budget."),
                ("Ask Devika to review it on Monday, I mean, on Tuesday.", "Ask on Tuesday."),
                ("Ask Priya about the draft. Not that one, the slides.", "The slides."),
                ("Ask Priya about the draft. Not that one, the slides.", "Ask the slides."),
                ("Ask Priya about the blue room, not that one, the green room.", "Ask the green room."),
                ("Email Priya Morgan, I mean Arun.", "Email Arun morgan."),
                ("Email Priya: Priya will approve it.", "Email Priya: she will approve it."),
                ("Ask Priya, Priya has the key.", "Ask Priya, she has the key."),
                ("Ask Priya Priya has the key.", "Ask Priya. She has the key."),
                ("Ask Priya to call.", "Ask Priya and Priya to call."),
                ("Ask Priya Priya has the key.", "Ask Priya, she has the key."),
                ("Tell Devika Devika will handle it.", "Tell Devika. She will handle it."),
                ("Ask Priya Shah Priya Shah will approve it.", "Ask Priya Shah. She will approve it."),
                ("Ask Priya, Priya has the key.", "Ask Priya has the key."),
                ("Ask Priya, Priya, to review it.", "Ask Priya to review it."),
                ("Ask Priya; Priya to review it.", "Ask Priya to review it."),
                ("Ask Priya, Priya to review it.", "Ask her to review it."),
                ("Ask Priya, Priya to review it.", "Priya to review it."),
                ("Ask Priya - Priya has the key.", "Ask Priya - she has the key."),
                ("Meet with Devika, I mean, it's urgent.", "Meet with it's urgent."),
                ("Meet with Devika, I mean, her.", "Meet with her.")
            ] {
                XCTAssertEqual(ValidationGate.writerDecision(written, before: before, transcript: raw), .tidy, raw)
                XCTAssertFalse(ValidationGate.acceptedWithoutField(written, before: before, transcript: raw), raw)
            }
            XCTAssertEqual(ValidationGate.writerDecision("Send Arun voiceiq.", before: before,
                transcript: "Send Priya VoiceiQ, I mean Arun.", terms: ["VoiceiQ"]), .tidy)
            XCTAssertFalse(ValidationGate.acceptedWithoutField("Send Arun voiceiq.", before: before,
                transcript: "Send Priya VoiceiQ, I mean Arun.", terms: ["VoiceiQ"]))
            let loud = "Ask PRIYA AND DEVIKA, I mean ARUN."
            XCTAssertFalse(ValidationGate.acceptedWithoutField("Ask PRIYA AND ARUN.", before: before, transcript: loud))
            XCTAssertFalse(ValidationGate.acceptedWithoutField("Ask PRIYA AND ARUN.", before: before, transcript: loud, terms: ["DEVIKA", "ARUN"]))
            for (raw, written) in [
                ("Ask Priya, Priya to review it.", "Ask Priya to review it."),
                ("Tell Devika - Devika to call back.", "Tell Devika to call back."),
                ("Ask Priya Shah Priya Shah to call.", "Ask Priya Shah to call."),
                ("Ask Dr. Priya, I mean Ms. Devika.", "Ask Ms. Devika."),
                ("Ask Prof. Priya, I mean Arun.", "Ask Prof. Arun."),
                ("Ask Priya about Morgan, I mean Arun.", "Ask Priya about Arun."),
                ("Tell Priya we're running late, sorry, I hit traffic on the highway.", "Tell Priya we're running late, sorry, I hit traffic on the highway."),
                ("We should ship it on Monday, I mean, Friday is too late.", "We should ship it on Monday, Friday is too late."),
            ] {
                XCTAssertEqual(ValidationGate.writerDecision(written, before: before, transcript: raw), .keep, raw)
                XCTAssertTrue(ValidationGate.acceptedWithoutField(written, before: before, transcript: raw), raw)
            }
        }
        XCTAssertEqual(ValidationGate.writerDecision("Use the old key, use the new key.", before: "Sounds good.",
            transcript: "Use the old key, sorry, use the new key."), .retry)
        XCTAssertFalse(ValidationGate.acceptedWithoutField("Use the old key, use the new key.", before: "Sounds good.",
            transcript: "Use the old key, sorry, use the new key."))
        for (raw, written, before) in [
            ("standup at nine", "Stand-up at 9.", ""),
            ("Let's meet tomorrow standup at nine", "Let's meet tomorrow. Stand-up at 9.", ""),
            ("Tomorrow. Standup at nine.", "Tomorrow, stand-up at 9.", ""),
            ("Standup at nine.", "stand-up at 9.", "We should have a")
        ] {
            XCTAssertEqual(ValidationGate.writerDecision(written, before: before, transcript: raw,
                terms: ["stand-up"], rules: [.init(wrong: "standup", right: "stand-up")]), .keep, raw)
        }
        XCTAssertEqual(ValidationGate.writerDecision("Run NPM install.", before: "", transcript: "Run EN PEE EM install.",
            rules: [.init(wrong: "NPM", right: "npm"), .init(wrong: "en pee em", right: "npm")]), .keep)
        XCTAssertEqual(ValidationGate.writerDecision("Privet Moskva zavtra.", before: "", transcript: "Привет москва завтра",
            outputScript: .roman, terms: ["москва"]), .tidy)
        for before in ["", "Draft."] {
            XCTAssertEqual(ValidationGate.processedAnswer("Open VoiceiQ.", start: .sameLine, before: before,
                transcript: "Open Slack, I mean, VQ.", terms: ["VoiceiQ", "VQ"], vocabulary: ["VoiceiQ"],
                rules: [.init(wrong: "VQ", right: "VoiceiQ")]).decision, .tidy)
            let answer = ValidationGate.processedAnswer("Message VoiceiQ.", start: .sameLine, before: before,
                transcript: "Message Slack, I mean, VQ.", terms: ["VoiceiQ", "VQ"], vocabulary: ["VoiceiQ"],
                rules: [.init(wrong: "VQ", right: "VoiceiQ")])
            XCTAssertEqual(answer.decision, .keep)
            XCTAssertEqual(answer.text, "Message VoiceiQ.")
        }
        let mail = "Hi Sam, follow-up is ready. Best, Dana"
        let item = "Two, rent a car."
        XCTAssertEqual(ValidationGate.writerDecision(item, before: "1. Item two.", transcript: item), .keep)
        let numbered = ValidationGate.processedAnswer(item, start: .sameLine, before: "1. Item two.",
                                                      transcript: item, vocabulary: [])
        XCTAssertEqual(numbered.decision, .keep)
        XCTAssertEqual(numbered.text, "2. Rent a car.")
        XCTAssertEqual(ValidationGate.writerDecision("3. Rent a car.", before: "1. Item two.", transcript: item), .retry)
        let rules = [ReplacementEngine.Rule(wrong: "2", right: "second")]
        XCTAssertEqual(ValidationGate.writerDecision(item, before: "1. Item two.", transcript: item, rules: rules), .keep)
        XCTAssertEqual(ValidationGate.processedAnswer(item, start: .sameLine, before: "1. Item two.",
            transcript: item, vocabulary: [], rules: rules).decision, .retry)
        let silence = ValidationGate.processedAnswer("", start: .sameLine, before: "", transcript: "Ask Priya to join.", vocabulary: [])
        XCTAssertEqual(silence.decision, .keep)
        XCTAssertTrue(silence.text.isEmpty)
        XCTAssertFalse(ValidationGate.acceptedWithoutField("", before: "Owner: Priya.", transcript: "Ask Priya to join."))
        let laidOut = ValidationGate.processedAnswer(mail, start: .sameLine, before: "", transcript: mail,
                                                     terms: ["follow-up"], vocabulary: ["follow-up"])
        XCTAssertEqual(laidOut.decision, .keep)
        XCTAssertEqual(laidOut.text, "Hi Sam,\n\nFollow-up is ready.\n\nBest,\nDana")
        for label in ["everyone", "the team", "all of us", "the group", "twenty five", "25"] {
            XCTAssertEqual(ValidationGate.writerDecision("Ask \(label).", before: "", transcript: "Ask Priya, I mean, \(label)."), .keep)
            XCTAssertEqual(ValidationGate.writerDecision("Ask \(label).", before: "", transcript: "Ask Priya about it, I mean, \(label)."), .tidy)
        }
        let screen = PromptV1.resolvedSpellings("Open Web and ask web with two Bs for it.", shown: ["webb"])
        XCTAssertEqual(screen.text, "Open Web and ask webb for it.")
        XCTAssertEqual(screen.protected, ["webb"])
        for before in ["", "Draft."] {
            for (heard, written, shown, expected) in [
                ("Rama Krishnan", "Ramakrishnan", "Owner: Ramakrishnan", ValidationGate.WriterDecision.keep),
                ("Github", "GitHub", "GitHub", .keep),
                ("Github", "GitHub", "GitHubEnterprise", .tidy),
                ("Github", "GitHub", "GITHUB", .tidy),
                ("Rama Krishnan", "Ramakrishnan", "", .tidy),
                ("Rama, Krishnan", "Ramakrishnan", "Ramakrishnan", .tidy),
                ("Rama Krishnan", "Ramakrishna", "Ramakrishna", .tidy),
                ("Not Priya", "NotPriya", "NotPriya", .tidy),
                ("Karan", "Kiran", "Kiran", .tidy)
            ] {
                let raw = "Please ask \(heard) to review it."
                let reply = "Please ask \(written) to review it."
                let result = ValidationGate.processedAnswer(reply, start: .sameLine, before: before,
                    resolved: TakebackResolver.resolve(raw), outputScript: .native, terms: [], vocabulary: [],
                    protected: [], rules: [], customRules: "", screenText: shown.isEmpty ? [] : [shown])
                XCTAssertEqual(result.decision, expected, raw)
            }
            XCTAssertEqual(ValidationGate.writerDecision("Plan A. $12.", before: before, transcript: "Plan A. Twelve dollars."), .keep)
            XCTAssertEqual(ValidationGate.writerDecision("Plan B. 25 people.", before: before, transcript: "Plan B. Twenty five people."), .keep)
        }
        for (raw, written) in [
            ("Tell Devika Priya has the key, I mean Arun has the key.", "Tell Arun has the key."),
            ("Call Priya: Priya has the key.", "Call Priya: she has the key."),
            ("I spoke to Devika. I mean, we can ship it today.", "We can ship it today."),
            ("I spoke to Devika. I mean, I can ship it today.", "I can ship it today."),
            ("I spoke to Devika. I mean, we can ship it to you.", "We can ship it to you."),
            ("I spoke to Devika, I mean, we can ship it today.", "We can ship it today."),
            ("Check the report for Devika, I mean, the team needs it today.", "Check the report the team needs it today."),
            ("Ship the build for Devika, I mean, the tests are already green.", "Ship the build and the tests are already green."),
            ("Ask Devika, I mean, the team.", "Ask and the team."),
            ("Ask Devika to contact Priya, I mean Arun.", "Ask Arun."),
            ("Ask Devika and Priya, I mean Arun.", "Ask Arun."),
            ("Ask Priya, I mean Arun, I mean Devika.", "Ask Arun."),
            ("Ask Priya, I mean Arun, I mean Devika.", "Ask her. Devika."),
            ("Ask Morgan to call Priya, I mean Arun, I mean Devika.", "Ask her to call Devika."),
            ("Ask Priya, I mean Arun on Monday, I mean Tuesday.", "Ask Tuesday."),
            ("Ask Priya to call Arun, scratch that, ask Devika to email Morgan.", "Ask Devika to email her."),
            ("Ask Priya to call Arun, scratch that, Morgan.", "Ask Morgan."),
            ("Tell Lee. Ask Priya to call Arun, scratch that, ask Devika to email Morgan.", "Tell her. Ask Devika to email Morgan."),
            ("Ask Devika about the report, I mean about the budget.", "Ask about the budget."),
            ("Ask Devika about the report, I mean ask about the budget.", "Ask about the budget."),
            ("Ask Priya about the Blue Room. Not that one, the Green Room.", "Ask about the Green Room."),
            ("Send it to Devika, I mean Arun.", "Send it to her. Arun."),
            ("Ask Devika on Monday, I mean on Tuesday.", "Ask her on Tuesday."),
            ("Ask Devika, I mean, the team.", "Ask the team for her."),
            ("Tell Devika, actually, we can ship it today.", "Tell her, we can ship it today."),
            ("Ship the build for Devika, sorry, the tests are already green.", "Ship the build for her, the tests are already green."),
            ("Ask Priya about the Blue Room. Not that one, the Green Room.", "Ask her about the Green Room."),
            ("Ask Priya about the Blue Room, not that one, the Green Room.", "Ask her about the Green Room.")
        ] {
            for before in ["", "Hi Devika, thanks for the draft.", "Owner: Priya."] {
                XCTAssertEqual(ValidationGate.writerDecision(written, before: before, transcript: raw), .tidy, raw)
            }
        }
        for (raw, written) in [
            ("Send it to Devika, I mean Arun.", "Send it to Arun."),
            ("Call Priya Priya for the key.", "Call Priya for the key."),
            ("Ask Priya, I mean Arun, I mean Devika.", "Ask Devika."),
            ("Ask Priya, I mean, Arun, sorry, Devika, I mean Morgan.", "Ask Morgan."),
            ("Ask Morgan to call Priya, I mean Arun, I mean Devika.", "Ask Morgan to call Devika."),
            ("Ask Devika to contact Priya, I mean Arun.", "Ask Devika to contact Arun."),
            ("Test on the Mac Mini, sorry, Mac Pro.", "Test on the Mac Pro."),
        ] {
            for before in ["", "Owner: Priya."] {
                XCTAssertEqual(ValidationGate.writerDecision(written, before: before, transcript: raw), .keep, raw)
                XCTAssertTrue(ValidationGate.acceptedWithoutField(written, before: before, transcript: raw), raw)
            }
        }
        for (term, raw, written) in [
            ("Dana Smith", "Ask dana Smith, with a Y.", "Ask Dana Smyth."),
            ("Priya Shah", "Ask Priya Shah, I mean Patel, to review it.", "Ask Patel to review it."),
            ("Lee-Ann Shah", "Ask Lee-Ann Shah, I mean Patel, to review it.", "Ask Patel to review it.")
        ] {
            XCTAssertEqual(ValidationGate.writerDecision(written, before: "", transcript: raw, terms: [term]), .keep)
            XCTAssertTrue(ValidationGate.acceptedWithoutField(written, before: field, transcript: raw, terms: [term]))
        }
        for written in ["Ask Patel to review it.", "Ask Lee Ann Patel to review it.", "Ask lee-ann Patel to review it.", "Ask Lee-Ann to review it."] {
            XCTAssertEqual(ValidationGate.writerDecision(written, before: field,
                transcript: "Ask lee-ann Shah, I mean Patel, to review it.", terms: ["Lee-Ann Shah"]), .tidy, written)
        }
        for written in ["Ask Smyth.", "Ask dana Smyth.", "Ask Dana Smith."] {
            XCTAssertEqual(ValidationGate.writerDecision(written, before: "", transcript: "Ask dana Smith, with a Y.",
                                                         terms: ["Dana Smith"]), .tidy, written)
        }
        let split = "Ask Priya Shah to review it."
        for reply in ["Ask Priya Ask Priya to review it.", "Priya to review it."] {
            let result = ValidationGate.processedAnswer(reply, start: .sameLine, before: "Ask Priya",
                transcript: "Ask Priya to review it.", vocabulary: [])
            XCTAssertEqual(result.decision, .tidy, reply)
        }
        for (before, raw, bad, terms) in [
            ("Ask Priya", "Ask Priya to review the report.", "Ask her to review the report.", []),
            ("Ask Priya,", "Ask Priya to review the report.", "Ask her to review the report.", []),
            ("Tell Devika", "Tell Devika to send the report.", "Tell her to send the report.", []),
            ("Ask Priya", split, "Ask her Shah to review it.", ["Priya Shah"])
        ] {
            XCTAssertEqual(ValidationGate.writerDecision(bad, before: before, transcript: raw, terms: terms), .tidy)
            XCTAssertFalse(ValidationGate.acceptedWithoutField(bad, before: before, transcript: raw, terms: terms))
            XCTAssertEqual(ValidationGate.processedAnswer(bad, start: .sameLine, before: before, transcript: raw,
                terms: terms, vocabulary: terms).decision, .tidy)
            let correct = ValidationGate.processedAnswer(raw, start: .sameLine, before: before, transcript: raw,
                terms: terms, vocabulary: terms)
            XCTAssertEqual(correct.decision, .keep)
            XCTAssertEqual(correct.text, String(raw.dropFirst(before.trimmingCharacters(in: .punctuationCharacters).count + 1)))
        }
        let around = SurroundingText(before: "Ask Priya", after: "")
        for reply in [split, "Shah to review it."] {
            let result = ValidationGate.processedAnswer(reply, start: .sameLine, before: around.before,
                transcript: split, terms: ["Priya Shah"], vocabulary: ["Priya Shah"])
            XCTAssertEqual(result.decision, .keep)
            XCTAssertEqual(around.fitted(result.text), " Shah to review it.")
            XCTAssertEqual(around.before + around.fitted(result.text), split)
        }
        XCTAssertEqual(ValidationGate.droppingRestart(split, before: around.before, transcript: split), "Shah to review it.")
        XCTAssertFalse(ValidationGate.acceptedWithoutField("to review it.", before: around.before, transcript: split, terms: ["Priya Shah"]))
        XCTAssertEqual(ValidationGate.writerDecision("Ask O'Konnor to join.", before: "",
                                                     transcript: "Ask O'Connor, with a K, to join."), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Privet Moskva zavtra.", before: "",
                                                     transcript: "Привет Москва завтра", outputScript: .roman), .tidy)
        for (written, before, said) in [
            ("Ask everyone to review it.", "Owner: Priya.", "Ask Priya, I mean, everyone, to review it."),
            ("Ask Priya to review it.", "Owner: Priya.", "Ask Priya Priya to review it."),
            ("Ask Priya to review it.", "Owner: Priya.", "Ask Priya Priya Priya to review it."),
            ("Ask Priya to review 5 files.", "Owner: Priya.", "Ask Priya Priya to review five files."),
            ("Ask Priya Shah to review it.", "Owner: Priya Shah.", "Ask Priya Shah, Priya Shah to review it."),
            ("Send it to the team before Friday.", "Owner: Priya.", "Send it to Priya, I mean, the team, before Friday."),
            ("Push the release tomorrow.", "Release: Today", "Push the release Today. I mean tomorrow."),
            ("Send 25.", "Build: Main.", "Send Main, I mean, twenty five."),
        ] {
            XCTAssertFalse(ValidationGate.writesAgainWithoutField(written, before: before, transcript: said), said)
        }
        for (written, before, said) in [
            ("Use 25.", "Build: Main.", "Use Main, I mean, twenty five."),
            ("Tag Arun on the PR.", "Sounds good.", "Tag Priya, I mean, Arun, on the PR."),
            ("Ask Priya to review it.", "Owner: Priya.", "Ask Priya to, ask Priya to review it."),
            ("I ran the test on the office laptop.", "Devices: Mac Mini.",
             "I ran the test on the Mac Mini, I mean on office laptop."),
            ("The app crashes on the office laptop.", "Devices: Mac Mini.", "The app crash on the Mac Mini, I mean on the office laptop."),
            ("The app ran on the office laptop.", "Devices: Mac Mini.", "The app runned on the Mac Mini, I mean on the office laptop."),
            ("I tested it on the office laptop that runs Linux.", "Devices: Mac Mini.",
             "I tested it on the Mac Mini, I mean on the office laptop that run Linux."),
            ("I tested it on the laptops that run Linux.", "Devices: Mac Mini.",
             "I tested it on the Mac Mini, I mean on the laptop that run Linux."),
            ("On Monday I tested it on the office laptop that runs Linux.", "Devices: Mac Mini.",
             "On Monday I tested it on the Mac Mini, I mean on the office laptop that run Linux."),
            ("I tested the build on the office laptop that runs Linux.", "Devices: Mac Mini.",
             "I tested the build on the Mac Mini, I mean the office laptop that run Linux."),
            ("The app crashes on the office laptop.", "Devices: Mac Mini.", "The app crash on the Mac Mini, I mean, the office laptop."),
            ("I tested the build on the office laptop that's on my desk.", "Devices: Mac Mini.",
             "I tested the build on the Mac Mini, I mean, the office laptop that is on my desk."),
            ("Got the office laptop. Check the logs.", "Devices: Mac Mini.", "Got the Mac Mini, I mean, the office laptop. Check the logs."),
            ("I tested it on the laptop, and it froze.", "Devices: Mac Mini.", "I tested it on the Mac Mini, I mean, laptop, and it froze."),
        ] {
            XCTAssertEqual(TakebackResolver.resolve(said).text, said)
            XCTAssertEqual(ValidationGate.writerDecision(written, before: before, transcript: said), .tidy, said)
        }
        // A "not" that replaces nothing said before hides no name the writer dropped.
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("We meet to plan.", before: "Notes: Tuesday sync.",
                                                             transcript: "We meet on Tuesday, not Monday, to plan."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("We meet to plan.", before: "Notes: Tuesday sync.",
                                                             transcript: "We meet on Tuesday, not on Monday, to plan."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask her about room 5 to confirm.", before: "Owner: Priya.",
                                                             transcript: "Ask Priya about room five, not room 6, to confirm."))
        for (written, said) in [("Ask her next Tuesday to review it.", "Ask Priya next Tuesday, not next Monday, to review it."),
                                ("Ask her on Wednesday.", "Ask Priya on Tuesday. Not Tuesday, Wednesday."),
                                ("Ask her on Wednesday.", "Ask Priya on Tuesday, sorry, Wednesday."),
                                ("Ask her about the version 2 to confirm.", "Ask Priya about the version two, not the version one, to confirm."),
                                ("Ask her about the room 5 to confirm.", "Ask Priya about the room five, not the room one, to confirm."),
                                ("Ask her for two copies before Friday.", "Ask Priya for two copies, not one, before Friday."),
                                ("Ask her about the room booking to confirm.", "Ask Priya about the room booking, not room one, to confirm."),
                                ("Ask her about the room booking to confirm.", "Ask Priya about the room booking, not the room one booking, to confirm."),
                                ("Ask her after Tuesday to confirm.", "Ask Priya after Tuesday, not before Tuesday, to confirm."),
                                ("Ask her before the meeting to confirm.", "Ask Priya before the meeting, not during the meeting, to confirm."),
                                ("Ask her for under 50 to confirm.", "Ask Priya for under 50, not over 50, to confirm."),
                                ("Ask her next Tuesday please to review it.", "Ask Priya next Tuesday, not next Monday please, to review it."),
                                ("Ask her about room 5 to confirm.", "Ask Priya about room five, not room one, to confirm."),
                                ("Ask her about the room 5 booking.", "Ask Priya about the room five booking, not the room one booking, please."),
                                ("Ask her in the Blue Room to review it.", "Ask Priya in the Blue Room, not the Green one, to review it."),
                                ("Ask her about the meeting to confirm.", "Ask Priya about the meeting, not that one on Monday, to confirm."),
                                ("Ask her in the Blue Room to review it.", "Ask Priya in the Blue Room, not the Green Room, to review it."),
                                ("Ask her this morning to review it.", "Ask Priya this morning, not this afternoon, to review it.")] {
            XCTAssertTrue(ValidationGate.writesAgainWithoutField(written, before: "Owner: Priya.", transcript: said), said)
        }
        // A replacement of the clause's tail leaves the words before it covered.
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask her to review it on Tuesday.", before: "Owner: Priya.",
                                                             transcript: "Ask Priya to review it on Monday, I mean, on Tuesday."))
        // "I mean" that only fills a pause takes nothing back; one that swaps like for like does.
        // An aside cue the writer kept as content takes nothing back either.
        for (written, said) in [("We should ship it today, the tests are already green.", "We should ship it today, I mean, the tests are already green."),
                                ("It's a small change, sorry, we can ship it today.", "It's a small change, sorry, we can ship it today."),
                                ("We should ship it today, wait, the tests are already green.", "We should ship it today, wait, the tests are already green."),
                                ("Ship it today, or rather, the tests are green so we can.", "Ship it today, or rather, the tests are green so we can."),
                                ("Ping Arun on the PR.", "Ping Priya, I mean, Arun, on the PR."),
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
            XCTAssertFalse(ValidationGate.writesAgainWithoutField(written, before: "Sounds good.", transcript: said), said)
        }
        let mean = "It's a small change, I mean, we can ship it today."
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("It's a small change, we can ship it today.",
                                                              before: "Thanks, that fixed the build.", transcript: mean))
        // A kept clause is not taken back, so a name the field holds is still missed.
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Check his latest draft.", before: "Arun sent the deck.",
                                                             transcript: "Check Arun's, I mean, latest draft."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask her to join.", before: "", transcript: "Ask Devika to join."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask Arun to join.", before: "Meeting.", transcript: "Ask Devika to join."))
        XCTAssertEqual(ValidationGate.writerDecision("Ask her to join.", before: "", transcript: "Ask Devika to join."), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Ask devika to join.", before: "", transcript: "Ask Devika to join."), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Call Priya; she has the key.", before: "", transcript: "Call Priya; Priya has the key."), .tidy)
        for start in ["Five people confirmed. Ask Priya for six copies", "Ask Priya for five copies"] {
            let written = start.replacingOccurrences(of: "Priya", with: "her") + " before Friday."
            XCTAssertEqual(ValidationGate.writerDecision(written, before: "", transcript: start + ", not 5, before Friday."), .tidy)
        }
        XCTAssertEqual(ValidationGate.writerDecision("His name is Steve.", before: "", transcript: "His name is S A R F R A Z."), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("The client is Sarfraz, add him.", before: "",
                                                     transcript: "The client is Sarfaraz, S A R F R A Z, add him."), .keep)
        XCTAssertEqual(ValidationGate.writerDecision("Use Acme tomorrow.", before: "", transcript: "Use acme tomorrow.", terms: ["Acme"]), .keep)
        XCTAssertEqual(ValidationGate.writerDecision("Use acme tomorrow.", before: "", transcript: "Use acme tomorrow.", terms: ["Acme"]), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Ask Smyth.", before: "", transcript: "Ask Smith, with a Y.", terms: ["Smith"]), .keep)
        XCTAssertEqual(ValidationGate.writerDecision("They sent it.", before: "", transcript: "acme sent it.", terms: ["acme"]), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Use blue dark sky.", before: "", transcript: "Use blue sky.", terms: ["blue sky"]), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Use azure.", before: "", transcript: "Use blue.", terms: ["blue sky"]), .keep)
        XCTAssertEqual(ValidationGate.writerDecision("Ask lee ann.", before: "", transcript: "Ask lee-ann.", protected: ["lee-ann"]), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Ask lee-ann.", before: "", transcript: "Ask lee-ann.", protected: ["lee-ann"]), .keep)
        XCTAssertEqual(ValidationGate.writerDecision("Ask Arun.", before: "", transcript: "Ask lee-ann, I mean, Arun.", protected: ["lee-ann"]), .keep)
        XCTAssertFalse(ValidationGate.acceptedWithoutField("They sent it.", before: "", transcript: "acme sent it.", terms: ["acme"]))
        for (written, said) in [("Tell her, we can ship it today.", "Tell Devika, I mean, we can ship it today."),
                                ("I'll send it to you right now.", "I'll send it to Devika, I mean, right now."),
                                ("Tell me if she can join.", "Tell me if Devika, I mean, can join."),
                                ("Let her know, we can ship it today.", "Tell Devika, I mean, we can ship it today."),
                                ("Ping her, we can ship it today.", "Tell Devika, I mean, we can ship it today."),
                                ("Ping her we can ship it today.", "Tell Devika, I mean, we can ship it today."),
                                ("Tell Morgan we can ship it today.", "Tell Devika, I mean, we can ship it today."),
                                ("Tell her. 5:30.", "Tell Devika, I mean, five thirty."),
                                ("Tell 5:45.", "Tell Devika, I mean, five thirty."),
                                ("Tell her to review it.", "Tell Devika Devika to review it."),
                                ("Tell her. Tell Devika tomorrow.", "Tell Devika. Tell Devika tomorrow."),
                                ("Tell her, please do.", "Tell Devika, I mean, please do."),
                                ("Ship the build for her the tests are green.", "Ship the build for Devika, I mean, the tests are green."),
                                ("Tell her, tell the team today.", "Tell Devika, I mean, tell the team today."),
                                ("Tell her, we can ship it. Ask Devika tomorrow.", "Tell Devika, I mean, we can ship it. Ask Devika tomorrow."),
                                ("Ship the build. The tests are already green.", "Ship the build for Devika, I mean, the tests are already green."),
                                ("Ship the build, the tests are already green.", "Ship the build for Devika, I mean, the tests are already green."),
                                ("Move the meeting on the Tuesday afternoon slot.", "Move the meeting with Devika on Monday, I mean, the Tuesday afternoon slot."),
                                ("I sent her the build, to be honest we can ship it.", "I sent the build to Devika, I mean, to be honest we can ship it."),
                                ("I sent her the build. To be honest, we can ship it.", "I sent the build to Devika, I mean, to be honest we can ship it."),
                                ("I spoke to her, to be honest it went well.", "I spoke to Devika, I mean, to be honest it went well."),
                                ("I spoke to her, to be honest the app runs well.", "I spoke to Devika, I mean, to be honest the app run well."),
                                ("I sent the test to her, to be honest it went well.", "I sent test to Devika, I mean, to be honest it went well."),
                                ("Ship the build for her, the tests are already green.", "Ship the build for Devika, I mean, the tests are already green."),
                                ("Ship the build for her, tests on Arun's branch are already green.",
                                 "Ship the build for Devika, I mean, the tests on Arun's branch are already green."),
                                ("Ship the build for her, the CI tests are green. Tell QA.",
                                 "Ship the build for Devika, I mean, the CI tests are green. Tell the team, scratch that, tell QA."),
                                ("Tell her we need 5, we can order more tomorrow.", "Tell Devika we need five, I mean, we can order more tomorrow.")] {
            XCTAssertTrue(ValidationGate.writesAgainWithoutField(written, before: "Hi Devika, thanks for the draft.", transcript: said), said)
        }
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Tell her it's a small change, we can ship it today.",
                                                             before: "Hi Devika, thanks for the draft.",
                                                             transcript: "Tell Devika it's a small change, I mean, we can ship it today."))
    }

    /// The writer answered a request about the email in the field, with the
    /// field and again without it: neither answer goes in, so the app
    /// inserts the transcript tidied. An answer that writes what was said does.
    func testAnAnswerChangedWithAndWithoutTheFieldIsNotKept() {
        let email = "From: Maya Chen\nSubject: Team dinner Friday\nHi, can you join the team dinner on Friday at 7? Let me know.\n"
        let raw = "reply to this email saying yes"
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Yes.", before: email, transcript: raw))
        XCTAssertFalse(ValidationGate.acceptedWithoutField("Yes.", before: email, transcript: raw))
        XCTAssertFalse(ValidationGate.acceptedWithoutField("CLEAN:", before: email, transcript: raw))
        XCTAssertTrue(ValidationGate.acceptedWithoutField("Reply to this email saying yes.", before: email, transcript: raw))
    }

    /// The writer repeated the line's marker or greeting that the field
    /// already holds; the field would show it twice.
    func testDropsTextTheFieldAlreadyEndsWith() {
        XCTAssertEqual(ValidationGate.droppingEcho("[2] The caterer needs a head count.", before: "[1] Venue booked.\n[2] ",
                                                   transcript: "okay so the caterer needs a head count"),
                       "The caterer needs a head count.")
        XCTAssertEqual(ValidationGate.droppingEcho("- Phone charger\n- Adapter", before: "Packing\n- Passport\n- ",
                                                   transcript: "phone charger and the adapter"),
                       "Phone charger\n- Adapter")
        XCTAssertEqual(ValidationGate.droppingEcho("Hi Omar, it looks better.", before: "Hi Omar, ",
                                                   transcript: "it looks better"),
                       "it looks better.")
        XCTAssertEqual(ValidationGate.droppingEcho("[1] Okay, one more thing.", before: "[1] ", transcript: "okay one more thing"),
                       "Okay, one more thing.")
        XCTAssertEqual(ValidationGate.droppingEcho("we should push the launch", before: "Thanks. I think we should ",
                                                   transcript: "push the launch to next week"),
                       "push the launch")
        XCTAssertEqual(ValidationGate.droppingEcho("Notes: Rahul wants to move teams, per my notes.", before: "1:1\nNotes: ",
                                                   transcript: "rahul wants to move teams per my notes"),
                       "Rahul wants to move teams, per my notes.")
    }

    /// The writer wrote the field's text again before the new dictation
    /// (cyron, 2026-12-08; this fixture has the shape of his field, not its
    /// words): a line longer than 80 characters, and the field's last lines
    /// joined onto one. Only what was said goes in.
    func testDropsTheFieldsLongTextWrittenAgain() {
        let field = "Did we confirm the venue can host forty people? And what happened with the catering quote? It is still valid, right?"
        let said = "Parking covers only the first floor, right? Even if it is a weekday, it won't be free, right?"
        XCTAssertEqual(ValidationGate.droppingEcho(field + " " + said, before: field + " ", transcript: said), said)
        XCTAssertEqual(ValidationGate.droppingEcho(field + " " + said, before: field, transcript: said), said)
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor confirmed Friday. Send the invoice today. Ask Priya to approve it.",
                                                   before: "Notes\nThe vendor confirmed Friday.\nSend the invoice today.\n",
                                                   transcript: "ask priya to approve it"),
                       "Ask Priya to approve it.")
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor confirmed Friday. Send the invoice today. Ask Priya to approve it.",
                                                   before: "Notes\nThe vendor confirmed Friday. Send the invoice today.\n- ",
                                                   transcript: "ask priya to approve it"),
                       "Ask Priya to approve it.", "the line's own period goes, the field's bullet stays")
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor confirmed it all. Ask Priya to approve it.",
                                                   before: "The vendor confirmed it all! ", transcript: "ask priya to approve it"),
                       "Ask Priya to approve it.", "the echo's mark goes when the writer changed it")
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor confirmed Friday. Ask Priya to approve it.",
                                                   before: "The vendor confirmed Friday\n", transcript: "ask priya to approve it"),
                       "Ask Priya to approve it.", "after a line break the writer's joining period goes too")
        XCTAssertEqual(ValidationGate.droppingEcho("Are we sure we can open the moved folder, right? Right, the app opens only images.",
                                                   before: "Are we sure we can open the moved folder, right? ",
                                                   transcript: "Right, the app opens only images."),
                       "Right, the app opens only images.", "the spoken opening word is already after the echo")
        XCTAssertEqual(ValidationGate.droppingEcho("Le vendeur confirme pour vendredi ! Demandez une validation.",
                                                   before: "Le vendeur confirme pour vendredi ! ", transcript: "Demandez une validation."),
                       "Demandez une validation.", "a mark set off by a space goes with the echo")
        XCTAssertEqual(ValidationGate.droppingEcho("Le vendeur confirme « pour vendredi ! » Demandez une validation.",
                                                   before: "Le vendeur confirme « pour vendredi ! » ", transcript: "Demandez une validation."),
                       "Demandez une validation.", "every mark set off by a space goes")
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor confirmed Friday. Ask Priya to approve it.",
                                                   before: "The vendor confirmed Friday", transcript: "ask priya to approve it", start: .newLine),
                       "Ask Priya to approve it.", "on a new line the writer's joining period goes too")
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor confirmed Friday (tentatively). Ask Priya to approve it.",
                                                   before: "The vendor confirmed Friday (tentatively)", transcript: "Ask Priya to approve it."),
                       ". Ask Priya to approve it.", "after a closing bracket on a word, the joining period stays")
        XCTAssertEqual(ValidationGate.droppingEcho("The discount remains at 25%. Ask Priya to approve it.",
                                                   before: "The discount remains at 25%", transcript: "Ask Priya to approve it."),
                       ". Ask Priya to approve it.", "after a symbol, the joining period stays")
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor said \"Friday\". Ask Priya to approve it.",
                                                   before: "The vendor said “Friday”", transcript: "Ask Priya to approve it."),
                       ". Ask Priya to approve it.", "the writer's straight quote stands for the field's curly one")
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor confirmed Friday. \"Ask Priya to approve it.\"",
                                                   before: "The vendor confirmed Friday?! ", transcript: "Ask Priya to approve it."),
                       "\"Ask Priya to approve it.\"", "a quote that opens the dictation stays")
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor said Friday. Ask Priya to approve it.",
                                                   before: "The vendor said “Friday”", transcript: "Ask Priya to approve it."),
                       ". Ask Priya to approve it.", "a quote the writer left out doesn't take the joining period")
        XCTAssertEqual(ValidationGate.droppingEcho("Le vendeur confirme pour vendredi ! Demandez une validation.",
                                                   before: "Le vendeur confirme pour vendredi !\n", transcript: "Demandez une validation."),
                       "Demandez une validation.", "a mark set off by a space goes after a line break too")
        let quoted = "Did we confirm the venue can host forty people? And did we check the ‘moved folder’? "
        XCTAssertEqual(ValidationGate.droppingEcho(quoted + "Parking covers only the first floor.", before: quoted,
                                                   transcript: "Parking covers only the first floor."),
                       "Parking covers only the first floor.", "a closing quote after the echo is not inside a word")
        XCTAssertEqual(ValidationGate.droppingEcho("Are we sure we can open the moved folder, right? Okay, right, the app opens only images.",
                                                   before: "Are we sure we can open the moved folder, right? ",
                                                   transcript: "Okay, right, the app opens only images."),
                       "Okay, right, the app opens only images.", "the spoken opening word is already after the echo, after a filler")
    }

    /// Field text the writer put at the start of its answer stays whole when
    /// the speaker said any of it again, so no spoken word is lost and no
    /// quote of a cut sentence is left alone: the whole of it, three words of
    /// it in a row (hesitations aside), or its last words to open the dictation.
    func testKeepsFieldTextTheSpeakerSaidAgain() {
        let echoed = [
            ("The vendor confirmed it on Friday.", "The vendor confirmed it. Ask Priya to review it."),
            ("The invoice is due Friday.", "Invoice due Friday. Ask Priya to review it."),
            ("The vendor confirmed during our planning meeting on Friday that the invoice is due tomorrow.",
             "The invoice is due tomorrow. Ask Priya to review it."),
            ("The vendor confirmed during our planning meeting on Friday that we need approval.",
             "We need approval. Ask Priya to review it."),
            ("The vendor confirmed during our planning meeting on Friday that we need approval.",
             "We, um, need approval. Ask Priya to review it."),
            ("The vendor confirmed during our planning meeting on Friday that there is no approval.", "No approval. Ask Priya to review it."),
            ("The plan requires approval.", "Requires approval. Ask Priya to review it."),
            ("The plan requires approval.", "Requires, um, approval. Ask Priya to review it."),
            ("\"The vendor confirmed Friday.\"\nSend the invoice today.", "Send the invoice today. Ask Priya to review it."),
            ("The vendor confirmed during our planning meeting on Friday that the invoice is due tomorrow.",
             "Invoice due tomorrow. Ask Priya to review it."),
            ("The vendor confirmed during our planning meeting on Friday that the invoice is due tomorrow and the shipment will arrive Monday.",
             "Invoice due tomorrow. Ask Priya to review it."),
        ]
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor confirmed during our planning meeting on Friday. The invoice is due tomorrow. Ask Priya to approve it.",
                                                   before: "The vendor confirmed during our planning meeting on Friday.\nThe invoice is due tomorrow.\n",
                                                   transcript: "Invoice due tomorrow. Ask Priya to approve it."),
                       "The invoice is due tomorrow. Ask Priya to approve it.", "a field sentence said with words left out")
        for (field, transcript) in echoed {
            let text = field.replacingOccurrences(of: "\n", with: " ") + " Ask Priya to review it."
            XCTAssertEqual(ValidationGate.droppingEcho(text, before: field + "\n", transcript: transcript), text, transcript)
            XCTAssertEqual(ValidationGate.droppingEcho(text, before: field + " ", transcript: transcript), text, transcript)
        }
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor confirmed Friday. \"Send the invoice today.\" Ask Priya to approve it.",
                                                   before: "The vendor confirmed Friday.\n\"Send the invoice today.\"\n",
                                                   transcript: "Send the invoice today. Ask Priya to approve it."),
                       "\"Send the invoice today.\" Ask Priya to approve it.", "the said line keeps both its quotes")
        XCTAssertEqual(ValidationGate.droppingEcho("Rename the column user_id to account_id.", before: "Rename the column user ",
                                                   transcript: "underscore id to account id"),
                       "Rename the column user_id to account_id.", "never inside a word")
        XCTAssertEqual(ValidationGate.droppingEcho("We deployed it on Fly.io yesterday.", before: "We deployed it on Fly.",
                                                   transcript: "dot io yesterday"),
                       "We deployed it on Fly.io yesterday.", "never inside a word")
    }

    /// Release review of 0.13.0 (Neon): field text written again must go
    /// when the speaker didn't say it, and stay when they did, however short.
    func testEchoGuardHoldsOnReleaseReviewCases() {
        // Two longer words heard in another order are not the field's phrase said again.
        let plan = "I think we should ask if they have a plan for this. "
        XCTAssertEqual(ValidationGate.droppingEcho(plan + "They said we should also book the hotel.", before: plan,
                                                   transcript: "They said we should also book the hotel."),
                       "They said we should also book the hotel.")
        // A short field sentence said again, with a word left out or a number spoken, stays.
        XCTAssertEqual(ValidationGate.droppingEcho("Send the invoice. Then call me.", before: "Send the invoice. ",
                                                   transcript: "Send invoice. Then call me."),
                       "Send the invoice. Then call me.")
        XCTAssertEqual(ValidationGate.droppingEcho("It costs $50. Pay it today.", before: "It costs $50. ",
                                                   transcript: "It costs fifty dollars. Pay it today."),
                       "It costs $50. Pay it today.")
        // Neon on #335: two longer words of a short field sentence heard in another order.
        let ask = "We should ask if they can. "
        XCTAssertEqual(ValidationGate.droppingEcho(ask + "They said we should also book the hotel.", before: ask,
                                                   transcript: "They said we should also book the hotel."),
                       "They said we should also book the hotel.")
        // A list number the speaker didn't say, after a hesitation; a label's number nobody said.
        XCTAssertEqual(ValidationGate.droppingEcho("[1] One more thing.", before: "[1] ", transcript: "Um, one more thing."),
                       "One more thing.")
        XCTAssertEqual(ValidationGate.droppingEcho("Option 1: That option works best for us.", before: "Option 1: ",
                                                   transcript: "That option works best for us."),
                       "That option works best for us.")
        // A short sentence said again after hesitations, and a sentence's end said again with its number in words.
        XCTAssertEqual(ValidationGate.droppingEcho("Ask him. Then call me.", before: "Ask him. ",
                                                   transcript: "Then call me. Um, uh, er, ask him."),
                       "Ask him. Then call me.")
        let quote = "We checked the quote and it costs $50. "
        XCTAssertEqual(ValidationGate.droppingEcho(quote + "Pay it today.", before: quote,
                                                   transcript: "It costs fifty dollars. Pay it today."),
                       quote + "Pay it today.")
        // After a line break, a bullet that opens the dictation stays.
        XCTAssertEqual(ValidationGate.droppingEcho("Things to pack for the trip. - Passport", before: "Things to pack for the trip.\n",
                                                   transcript: "passport"),
                       "- Passport")
        // A phone number read out digit by digit; a spaced symbol the field ends with.
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call 555-123-4567. Then email me.", before: "1. Call 555-123-4567.\n2. ",
                                                   transcript: "Call five five five one two three four five six seven. Then email me."),
                       "Call 555-123-4567. Then email me.")
        XCTAssertEqual(ValidationGate.droppingEcho("The discount remains at 25 %. Ask Priya to approve it.",
                                                   before: "The discount remains at 25 %\n", transcript: "Ask Priya to approve it."),
                       "Ask Priya to approve it.")
        // A label's number with another number said; a short instruction said in another order.
        XCTAssertEqual(ValidationGate.droppingEcho("Option 1: That option saves fifty dollars.", before: "Option 1: ",
                                                   transcript: "That option saves fifty dollars."),
                       "That option saves fifty dollars.")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Send invoice tomorrow. Then call me.", before: "1. Send invoice tomorrow.\n2. ",
                                                   transcript: "Tomorrow, send invoice. Then call me."),
                       "Send invoice tomorrow. Then call me.")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Send the invoice tomorrow. Then call me.", before: "1. Send the invoice tomorrow.\n2. ",
                                                   transcript: "Tomorrow, send invoice. Then call me."),
                       "Send the invoice tomorrow. Then call me.")
        let finance = "The finance team confirmed the invoice is due tomorrow. "
        XCTAssertEqual(ValidationGate.droppingEcho(finance + "Then call me.", before: finance,
                                                   transcript: "Remember, tomorrow, invoice due. Then call me."),
                       finance + "Then call me.")
        // Neon's re-review of #335: chance pairs in any order, a spoken number
        // that isn't the field's, "point" as a number, and a numbered line's reach.
        let think = "I think we should ask if they have a plan for this. "
        XCTAssertEqual(ValidationGate.droppingEcho(think + "We should also book the hotel, I think.", before: think,
                                                   transcript: "We should also book the hotel, I think."),
                       "We should also book the hotel, I think.")
        let go = "We should go if they do. "
        XCTAssertEqual(ValidationGate.droppingEcho(go + "They said we should also book the hotel.", before: go,
                                                   transcript: "They said we should also book the hotel."),
                       "They said we should also book the hotel.")
        XCTAssertEqual(ValidationGate.droppingEcho("Option 1: One more thing to check.", before: "Option 1: ",
                                                   transcript: "One more thing to check."),
                       "One more thing to check.")
        let room = "The team booked room 10 today. "
        XCTAssertEqual(ValidationGate.droppingEcho(room + "Ten people confirmed.", before: room, transcript: "Ten people confirmed."),
                       "Ten people confirmed.")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call 555-123-4567. Good point, call Priya later.", before: "1. Call 555-123-4567.\n2. ",
                                                   transcript: "Good point, call Priya later."),
                       "Good point, call Priya later.")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call 555-123-4567. Please tell Priya to call Arun at five.",
                                                   before: "1. Call 555-123-4567.\n2. ",
                                                   transcript: "Please tell Priya to call Arun at five."),
                       "Please tell Priya to call Arun at five.")
        XCTAssertEqual(ValidationGate.droppingEcho("$125.50. Pay it today.", before: "$125.50. ",
                                                   transcript: "One hundred twenty five dollars and fifty cents. Pay it today."),
                       "$125.50. Pay it today.")
        let reserved = "We reserved meeting room 5. "
        XCTAssertEqual(ValidationGate.droppingEcho(reserved + "Needs a projector.", before: reserved,
                                                   transcript: "Five needs a projector."),
                       reserved + "Needs a projector.", "the field's last number opens the dictation")
        for (number, spoken) in [("30", "Thirty"), ("25", "Twenty five")] {
            let room = "We reserved meeting room \(number). "
            XCTAssertEqual(ValidationGate.droppingEcho(room + "Needs a projector.", before: room,
                                                       transcript: "\(spoken) needs a projector."),
                           room + "Needs a projector.", spoken)
        }
        for (number, spoken, digits) in [("20", "Twenty five", "25"), ("1", "One hundred", "100"), ("15", "Fifteen thousand", "15000"), ("9", "Nine one one", "911"),
                                        ("15", "Fifteen hundred thousand", "1500000"), ("1", "One thousand million", "1000000000")] {
            let room = "We reserved meeting room \(number). "
            XCTAssertEqual(ValidationGate.droppingEcho(room + "\(digits) needs a projector.", before: room,
                                                       transcript: "\(spoken) needs a projector."),
                           "\(digits) needs a projector.", "only the whole spoken number counts")
        }
        for spoken in ["Five", "Twenty five"] {
            let room = "We reserved meeting room \(spoken == "Five" ? "5" : "25"). "
            XCTAssertEqual(ValidationGate.droppingEcho(room + "\(spoken) needs a projector.", before: room,
                                                       transcript: "\(spoken) needs a projector."),
                           "\(spoken) needs a projector.", "the spoken number already follows the copy")
        }
        XCTAssertEqual(ValidationGate.droppingEcho("Things to pack for trip(Passport)", before: "Things to pack for trip\n- ",
                                                   transcript: "Passport"),
                       "(Passport)", "an opening bracket is the dictation's")
        let approved = "The quote has been approved. Pay $50. "
        XCTAssertEqual(ValidationGate.droppingEcho(approved + "Then call me.", before: approved,
                                                   transcript: "Pay fifty dollars. Then call me."),
                       approved + "Then call me.", "a short line said with its number in words keeps the copy")
        let thousand = "The quote has been approved. Pay $1000. "
        XCTAssertEqual(ValidationGate.droppingEcho(thousand + "Then call me.", before: thousand,
                                                   transcript: "Pay one thousand dollars. Then call me."),
                       thousand + "Then call me.", "an amount over 999 said in words")
        let confirmed = "The meeting has been confirmed. 5 minutes. "
        XCTAssertEqual(ValidationGate.droppingEcho(confirmed + "Then call me.", before: confirmed,
                                                   transcript: "Five minutes. Then call me."),
                       confirmed + "Then call me.", "a line that leads with its number, said in words")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call me tomorrow. Then email me.", before: "1. Call me tomorrow.\n2. ",
                                                   transcript: "Tomorrow, call me. Then email me."),
                       "Call me tomorrow. Then email me.", "a whole short line said in another order")
        // Neon's third review of #335.
        XCTAssertEqual(ValidationGate.droppingEcho("We did. Did we get the invoice yet?", before: "We did. ",
                                                   transcript: "Did we get the invoice yet?"),
                       "Did we get the invoice yet?", "two words in any order are chance")
        let minutes = "The meeting has been confirmed. 5 minutes. "
        XCTAssertEqual(ValidationGate.droppingEcho(minutes + "Then call me.", before: minutes,
                                                   transcript: "Okay, five minutes. Then call me."),
                       minutes + "Then call me.", "a number said after a filler")
        XCTAssertEqual(ValidationGate.droppingEcho(minutes + "Five people joined the call and talked for twenty minutes.", before: minutes,
                                                   transcript: "Five people joined the call and talked for twenty minutes."),
                       "Five people joined the call and talked for twenty minutes.", "the line's words must follow the number")
        XCTAssertEqual(ValidationGate.droppingEcho("[1] First, let's check the budget.", before: "[1] ",
                                                   transcript: "First, let's check the budget."),
                       "First, let's check the budget.", "an ordinal is not the list number")
        let fifth = "We reserved meeting room 5. "
        XCTAssertEqual(ValidationGate.droppingEcho(fifth + "Fifth Avenue is closed today.", before: fifth,
                                                   transcript: "Fifth Avenue is closed today."),
                       "Fifth Avenue is closed today.", "an ordinal is not the field's last number")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call 555-123-4567. First, call Priya later.", before: "1. Call 555-123-4567.\n2. ",
                                                   transcript: "First, call Priya later."),
                       "First, call Priya later.", "an ordinal is not a spoken number")
        let hundred = "The quote has been approved. Pay $100. "
        XCTAssertEqual(ValidationGate.droppingEcho(hundred + "Then call me.", before: hundred,
                                                   transcript: "Pay a hundred dollars. Then call me."),
                       hundred + "Then call me.", "an amount said with \"a\"")
        XCTAssertEqual(ValidationGate.droppingEcho("1. The invoice is due tomorrow. Then call me.",
                                                   before: "1. The invoice is due tomorrow.\n2. ",
                                                   transcript: "Tomorrow, invoice due. Then call me."),
                       "The invoice is due tomorrow. Then call me.", "a line said in another order without its linking verb")
        let callMe = "Call me if you can. "
        XCTAssertEqual(ValidationGate.droppingEcho(callMe + "Please respond soon.", before: callMe,
                                                   transcript: "Call you if I can. Please respond soon."),
                       "Please respond soon.", "a short word that changes the line counts")
        let trip = "The trip is confirmed. On May 5. "
        XCTAssertEqual(ValidationGate.droppingEcho(trip + "Then call me.", before: trip, transcript: "On May fifth. Then call me."),
                       trip + "Then call me.", "a date's day said as an ordinal")
        let late = "The trip is confirmed. May 21. "
        XCTAssertEqual(ValidationGate.droppingEcho(late + "Then call me.", before: late, transcript: "May twenty first. Then call me."),
                       late + "Then call me.", "a compound ordinal day")
        let hundreds = "The quote has been approved. Pay $1500. "
        XCTAssertEqual(ValidationGate.droppingEcho(hundreds + "Then call me.", before: hundreds,
                                                   transcript: "Pay fifteen hundred dollars. Then call me."),
                       hundreds + "Then call me.", "an amount said in hundreds")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call Dr. Patel tomorrow. Then email me.", before: "1. Call Dr. Patel tomorrow.\n2. ",
                                                   transcript: "I agree with that plan. Call Dr. Patel tomorrow. Then email me."),
                       "Call Dr. Patel tomorrow. Then email me.", "a title's period ends no sentence")
        let avenue = "The destination is confirmed. 5th Avenue. "
        XCTAssertEqual(ValidationGate.droppingEcho(avenue + "Then call me.", before: avenue, transcript: "Fifth Avenue. Then call me."),
                       avenue + "Then call me.", "an ordinal written with its suffix")
        // Neon's fourth review of #335.
        for (said, line) in [("Pay one thousand and fifty dollars.", "Pay $1050. "), ("Pay one million two hundred thousand dollars.", "Pay $1200000. "),
                             ("On May fifth.", "On May 5th. "), ("May twenty first.", "May 21st. "),
                             ("Pay fifty dollars and leave.", "Pay $50 and leave. "),
                             ("Pay the fifty dollars.", "Pay $50. "), ("Pay 1 million dollars.", "Pay $1000000. "),
                             ("Take B twelve.", "Take B12. "),
                             // Neon's fifth review of #335.
                             ("One second.", "1 second. "), ("Forty second Street.", "42nd Street. "),
                             ("Take five milligrams.", "Take 5mg. "), ("Pay one point five million dollars.", "Pay $1500000. "),
                             ("Pay 1.5 million dollars.", "Pay $1500000. "), ("Call nine eleven.", "Call 911. "),
                             ("Take five millilitres.", "Take 5ml. "), ("Pay one and a half million dollars.", "Pay $1500000. "),
                             ("Pay half a million dollars.", "Pay $500000. "), ("Set minus five.", "Set -5. "),
                             // Neon's sixth review of #335.
                             ("In twenty twenty four.", "In 2024. "), ("Room two twenty five.", "Room 225. "),
                             ("Five milligrams.", "5mg. "), ("Fiftieth Street.", "50th Street. "),
                             ("Take five micrograms.", "Take 5µg. "), ("Pay a quarter million dollars.", "Pay $250000. ")] {
            let field = "The plan has been approved. " + line
            XCTAssertEqual(ValidationGate.droppingEcho(field + "Then call me.", before: field, transcript: said + " Then call me."),
                           field + "Then call me.", said)
        }
        // Accepted limit: another number said in the number's place keeps the line,
        // since its value isn't compared ("two thousand" for "$1000"), and an
        // oversized one doesn't trap.
        for said in ["Pay two thousand dollars.", "Pay 10000000000 billion dollars.", "Take five micrograms."] {
            let field = "The plan has been approved. " + (said.hasPrefix("Take") ? "Take 5mg. " : "Pay $1000. ")
            XCTAssertEqual(ValidationGate.droppingEcho(field + "Then call me.", before: field, transcript: said + " Then call me."),
                           field + "Then call me.", said)
        }
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call Dr. Patel tomorrow. Then email me.", before: "1. Call Dr. Patel tomorrow.\n2. ",
                                                   transcript: "I agree with that plan. \"Call Dr. Patel tomorrow.\" Then email me."),
                       "Call Dr. Patel tomorrow. Then email me.", "a title after a quote mark")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call Acme Inc. at noon. Then email me.", before: "1. Call Acme Inc. at noon.\n2. ",
                                                   transcript: "I agree with that plan. Call Acme Inc. at noon. Then email me."),
                       "Call Acme Inc. at noon. Then email me.", "an abbreviation's period ends no sentence")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call the U.S. embassy tomorrow. Then email me.", before: "1. Call the U.S. embassy tomorrow.\n2. ",
                                                   transcript: "I agree with that plan. Call the U.S. embassy tomorrow. Then email me."),
                       "Call the U.S. embassy tomorrow. Then email me.", "a dotted acronym before a lower-case word ends no sentence")
        // Neon's seventh review of #335: before a capital, "a.m." ends its sentence.
        let met = "The meeting has been confirmed. 5 minutes. "
        XCTAssertEqual(ValidationGate.droppingEcho(met + "Then call me.", before: met, transcript: "We met at 10:30 a.m. Five minutes. Then call me."),
                       met + "Then call me.", "a.m. before a capital ends its sentence")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call at 9 a.m. tomorrow morning. Then email me.", before: "1. Call at 9 a.m. tomorrow morning.\n2. ",
                                                   transcript: "I agree with that plan. Call at 9 a.m. tomorrow morning. Then email me."),
                       "Call at 9 a.m. tomorrow morning. Then email me.", "a.m. before a lower-case word ends no sentence")
        XCTAssertEqual(ValidationGate.droppingEcho("[1] One and a quarter cups.", before: "[1] ", transcript: "One and a quarter cups."),
                       "One and a quarter cups.", "one and a quarter is not the list number")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Call Priya.\n2. Email Sam.\nFirst, call Arun.", before: "1. Call Priya.\n2. Email Sam.\n",
                                                   transcript: "First, call Arun."),
                       "First, call Arun.", "a lone list number is not said by a spoken number")
        let fiveRoom = "We reserved meeting room 5. "
        XCTAssertEqual(ValidationGate.droppingEcho(fiveRoom + "Twenty people signed up.", before: fiveRoom, transcript: "Five. twenty people signed up."),
                       fiveRoom + "Twenty people signed up.", "a number's period ends its sentence before a lower-case word")
        XCTAssertEqual(ValidationGate.droppingEcho(fiveRoom + "Five needs a projector.", before: fiveRoom, transcript: "Five. Five needs a projector."),
                       fiveRoom + "Five needs a projector.", "the field's number said twice")
        let total = "The total was approved. 1234000 dollars. "
        XCTAssertEqual(ValidationGate.droppingEcho(total + "Then call me.", before: total,
                                                   transcript: "One million two hundred thirty four thousand dollars. Then call me."),
                       total + "Then call me.", "the line's words after a long spoken number")
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor said “all done”.\"Passport\"", before: "The vendor said “all done”.\n",
                                                   transcript: "Passport"),
                       "\"Passport\"", "an opening quote after the copied closer")
        XCTAssertEqual(ValidationGate.droppingEcho("The trip is confirmed. May 21st. Ask him.", before: "The trip is confirmed. May 21st. ",
                                                   transcript: "Ask him."),
                       "Ask him.", "an ordinal day is not a title")
        XCTAssertEqual(ValidationGate.droppingEcho("Things to pack for trip\"Passport\"", before: "Things to pack for trip\n- ",
                                                   transcript: "Passport"),
                       "\"Passport\"", "a straight opening quote is the dictation's")
        let solicitud = "La solicitud está aprobada. Llama al 911. "
        XCTAssertEqual(ValidationGate.droppingEcho(solicitud + "Luego sal del edificio.", before: solicitud,
                                                   transcript: "Llama al nueve uno uno. Luego sal del edificio."),
                       solicitud + "Luego sal del edificio.", "a number read in another language")
        XCTAssertEqual(ValidationGate.droppingEcho("10:30. Meet by the entrance.", before: "10:30. ", transcript: "Ten thirty. Meet by the entrance."),
                       "10:30. Meet by the entrance.", "a time said part by part")
        XCTAssertEqual(ValidationGate.droppingEcho("10:30 a.m. Meet by the entrance.", before: "10:30 a.m. ",
                                                   transcript: "Ten thirty in the morning. Meet by the entrance."),
                       "10:30 a.m. Meet by the entrance.", "a time with a.m. said part by part")
        XCTAssertEqual(ValidationGate.droppingEcho("10:30. Meet by the entrance.", before: "10:30. ", transcript: "Um, ten thirty. Meet by the entrance."),
                       "10:30. Meet by the entrance.", "a time said part by part after a filler")
        XCTAssertEqual(ValidationGate.droppingEcho("10:05. Meet by the entrance.", before: "10:05. ", transcript: "Ten zero five. Meet by the entrance."),
                       "10:05. Meet by the entrance.", "a time's zero said as zero")
        let message = "The message said \"all done\""
        XCTAssertEqual(ValidationGate.droppingEcho(message + "然后通知大家。", before: message, transcript: "然后通知大家。"),
                       "然后通知大家。", "the field's closing quote goes")
        let single = "The message said 'all done'"
        XCTAssertEqual(ValidationGate.droppingEcho(single + "然后通知大家。", before: single, transcript: "然后通知大家。"),
                       "然后通知大家。", "the field's closing apostrophe goes")
        let curly = "The message said “all done”"
        XCTAssertEqual(ValidationGate.droppingEcho("The message said \"all done\"然后通知大家。", before: curly, transcript: "然后通知大家。"),
                       "然后通知大家。", "a straight quote stands for the field's curly one")
        XCTAssertEqual(ValidationGate.droppingEcho("1. The delivery is tomorrow. Then email me.", before: "1. The delivery is tomorrow.\n2. ",
                                                   transcript: "Tomorrow is the delivery. Then email me."),
                       "The delivery is tomorrow. Then email me.", "a whole short line reordered")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Delivery is tomorrow. Then call me.", before: "1. Delivery is tomorrow.\n2. ",
                                                   transcript: "Tomorrow is delivery. Then call me."),
                       "Delivery is tomorrow. Then call me.", "a whole three-word line reordered")
        XCTAssertEqual(ValidationGate.droppingEcho("1. Send the invoice. Then call me.", before: "1. Send the invoice.\n2. ",
                                                   transcript: "Invoice, send. Then call me."),
                       "Send the invoice. Then call me.", "a whole line reordered without the writer's article")
        let llama = "La solicitud está aprobada. Llama 911. "
        XCTAssertEqual(ValidationGate.droppingEcho(llama + "Luego sal del edificio.", before: llama,
                                                   transcript: "Llama nueve uno uno. Luego sal del edificio."),
                       llama + "Luego sal del edificio.", "a one-word line with its number in another language")
        let format = "The format is set. A4. "
        XCTAssertEqual(ValidationGate.droppingEcho(format + "Then call me.", before: format,
                                                   transcript: "We need a four page handout. Then call me."),
                       "Then call me.", "a lone token must open the sentence")
        let five = "We reserved meeting room 5. "
        XCTAssertEqual(ValidationGate.droppingEcho(five + "Twenty people signed up.", before: five,
                                                   transcript: "Five. Twenty people signed up."),
                       five + "Twenty people signed up.", "the number is read in the first sentence only")
        XCTAssertEqual(ValidationGate.droppingEcho(five + "Point taken.", before: five, transcript: "Five, point taken."),
                       five + "Point taken.", "a number before an unrelated point")
        let long = "The whole team meets on Friday afternoon because the other rooms are full, so we reserved meeting room 5. "
        XCTAssertEqual(ValidationGate.droppingEcho(long + "Five. Twenty people signed up.", before: long,
                                                   transcript: "Five. Twenty people signed up."),
                       "Five. Twenty people signed up.", "the copy's own period doesn't hide the written number")
        XCTAssertEqual(ValidationGate.droppingEcho(five + "Five. Twenty people signed up.", before: five,
                                                   transcript: "Five. Twenty people signed up."),
                       "Five. Twenty people signed up.", "the written number is read in its first sentence too")
        let request = "The request has been approved. Call 911. "
        XCTAssertEqual(ValidationGate.droppingEcho(request + "Then leave the building.", before: request,
                                                   transcript: "Call nine one one. Then leave the building."),
                       request + "Then leave the building.", "a number read digit by digit")
        let process = "The new process is for this project. "
        XCTAssertEqual(ValidationGate.droppingEcho(process + "Thanks for this. I will send feedback later.", before: process,
                                                   transcript: "Thanks for this. I will send feedback later."),
                       "Thanks for this. I will send feedback later.")
        // After a line break, the writer's marks attached to the echo all go.
        XCTAssertEqual(ValidationGate.droppingEcho("The discount remains at 25%. Ask Priya to approve it.",
                                                   before: "The discount remains at 25%\n", transcript: "Ask Priya to approve it."),
                       "Ask Priya to approve it.")
        // After a line break and a bullet, the writer's joining period goes.
        XCTAssertEqual(ValidationGate.droppingEcho("The vendor confirmed Friday. Ask Priya to approve it.",
                                                   before: "The vendor confirmed Friday\n- ", transcript: "ask priya to approve it"),
                       "Ask Priya to approve it.")
    }

    /// After a line that holds only its number, another line's number is
    /// the field's too, and so is a whole earlier line written again.
    func testDropsAnotherLinesMarkerAndAnEarlierLine() {
        XCTAssertEqual(ValidationGate.droppingEcho("[5] Quick update on the invoice.", before: "[3] Renew the domain.\n[4] ",
                                                   transcript: "quick update on the invoice"),
                       "Quick update on the invoice.")
        XCTAssertEqual(ValidationGate.droppingEcho("4. Quick update.", before: "2. Eggs\n[90] ", transcript: "quick update"), "Quick update.")
        XCTAssertEqual(ValidationGate.droppingEcho("100. That is how many signed up.", before: "[3] Renew the domain.\n[4] ",
                                                   transcript: "Hmm, one hundred. That is how many signed up."),
                       "100. That is how many signed up.")
        XCTAssertEqual(ValidationGate.droppingEcho("100. That is how many signed up.", before: "[3] Renew the domain.\n[4] ",
                                                   transcript: "A hundred. That is how many signed up."),
                       "100. That is how many signed up.", "a hundred")
        XCTAssertEqual(ValidationGate.droppingEcho("I'll sign in to the dashboard with my work email. Please call me.",
                                                   before: "I'll sign in to the dashboard with my work email.\nNext: ", transcript: "Please call me."),
                       "Please call me.")
        XCTAssertEqual(ValidationGate.droppingEcho("The invoice is due Friday. Please call me. Then send it to me.",
                                                   before: "The invoice is due Friday. Please call me.\nNext: ", transcript: "Then send it to me."),
                       "Then send it to me.")
        XCTAssertEqual(ValidationGate.droppingEcho("3.5 million signed up.", before: "Totals\n[4] ", transcript: "about three point five million signed up"),
                       "3.5 million signed up.")
        XCTAssertEqual(ValidationGate.droppingEcho("[14] Note to self, renew the domain. Okay, so I checked the invoice.",
                                                   before: "[14] Note to self, renew the domain.\n[101] ",
                                                   transcript: "okay so I checked the invoice"),
                       "Okay, so I checked the invoice.")
        // A line the speaker said again stays, without the number the writer copied with it.
        XCTAssertEqual(ValidationGate.droppingEcho("[1] Ask Kalaivani for the invoice. Then send it to me.",
                                                   before: "[1] Ask Kalaivani for the invoice.\n[2] ",
                                                   transcript: "Ask Kalaivani for the invoice. Then send it to me."),
                       "Ask Kalaivani for the invoice. Then send it to me.")
        // The next item of a list on a new line keeps the number the writer gave it.
        XCTAssertEqual(ValidationGate.droppingEcho("[4] Quick update.", before: "[3] Renew the domain.\n", transcript: "quick update"),
                       "[4] Quick update.")
        XCTAssertEqual(ValidationGate.droppingEcho("5. Rent a car.", before: "3. Eggs\n4. ", transcript: "five, rent a car"), "5. Rent a car.")
        XCTAssertEqual(ValidationGate.droppingEcho("3) of the options is cheapest.", before: "Options\n[4] ", transcript: "three of the options is cheapest"),
                       "3) of the options is cheapest.")
        XCTAssertEqual(ValidationGate.droppingEcho("Note to self, renew the domain. It expires on Friday.",
                                                   before: "Note to self, renew the domain.\nCall the bank.\n",
                                                   transcript: "note to self renew the domain it expires on Friday"),
                       "Note to self, renew the domain. It expires on Friday.")
    }

    /// An earlier line or a number that can be the speaker's stays.
    func testKeepsALineSaidAgainAndANumberThatWasSaid() {
        let notes = "Ask Kalaivani for the invoice.\nSend invoice to Kalaivani\nThe invoice is due Friday.\nVersion 2.31.0 is ready.\nCall the bank.\n"
        for (text, transcript) in [
            ("Ask Kalaivani for the invoice. Then send it to me.", "Ask Kalivani for the invoice. Then send it to me."),
            ("Ask Kalaivani for the invoice. Then send it to me.", "Okay so here is the thing for today. Ask Kalaivani for the invoice. Then send it to me."),
            ("Send invoice to Kalaivani before Friday, and copy the bank.", "send invoice to Kalivani before Friday and copy the bank"),
            ("The invoice is due Friday. Please call me.", "Invoice due Friday. Please call me."),
            ("Version 2.31.0 is ready. Ship it.", "Okay so here is the thing for today. Version 2.31.0 is ready. Ship it."),
        ] {
            XCTAssertEqual(ValidationGate.droppingEcho(text, before: notes, transcript: transcript), text)
        }
        XCTAssertEqual(ValidationGate.droppingEcho("The total is $125.50 today. Please call me.", before: "The total is $125.50 today.\nNext: ",
                                                   transcript: "The total is one hundred twenty five dollars and fifty cents today. Please call me."),
                       "The total is $125.50 today. Please call me.", "an amount the writer put in digits was said")
        XCTAssertEqual(ValidationGate.droppingEcho("The total is $125.50 today. Please call me.", before: "The total is $125.50 today.\nNext: ",
                                                   transcript: "Please call me."),
                       "Please call me.", "a line with an amount that nobody said is still the field's")
        XCTAssertEqual(ValidationGate.droppingEcho("Ask Kalaivani for the invoice. Quick update.", before: notes, transcript: "quick update"),
                       "Quick update.", "a line nobody said is still the field's")
        XCTAssertEqual(ValidationGate.droppingEcho("I'll sign in to the dashboard with my work email. Please call me.",
                                                   before: "I'll sign in to the dashboard with my work email.\nNext: ",
                                                   transcript: "I'll sign in with my work email to the dashboard. Please call me."),
                       "I'll sign in to the dashboard with my work email. Please call me.", "a line said in another order was said")
        XCTAssertEqual(ValidationGate.droppingEcho("The invoice is due Friday. Please call me. Then send it to me.",
                                                   before: "The invoice is due Friday. Please call me.\nNext: ",
                                                   transcript: "Invoice due Friday. Please call me. Then send it to me."),
                       "The invoice is due Friday. Please call me. Then send it to me.", "a line of two sentences was said")
        XCTAssertEqual(ValidationGate.droppingEcho("Open the dashboard and sign in with your work email. Then call me.",
                                                   before: "Open the dashboard and sign in with your work email.\nNext: ",
                                                   transcript: "Open the dashboard. Sign in with your work email. Then call me."),
                       "Open the dashboard and sign in with your work email. Then call me.", "two sentences said as one line")

        for (text, transcript) in [
            ("1. Call the bank.\n2. Renew the domain.\n3. Email Priya.", "call the bank renew the domain and email Priya"),
            ("100. That is how many signed up.", "One hundred. That is how many signed up."),
            ("25. That is how many signed up.", "Twenty five. That is how many signed up."),
            ("100. That is how many signed up.", "Okay, one hundred. That is how many signed up."),
        ] {
            XCTAssertEqual(ValidationGate.droppingEcho(text, before: "[3] Renew the domain.\n[4] ", transcript: transcript), text)
        }
    }

    /// Words the speaker said, or that only look like the field's end, stay.
    func testKeepsASpokenRepeatAndLookalikes() {
        XCTAssertEqual(ValidationGate.droppingEcho("Hi Omar, it looks better.", before: "Hi Omar, ",
                                                   transcript: "hi omar it looks better"),
                       "It looks better.")
        XCTAssertEqual(ValidationGate.droppingEcho("The report is ready.", before: "I sent the", transcript: "report is ready"),
                       "The report is ready.")
        XCTAssertEqual(ValidationGate.droppingEcho("3.5 million signed up.", before: "Totals 3.", transcript: "three point five million"),
                       "3.5 million signed up.")
        XCTAssertEqual(ValidationGate.droppingEcho("[1]", before: "[1] ", transcript: "one"), "[1]")
        XCTAssertEqual(ValidationGate.droppingEcho("Hi Priya, the deck looks good.", before: "Hi Priya,",
                                                   transcript: "so um hi priya the deck looks good"),
                       "The deck looks good.")
        XCTAssertEqual(ValidationGate.droppingEcho("2024 was our best year.", before: "Revenue grew every year since 2024",
                                                   transcript: "twenty twenty four was our best year"),
                       "2024 was our best year.")
        XCTAssertEqual(ValidationGate.droppingEcho("Okay, let's go.", before: "Notes\nOkay", transcript: "um okay let's go"),
                       "Okay, let's go.")
        XCTAssertEqual(ValidationGate.droppingEcho("3. Buy milk.", before: "1. Eggs\n2. Bread\n3. ", transcript: "three buy milk"),
                       "3. Buy milk.")
        XCTAssertEqual(ValidationGate.droppingEcho("-5 degrees this morning.", before: "Temps\n- ",
                                                   transcript: "minus five degrees this morning"),
                       "-5 degrees this morning.")
        XCTAssertEqual(ValidationGate.droppingEcho("3.5 million signed up.", before: "Totals 3.",
                                                   transcript: "about three point five million signed up"),
                       "3.5 million signed up.")
        XCTAssertEqual(ValidationGate.droppingEcho("2. Call the venue.", before: "That makes 12.", transcript: "call the venue"),
                       "2. Call the venue.")
        XCTAssertEqual(ValidationGate.droppingEcho("[1]", before: "[1] ", transcript: "okay"), "[1]")
    }

    /// The writer asks for a new line or paragraph with the line breaks
    /// its text opens with; the text comes back without them.
    func testReadsWhereTheAnswerStarts() {
        XCTAssertTrue(PromptV1.dictationAnswer(fromJSON: #"{"text":"\n\nThanks."}"#)! == ("Thanks.", .newParagraph))
        XCTAssertTrue(PromptV1.dictationAnswer(fromJSON: #"{"text":"\nArun"}"#)! == ("Arun", .newLine))
        XCTAssertTrue(PromptV1.dictationAnswer(fromJSON: #"{"text":"Hi.\n\nMore."}"#)! == ("Hi.\n\nMore.", .sameLine))
        XCTAssertNil(PromptV1.dictationAnswer(fromJSON: "not an answer"))
    }

    /// A break the writer asks for after a finished sentence stays only for
    /// a sign-off, the next labelled line, or a spoken "new paragraph",
    /// which also decides it when the writer missed it.
    /// A spoken "new line" is one line break, also where the writer left a blank line.
    func testASpokenNewLineIsOneLineBreak() {
        XCTAssertEqual(ValidationGate.keepingSpokenLineBreaks("Thanks for the update.\n\nI will review the draft tonight.",
                                                              transcript: "Thanks for the update. New line. I will review the draft tonight."),
                       "Thanks for the update.\nI will review the draft tonight.")
        let kept = "Hi team.\nThe build is green.\n\nNext, the offsite is booked."
        XCTAssertEqual(ValidationGate.keepingSpokenLineBreaks(kept, transcript: "Hi team. New line. The build is green. Next, the offsite is booked."), kept)
        let paragraph = "Thanks for the update.\n\nI will review the draft tonight."
        XCTAssertEqual(ValidationGate.keepingSpokenLineBreaks(paragraph, transcript: "Thanks for the update. New paragraph. I will review the draft tonight."), paragraph)
        XCTAssertEqual(ValidationGate.keepingSpokenLineBreaks("Thanks for the update.\n\nI will review the draft tonight.",
                                                              transcript: "Thanks for the update. New line. Um, I will review the draft tonight."),
                       "Thanks for the update.\nI will review the draft tonight.")
        XCTAssertEqual(ValidationGate.keepingSpokenLineBreaks("Steps:\n\n  First item.", transcript: "Steps: new line. First item."),
                       "Steps:\n  First item.")
        let both = "We can ship it today.\nI will notify support. The docs are also ready today.\n\nI will update the website."
        XCTAssertEqual(ValidationGate.keepingSpokenLineBreaks(both, transcript: "We can ship it today. New line. I will notify support. The docs are also ready today. New paragraph. I will update the website."), both)
        let shoes = "We launched a new line of shoes.\n\nSocks come next."
        XCTAssertEqual(ValidationGate.keepingSpokenLineBreaks(shoes, transcript: "We launched a new line of shoes. Socks come next."), shoes)
    }

    func testAStartAfterAFinishedSentenceIsHeldToWhatWasSaid() {
        // A leading "hmm" doesn't hide a lost first word.
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("A new API key is needed.", before: "Deploy to staging.",
                                                             transcript: "Hmm, staging needs a new API key."))
        // An opening "So" or "Okay" the writer keeps is not a lost first word.
        for (field, said) in [("Deploy to staging.", "So staging needs a new API key before that."),
                              ("I pinged Raghav.", "Okay, Raghav says the build is green.")] {
            XCTAssertFalse(ValidationGate.writesAgainWithoutField(said, before: field, transcript: said), said)
        }
        let body = "Hi Priya,\n\nThe venue confirmed the booking."
        func start(_ asked: LineStart, _ text: String, before: String = body, said: String? = nil,
                   rules: String = "") -> LineStart {
            ValidationGate.checkedStart(asked, text: text, before: before, transcript: said ?? text, customRules: rules)
        }
        XCTAssertEqual(start(.newParagraph, "They need the headcount by Monday."), .sameLine)
        XCTAssertEqual(start(.newParagraph, "Thanks, Arun."), .newParagraph)
        XCTAssertEqual(start(.newParagraph, "Thanks for the update.", before: "Hi Priya,"), .newParagraph)
        XCTAssertEqual(start(.newLine, "Wednesday: updated billing.", before: "Monday: moved it.\nTuesday: fixed it."), .newLine)
        XCTAssertEqual(start(.sameLine, "The second phase starts in April.",
                             said: "New paragraph. The second phase starts in April."), .newParagraph)
        XCTAssertEqual(start(.sameLine, "Call the bank.", said: "Um, new line, call the bank."), .newLine)
        XCTAssertEqual(start(.sameLine, "New line of products ships today."), .sameLine)
        XCTAssertEqual(start(.newParagraph, "Separately, the office is closed on Monday."), .newParagraph)
        // The field's shape decides a mail's body, sign-off and name, and a list's next entry.
        XCTAssertEqual(start(.sameLine, "Thanks for the deck.", before: "Hi Priya,"), .newParagraph)
        XCTAssertEqual(start(.sameLine, "Thanks for the deck.", before: "Good morning team,"), .newParagraph)
        XCTAssertEqual(start(.sameLine, "Thanks for the deck.", before: "Good day,"), .newParagraph)
        XCTAssertEqual(start(.sameLine, "The venue is booked.", before: "Good news,"), .sameLine)
        XCTAssertEqual(start(.sameLine, "Thanks for the deck.", before: "Hi Priya,",
                             rules: "Keep messages in a single paragraph."), .sameLine)
        XCTAssertEqual(start(.sameLine, "Thanks, Arun."), .newParagraph)
        XCTAssertEqual(start(.sameLine, "Arun", before: body + "\n\nThanks,"), .newLine)
        XCTAssertEqual(start(.sameLine, "Sunscreen", before: "Packing\nPassport\nCharger"), .newLine)
        XCTAssertEqual(start(.sameLine, "Alice tomorrow.", before: "Please call"), .sameLine)
        XCTAssertEqual(start(.sameLine, "Alice tomorrow.", before: "Agenda:\nPlease call"), .sameLine)
        XCTAssertEqual(start(.sameLine, "Best to avoid this.", before: "Review notes\nThe layout looks clean."), .sameLine)
    }

    /// A sentence end the writer put after a field that stops mid-sentence goes.
    func testContinuesASentenceTheFieldLeftOpen() {
        let open = "Thanks for the update. I think we should"
        XCTAssertEqual(ValidationGate.continuingSentence(". Push the launch.", before: open), "Push the launch.")
        XCTAssertEqual(ValidationGate.continuingSentence(". The launch moves.", before: open), "the launch moves.")
        XCTAssertEqual(ValidationGate.continuingSentence(". Alice tomorrow.", before: "Please invite Priya and"), "Alice tomorrow.")
        // "that", "to", "will" and "with" can end a sentence.
        XCTAssertEqual(ValidationGate.continuingSentence(". She'll call back tomorrow.", before: "She's the one I spoke with"), ". She'll call back tomorrow.")
        XCTAssertEqual(ValidationGate.continuingSentence(". Let's move on.", before: "I agree with that"), ". Let's move on.")
        XCTAssertEqual(ValidationGate.continuingSentence(". Ask Meera.", before: "I don't want to"), ". Ask Meera.")
        XCTAssertEqual(ValidationGate.continuingSentence(". Thanks.", before: "Yes, I will"), ". Thanks.")
        XCTAssertEqual(ValidationGate.continuingSentence(". We should move on.", before: "It is what it is"), ". We should move on.")
        XCTAssertEqual(ValidationGate.continuingSentence(". I can push it.", before: open), "I can push it.")
        XCTAssertEqual(ValidationGate.continuingSentence("push it.", before: open), "push it.")
        XCTAssertEqual(ValidationGate.continuingSentence(". Next sentence.", before: "The build is green"), ". Next sentence.")
        // Any space between words, a no-break space or a tab too; a line break ends it.
        XCTAssertEqual(ValidationGate.continuingSentence(". Push the launch.", before: "I think we\u{00A0}should"), "Push the launch.")
        XCTAssertEqual(ValidationGate.continuingSentence(". Push the launch.", before: "Notes: we\tshould"), "Push the launch.")
        XCTAssertEqual(ValidationGate.continuingSentence(". Push the launch.", before: open + "\n"), ". Push the launch.")
    }

    /// The writer left out the number of the list's next item that was said.
    func testRestoresTheNextItemsNumber() {
        let list = "1. Book the flights\n2. Reserve the hotel"
        XCTAssertEqual(ValidationGate.restoringListNumber("rent a car.", before: list, transcript: "Three, rent a car."),
                       "3. Rent a car.")
        XCTAssertEqual(ValidationGate.restoringListNumber("Three people came.", before: list, transcript: "Three people came."),
                       "Three people came.")
        XCTAssertEqual(ValidationGate.restoringListNumber("Rent a car.", before: list, transcript: "Four, rent a car."),
                       "Rent a car.")
        XCTAssertEqual(ValidationGate.restoringListNumber("3. Rent a car.", before: list, transcript: "Three, rent a car."),
                       "3. Rent a car.")
        XCTAssertEqual(ValidationGate.restoringListNumber("Three, rent a car.", before: list, transcript: "Three, rent a car."),
                       "3. Rent a car.")
    }

    func testLeavesInternalQuotesAlone() {
        XCTAssertEqual(ValidationGate.stripArtifacts("She said \"hi\" to me."), "She said \"hi\" to me.")
    }

    /// The writer's one-line email gets the email layout; a message without
    /// both a greeting and a signed sign-off is left as written.
    func testAOneLineEmailIsLaidOut() {
        XCTAssertEqual(EmailLayout.apply("Hello Dr. Kim, I wanted to confirm my appointment at 3. Best, Sam."),
                       "Hello Dr. Kim,\n\nI wanted to confirm my appointment at 3.\n\nBest,\nSam")
        XCTAssertEqual(EmailLayout.apply("Hi Sam, iOS 18 is required. Best, Dana"),
                       "Hi Sam,\n\niOS 18 is required.\n\nBest,\nDana")
        XCTAssertEqual(EmailLayout.apply("Hi Sam, She replied, “Approved.” Thanks, Dana."),
                       "Hi Sam,\n\nShe replied, “Approved.”\n\nThanks,\nDana")
        XCTAssertEqual(EmailLayout.apply("Hi Sam, user_id is null in prod. Thanks, Dana"),
                       "Hi Sam,\n\nuser_id is null in prod.\n\nThanks,\nDana")
        XCTAssertEqual(EmailLayout.apply("Hi Sam, follow-up is ready. Best, Dana"),
                       "Hi Sam,\n\nFollow-up is ready.\n\nBest,\nDana")
        XCTAssertEqual(EmailLayout.apply("Hi Sam, can you check it? Thanks again, Dana"),
                       "Hi Sam,\n\nCan you check it?\n\nThanks again,\nDana")
        let oneLine = "Hi Sam, The release is ready. Thanks, Dana"
        XCTAssertEqual(EmailLayout.apply(oneLine, customRules: "Keep messages in a single paragraph."), oneLine)
        XCTAssertEqual(EmailLayout.apply(oneLine, customRules: "Spell it VoiceiQ."),
                       "Hi Sam,\n\nThe release is ready.\n\nThanks,\nDana")
        let laidOut = "Hi Priya,\n\nCan we move it to net 30?\n\nThanks,\nSrini"
        XCTAssertEqual(EmailLayout.apply(laidOut), laidOut)
        for prose in ["Hey, can you check the logs? Thanks, Ana.", "Hi Sam, Please review the report. Best Regards.",
                      "Hi Sam, Please review the report. Thanks Again.", "Hi Sam, Please review the report. Sincerely Yours.",
                      "Hi Sam, Let's check the store. Best Buy.", "Hi Sam, Please talk to Dr. Best, Dana.", "Thanks, Sam. I'll look at it tomorrow.",
                      "Dear team,\n\nThe release is ready."] {
            XCTAssertEqual(EmailLayout.apply(prose), prose)
        }
    }

    func testJoinedStationNeedsTheWholeScreenPhrase() {
        let raw = "Open wmirweb with 2 Bs docwest today."
        let station = "WMIR Webb Dock West"
        XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: [station]), "Open WMIR Webb Dock West today.")
        XCTAssertEqual(PromptV1.withShownSpellings("wmirweb with 2 Bs docwest", shown: [station]), station)
        XCTAssertEqual(PromptV1.withShownSpellings("Spell wmirweb with 2 Bs docwest", shown: [station]),
                       "Spell wmirweb with 2 Bs docwest")
        XCTAssertEqual(PromptV1.withShownSpellings("wmirweb with 2 Bs docwestern", shown: [station]),
                       "wmirweb with 2 Bs docwestern")
        for screen in [["Webb Dock West"], ["WMIR Webb Dock East"], ["WMIR Web Dock West"],
                       [station, "WMIR Webb Doc West"], ["WMIR Webb", "Dock West"]] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: screen), raw)
        }
    }

    func testStackedSpellingKeepsTheInitialHBeforeWriting() {
        for (raw, expected) in [("Ask Hannah with two N's without the H", "Ask Hanna"),
                                ("Ask Hannah with two ends without the H", "Ask Hanna"),
                                ("Ask Hannah with two Ns without the H", "Ask Hanna"),
                                ("Ask Hannah, with two Ns, without the H, please.", "Ask Hanna, please."),
                                ("Ask Hannah with two Ns without the H to join.", "Ask Hanna to join.")] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: []), expected)
        }
        for raw in ["Spell Hannah with two Ns without the H.", "Ask Hannah, without the H.",
                    "Ask Hannah with two ends without the age.", "Ask Hannah with two Ns without the H badge."] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: []), raw)
        }
    }

    func testSeparatedStationUsesTheWholeScreenPhrase() {
        let station = "WMIR Webb Dock West"
        for raw in ["WMIR Web with two B's Doc West", "WMIR Web with 2 Bs doc west"] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: [station]), station)
        }
        let raw = "WMIR Web with two B's Doc West"
        for shown in [["Webb Dock West"], ["WMIR Webb Dock East"], [station, "WMIR Webb Doc West"],
                      ["WMIR Webb", "Dock West"], ["WMIR Webb Do ckwest"]] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: shown), "WMIR Webb Doc West")
        }
    }

    func testStackedNotesNeedACompleteClause() {
        XCTAssertEqual(PromptV1.withSpellingNotesApplied("Ask Hannah with two Ns without the H to join."), "Ask Hannah to join.")
        for raw in ["Spell Hannah with two Ns without the H.", "Ask Hannah with two Ns without the H-shaped sign.",
                    "Ask Hannah with two ends.", "Use Funnel with two ends without the H.",
                    "She passed with two As without the B.", "Ask Hannah with two Ns without the H badge."] {
            XCTAssertEqual(PromptV1.withSpellingNotesApplied(raw), raw)
        }
    }

    func testScreenConfirmsOtherwiseMissedClauseEndSpelling() {
        let raw = "Book it with Web with two Bs."
        XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: ["Contact: Webb"]), "Book it with Webb.")
        XCTAssertEqual(PromptV1.withShownSpellings("Ask web with two Bs, please.", shown: ["Webb"]), "Ask Webb, please.")
        for shown in [[], ["Web"], ["Webbing"]] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: shown), raw)
        }
        let grade = "She passed with two As."
        XCTAssertEqual(PromptV1.withShownSpellings(grade, shown: ["Passed: 12 students"]), grade)
    }

    func testScreenDoesNotApplyHalfAStackOrRespellAnOpener() {
        for (raw, screen) in [("Ask hanah, with two Ns, without the H.", "Hannah"),
                              ("Ask Web with two Bs, with a capital W.", "webb@example.com"),
                              ("Ask sarah, with no H, double R.", "sara"),
                              ("Then, without the N, run it again.", "The build succeeded"),
                              ("Now, without the W, run it again.", "No errors found")] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: [screen]), raw)
        }
    }

    func testOnlyASpellingNoteAddsTheSpellingSection() {
        func line(_ raw: String) -> String? {
            let prompt = PromptV1.dictationPrompt(transcript: raw)
            guard let start = prompt.range(of: "(the letters or the note): ") else { return nil }
            return String(prompt[start.upperBound...].prefix { $0 != "." })
        }
        for (raw, expected) in [("Book the Web center, web with two Bs.", #""web" with "with two Bs" is written "Webb""#),
                                ("Book it under Web, with 2 Bs.", #""Web" with "with 2 Bs" is written "Webb""#),
                                ("The client is Sarfaraz, S A R F R A Z, add him.", #""Sarfaraz" with "S A R F R A Z" is written "Sarfraz""#),
                                ("We're switching to lift, L Y F T, for rides.", #""lift" with "L Y F T" is written "lyft", with its usual capitals"#),
                                ("Meet Aron, two A’s, at six.", #""Aron" with "two A’s" is written "Aaron""#),
                                ("Book it under Web, double B, for Friday.", #""Web" with "double B" is written "Webb""#),
                                ("Send it to Dana Smith, which is spelled with a Y.", #""Smith" with "with a Y" is written "Smyth""#),
                                ("Smith with a Y.", #""Smith" with "with a Y" is written "Smyth""#),
                                ("Her name is Sarah, with no H, she joins Monday.", #""Sarah" with "with no H" is written "Sara""#),
                                ("Ask Phillips, with one L, to join.", #""Phillips" with "with one L" is written "Philips""#),
                                ("His name is S A R F R A Z.", #"the letters "S A R F R A Z": write the one word or name they spell in their place, with its usual capitals"#),
                                ("It's spelled K W I K.", #"the letters "K W I K": write the one word or name they spell in their place, with its usual capitals"#),
                                ("My surname is spelled S M Y T H.", #"the letters "S M Y T H": write the one word or name they spell in their place, with its usual capitals"#),
                                ("Ask Hannah, without the H, to join.", #""Hannah" with "without the H": write "Hannah" spelled the way the note says"#),
                                ("Smith is spelled with a Y.", #""Smith" with "with a Y" is written "Smyth""#),
                                ("Sarfaraz is spelled S A R F R A Z.", #""Sarfaraz" with "S A R F R A Z" is written "Sarfraz""#),
                                ("The client is Sarfaraz, S-A-R-F-R-A-Z, add him.", #""Sarfaraz" with "S-A-R-F-R-A-Z" is written "Sarfraz""#),
                                ("The client is Sarfaraz, S, A, R, F, R, A, Z.", #""Sarfaraz" with "S, A, R, F, R, A, Z" is written "Sarfraz""#),
                                ("His name is S, A, R, F, R, A, Z.", #"the letters "S, A, R, F, R, A, Z": write the one word or name they spell in their place, with its usual capitals"#),
                                ("She's called L, E, I, G, H.", #"the letters "L, E, I, G, H": write the one word or name they spell in their place, with its usual capitals"#),
                                ("Hannah, without the H.", #""Hannah" with "without the H": write "Hannah" spelled the way the note says"#),
                                ("Hanna, two Hs.", #""Hanna" with "two Hs": write "Hanna" spelled the way the note says"#),
                                ("Thanks John, that's Jon without the H, I'll send it.", #""Jon" with "without the H": write "Jon" spelled the way the note says"#),
                                ("Her handle is Kiran, with a lowercase k.", #""Kiran" with "with a lowercase k": write "Kiran" spelled the way the note says"#),
                                ("Book it under Web, with two\nBs, for Friday.", #""Web" with "with two Bs" is written "Webb""#),
                                ("It's named, A D A M.", #"the letters "A D A M": write the one word or name they spell in their place, with its usual capitals"#),
                                // Two notes on one word are one stretch (Neon on 0.11.0).
                                ("Ask Hannah, with two Ns, without the H, please.", #""Hannah" with "with two Ns, without the H" is written "Hanna""#),
                                ("Ask Hannah with two Ns without the H.", #""Hannah" with "with two Ns, without the H" is written "Hanna""#),
                                ("Ask Hannah with two N's without the H.", #""Hannah" with "with two N's, without the H" is written "Hanna""#),
                                ("Ask Hannah with two ends without the H.", #""Hannah" with "with two Ns, without the H" is written "Hanna""#),
                                ("Ask Sara with two Rs with a capital S.", #""Sara" with "with two Rs, with a capital S" is written "Sarra""#),
                                // As pre-recorded STT-3.7 writes them: a hesitation, and a pause as a cut-off.
                                ("Ask Smith, uh, spelled with a Y, to call me.", #""Smith" with "with a Y" is written "Smyth""#),
                                ("Ask Smith- with a Y, scratch that, ask Jones.", #""Smith" with "with a Y" is written "Smyth""#),
                                // Without commas, as both speech models often write them (2026-12-11 recheck).
                                ("Please ask Smith with a Y to send the contract.", #""Smith" with "with a Y" is written "Smyth""#),
                                ("Her name is Sarah with no H and she joins Monday.", #""Sarah" with "with no H" is written "Sara""#),
                                ("Thanks, John. That's John without the H. I'll send it.", #""John" with "without the H" is written "Jon""#)] {
            XCTAssertEqual(line(raw), expected, raw)
        }
        // A note mid-phrase counts when the screen shows the word as spelled (cyron's "WMIR Webb Dock West"):
        // it is applied before the writer, which then gets no note to keep.
        let stations = ["Stations\nWMIR Webb Dock West"]
        for (raw, applied) in [("Open the WMIR web with 2B Stock West report.", "Open the WMIR Webb Stock West report."),
                               ("Open the WMIR web with 2B's Doc West report.", "Open the WMIR Webb Dock West report."),
                               ("WMIR web with two Bs Dock West.", "WMIR Webb Dock West.")] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: stations), applied)
            XCTAssertNil(line(raw), raw)
            XCTAssertNil(line(applied), applied)
        }
        for (raw, screen) in [("Open the WMIR web with 2B Stock West report.", "Webbing and straps"),
                              ("She passed with two As in May.", "Passed: 12 students"),
                              // A note that ends its clause stays for the writer.
                              ("Book the Web center, web with two Bs.", "Webb Center")] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: [screen]), raw)
        }
        // With the note applied, the answer's spelling is not words lost from a field.
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("WMIR Webb Dock West.", before: "Stations to check: ",
                                                              transcript: PromptV1.withShownSpellings("WMIR web with two Bs Dock West.", shown: stations)))
        XCTAssertEqual(PromptV1.dictationPrompt(transcript: "Ask Smith with a Y, yes, Smith with a Y.")
            .components(separatedBy: "is written \"Smyth\"").count, 2)
        let many = ["Ann", "Bea", "Cal", "Dev", "Eli", "Fay", "Gus", "Hal", "Ivy"].map { "Ask \($0), without a double Q." }.joined(separator: " ")
        XCTAssertEqual(line(many)?.components(separatedBy: "; ").count, 8)
        // The checks still see every note past the prompt's eight (Neon on 0.12.0).
        XCTAssertEqual(PromptV1.withSpellingNotesApplied(many), ["Ann", "Bea", "Cal", "Dev", "Eli", "Fay", "Gus", "Hal", "Ivy"].map { "Ask \($0)." }.joined(separator: " "))
        // A repeated note doesn't use up the eight.
        let repeated = String(repeating: "Ask Smith, with a Y. ", count: 8) + "Ask Bea, with two Es."
        XCTAssertEqual(line(repeated)?.components(separatedBy: "; ").count, 2)
        // Only a clear rule is worked out; the writer gets the rest.
        for (word, note, written) in [("Catherine", "with a K", "Katherine"), ("Brooks", "with two O's", "Brooks"),
                                      ("kiran", "with a capital K", "Kiran"), ("O'Connor", "with a K", "O'Konnor"),
                                      ("Hanna", "without the H", "Anna"), ("Clare", "with a K", "Klare"), ("Kate", "with a C", "Cate"),
                                      ("Isabel", "with a Z", "Izabel"), ("Lynn", "with an I", "Linn"),
                                      ("Rosa", "with a Z", "Roza"), ("Eliza", "with an S", "Elisa")] {
            XCTAssertEqual(PromptV1.spelling(of: word, by: note), written, word)
        }
        for (word, note) in [("Hannah", "without the H"), ("Phillip", "without an L"), ("Chris", "with a K"), ("Katie", "with a Y"),
                             ("Stacey", "with an I"), ("Shreya", "with a Z"), ("Anna", "with a K"), ("Webb", "without a double B"),
                             ("Billie", "with a Y"), ("Vicky", "with an I"), ("Gonzales", "with a Z"), ("Clark", "with a K"),
                             ("Kiran", "without a capital K"), ("Hanna", "with two Hs"), ("Sasha", "with a Z")] {
            XCTAssertNil(PromptV1.spelling(of: word, by: note), word)
        }
        for raw in ["Book a room with two beds.", "We go with plan B.", "Put the A team on it.", "We'll go with the A team.",
                    "Start every heading with a capital letter.", "Spell your name with a Y.", "Spell Smith with a Y.",
                    "Did you spell Sarah with no H?", "Number 5 should say Harbor's list first.", "Run it with an A/B test first.",
                    "Ship it with a T-shirt.", "She travels with a U.S. passport.", "He graduated with an A in math.",
                    "He graduated with an A.", "She passed with a B.", "She passed without a D.", "She graduated with two As.",
                    "Go with the A, not the B.", "Good idea.\nGo with the A, not the B.", "We can go either way, with the A, not the B.",
                    "He passed the test. With an A, he made the honor roll.", "The password starts with a capital S.",
                    "Charge the battery with 2 A, please.", "Run it without the x, please.", "Cut it with 2 m.",
                    "It comes with double A batteries.", "Rewrite it with a C++ service.", "Meet with two o'clock slots.",
                    "Pick options A B C D.", "Pick options A, B, C, D.", "Pick from these options, A, B, C, D.",
                    "Bring the form. A, B, C, D are the choices.", "We finished the report. H T T P is fixed.",
                    "Please R.S.V.P. by Friday.", "Check the H T T P logs for the timeout.",
                    "However, H T T P is fixed.", "In production, H T T P timed out.", "On Friday, H T T P was slow.",
                    "For example, H T M L works.", "Actually, J S O N failed.", "Pick from these options, A B C D.",
                    "However, with an A, he passed.", "First, with a capital S, start the password.",
                    "Separately, without the S, it breaks.", "Honestly, without the H.", "Finally, with two As.",
                    "Charge with 2 A, please.", "Ship without the S.", "Start without the S.", "Boil with 2 L, then simmer.",
                    "Passed with two As.", "Replace X with a Y.", "Compare B with a C.", "Run X without the Y.",
                    "Send B with a capital C.", "Charge the MacBook with 2 A, please.", "She graduated from Stanford with two As.",
                    "Run Linux without the X, please.", "He passed English with an A.",
                    "A check written with a capital C clears.", "A variable written with a lowercase x is local.",
                    "She graduated from Stanford with 2 As.", "Passed with 2 As.", "Ran with 2 As.", "Won with 2 Os.",
                    "So, J S O N failed.", "No, J S O N failed.", "Then, H T T P timed out.", "In part, H T T P is slow.",
                    "In a list, H T M L uses tags.", "At the top, H T T P is used.", "Pick a card, A, B, C, D.",
                    "He passed English without an F.", "She passed Math without a D.", "Run Chrome without the X, please.",
                    "Run Python without the C, please.", "Run Linux without the Xs, please.",
                    "Start Docker with a capital D flag for debug.", "Run Git with a capital G flag.",
                    "Pass Python with a capital O to optimize.", "Call Chrome with a lowercase c option.",
                    "Mark Monday with a capital M on the chart.",
                    "The check, written with a capital C, cleared.", "A variable, written with a lowercase x, is local.",
                    "Variables written with a lowercase x are local.", "It's Sam without a lowercase s.",
                    "Yeah, Y A M L works.", "What, H T T P is down?", "Help, H T T P is down.", "Yeah, with an A.",
                    "He passed English with an A and moved on.", "She passed Math without a D and a C.",
                    "Mark the Box with an X to finish.", "Draw it with 2B pencils.", "Shade the Box with 2B pencils.",
                    "Ask Smith with a Y shaped bracket."] {
            XCTAssertNil(line(raw), raw)
        }
    }

    /// A spelling note and the word it spells become one word in the answer; with text in the
    /// field that is not "the writer lost what was said" (Neon on 0.11.0).
    func testASpelledOutWordIsNotAsLostWord() {
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("His name is Sarfraz.", before: "Hi team,",
                                                              transcript: "His name is S A R F R A Z."))
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("Please ask Smyth to send the contract.", before: "I spoke to Smith yesterday.",
                                                              transcript: "Please ask Smith, with a Y, to send the contract."))
        // A spelled name the field holds that the answer drops still asks again (Codex on #294).
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Please ask him to send the contract.", before: "I spoke to Smith yesterday.",
                                                             transcript: "Please ask Smith, with a Y, to send the contract."))
        // An initial word is not a name by capitalization alone. An uncertain
        // respelling of a non-initial name goes through the tidy route.
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("Jorge.", before: "Horhay sent it.", transcript: "Horhay, with a J."))
        XCTAssertEqual(ValidationGate.writerDecision("Ask Jorge to review.", before: "Horhay sent it.",
                                                     transcript: "Ask Horhay, with a J, to review."), .tidy)
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("to review.", before: "Ask Brooks",
                                                              transcript: "Ask Brooks, with two Os, to review."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask Jones instead.", before: "Smith is available.",
                                                              transcript: "Ask Smith, with a Y, to review, scratch that, ask Jones instead."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask Jones to review.", before: "Smith is available.",
                                                              transcript: "Ask Smith spelled S M Y T H to review, scratch that, ask Jones to review."))
        // Two notes on one word overlap no more (Neon on 0.11.0: this crashed in a field with text).
        XCTAssertEqual(PromptV1.withSpellingNotesApplied("Ask Hannah, with two Ns, without the H, please."), "Ask Hannah please.")
        let stacked = "Ask Hannah, with two Ns, without the H"
        XCTAssertEqual(ValidationGate.writerDecision("Ask Hana.", before: "Hi team,", transcript: stacked), .tidy)
        XCTAssertEqual(ValidationGate.writerDecision("Ask Hanna.", before: "Hi team,", transcript: stacked), .keep)
        // A new sentence that opens on the field's last word may write it as spelled.
        XCTAssertFalse(ValidationGate.writesAgainWithoutField("Smyth.", before: "I emailed Smith.", transcript: "Smith with a Y."))
        for cue in ["scratch that", "no wait", "never mind", "sorry"] {
            XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask Jones.", before: "Smith is available.",
                                                                  transcript: "Ask Smith, with a Y, \(cue), ask Jones."), cue)
        }
        // ...also after a hesitation or a chained word (Neon on #303).
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask Jones.", before: "Smith is available.",
                                                              transcript: "Ask Smith, with a Y, uh wait, ask Jones."))
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Ask Smith, ask Jones.", before: "Smith is available.",
                                                             transcript: "Ask Smith, with a Y, ok, scratch that, ask Jones."))
        // A note on the next line spells nothing on this one.
        XCTAssertEqual(PromptV1.withSpellingNotesApplied("Ask Smith, with a Y,\nwith an A, he passed."), "Ask Smith\nwith an A, he passed.")
        // STT-3.7's cut-off mark sets the word apart like a comma.
        XCTAssertEqual(PromptV1.withSpellingNotesApplied("Ask Hannah- without the H."), "Ask Hannah.")
        // A dropped opening name asks again when the field ends with it as spelled.
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Will reply.", before: "I emailed Smyth.",
                                                             transcript: "Smith, with a Y, will reply."))
        // A spelled name dropped from the answer asks again when the field holds it as spelled.
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Please ask him to send the contract.", before: "I spoke to Smyth yesterday.",
                                                             transcript: "Please ask Smith, with a Y, to send the contract."))
        // Without a note, a name from the field that the answer drops still asks again.
        XCTAssertTrue(ValidationGate.writesAgainWithoutField("Please ask him to send the contract.", before: "I spoke to Smith yesterday.",
                                                             transcript: "Please ask Smith to send the contract."))
    }
}
