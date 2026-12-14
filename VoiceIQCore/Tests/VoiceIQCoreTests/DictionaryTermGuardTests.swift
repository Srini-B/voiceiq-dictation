import XCTest
@testable import VoiceIQCore

/// The writer never puts a Dictionary term in place of a spoken word it doesn't sound like.
final class DictionaryTermGuardTests: XCTestCase {
    func testPolishBesideAResolvedNameDoesNotMoveIt() {
        let raw = "Ask Hanna Neil today.", reply = "Ask Hanna Anil today."
        XCTAssertNil(DictionaryTermGuard.apply(reply, transcript: raw, terms: ["Anil"], protected: ["Hanna"]))
        XCTAssertEqual(DictionaryTermGuard.apply(reply, transcript: raw, terms: ["Anil"], protected: ["Hanna"],
                                                 rules: [.init(wrong: "Neil", right: "Anil")]), reply)
        for (raw, answer) in [
            ("Ask uh Hanna to join.", "Ask Hanna to join."),
            ("Hi Hanna comma please send it.", "Hi Hanna, please send it."),
            ("Ask John, I mean, Hanna to review.", "Ask Hanna to review."),
            ("That is Hanna tomorrow.", "That's Hanna tomorrow."),
            ("That’s Hanna tomorrow.", "That is Hanna tomorrow."),
            ("Hanna is ready.", "Hanna’s ready."),
            ("Ask Hanna. Neil will join.", "Ask Hanna. Anil will join."),
            ("Ask Hanna pls.", "Ask Hanna please."),
            ("2. Hanna will join.", "Hanna will join."),
            ("Ask uh Hanna to meet Hanna tomorrow.", "Ask Hanna to meet Hanna tomorrow.")
        ] {
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: raw, terms: ["Anil", "please"],
                                                     protected: ["Hanna"]), answer, raw)
        }
        for (raw, answer) in [("Ask Hanna tomorrow.", "Ask tomorrow Hanna."),
                              ("Ask Hanna and John.", "Ask John and Hanna."),
                              ("Ask Hanna and Hannah.", "Ask Hannah and Hanna."),
                              ("Ask Hanna Jones to join.", "Ask Hanna James to join."),
                              ("Ask Jones Hanna to join.", "Ask James Hanna to join."),
                              ("Ask Hanna Patel to join.", "Ask Hanna to join."),
                              ("Ask Hanna van der Meer to join.", "Ask Hanna to join."),
                              ("Ask Hanna van der Meer to join.", "Ask Hanna de la Cruz to join."),
                              ("Ask Hanna today to join.", "Ask Hanna van der Meer to join."),
                              ("Ask María del Hanna to join.", "Ask Hanna to join."),
                              ("Ask Hanna Patel to join.", "Ask Hanna today to join."),
                              ("Ask Hanna uh Patel to join.", "Ask Hanna to join."),
                              ("Ask Mary Hanna to join.", "Ask Hanna to join."),
                              ("Ask Hanna Patel.", "Ask Hanna."),
                              ("Ask Hanna comma today.", "Ask Hanna Patel today."),
                              ("Ask Hanna today to join.", "Ask Hanna Patel to join."),
                              ("Ask Hanna today to join.", "Ask Hanna Patel to join tomorrow."),
                              ("Ask Hanna today.", "Ask Hanna Patel tomorrow."),
                              ("Ask uh Hanna today.", "Ask Hanna Patel today.")] {
            XCTAssertNil(DictionaryTermGuard.apply(answer, transcript: raw, terms: [], protected: ["Hanna"]), raw)
        }
    }

    func testRejectsWholeAnswerForPartialOrAdjacentNameEdits() {
        for (raw, answer, term) in [
            ("Ask Hanna Patel to join.", "Ask Hannah Patel to join.", "Hannah Patel"),
            ("Ask John, I mean, Hanna to review.", "Ask Hannah to review.", "Hannah"),
            ("Ask Hanna, sorry, uh, to review.", "Ask Hannah to review.", "Hannah"),
            ("Ask Hanna, sorry, to review.", "Ask Hannah to review.", "Hannah"),
            ("Ask Hanna, like, to review.", "Ask Hannah to review.", "Hannah"),
            ("Email Hanna, yeah.", "Email Hannah.", "Hannah"),
            ("Hanna is ready.", "Hannah's ready.", "Hannah"),
            ("John's is Hanna, and that is fine.", "John's is Hannah, and that's fine.", "Hannah"),
            ("Ask Hanna today.", "Ask Hanna Patel today.", "Hanna Patel"),
            ("Ask Hanna to review.", "Ask Anna to review.", ""),
            ("Ask Hanna to review.", "Ask to review.", ""),
            ("Ask Hanna to review.", "Ask Hanna and Hanna to review.", "")
        ] {
            XCTAssertNil(DictionaryTermGuard.apply(answer, transcript: raw, terms: term.isEmpty ? [] : [term],
                                                   protected: ["Hanna"]), raw)
        }
    }

    func testKeepsCertifiedSpellingAndWriterPolish() {
        for answer in ["Ask Hanna to join.", "Ask Hanna's team to join.", "Ask Hanna’s team to join."] {
            let raw = "Uh, please " + answer.replacingOccurrences(of: "'s", with: "").replacingOccurrences(of: "’s", with: "")
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: raw, terms: ["Hannah"], protected: ["Hanna"]), answer)
        }
        let unchanged = "Hanna will join. Ask hanna tomorrow."
        XCTAssertEqual(DictionaryTermGuard.apply(unchanged, transcript: unchanged, terms: ["Hanna"], protected: ["hanna"]), unchanged)
        XCTAssertNil(DictionaryTermGuard.apply("Open WMIR Web Dock West and check WMIR Web Dock West.",
                                               transcript: "open wmir webb dock west and check WMIR Webb Dock West.",
                                               terms: ["Web"], protected: ["WMIR Webb Dock West"]))
    }

    func testRejectsMalformedProtectedPossessives() {
        for name in ["Hanna'S", "Hanna’S", "Hanna’s's", "Hanna's’s", "Hanna's's"] {
            XCTAssertNil(DictionaryTermGuard.apply("Ask \(name) team.", transcript: "Ask Hanna team.",
                                                   terms: [], protected: ["Hanna"]), name)
        }
    }

    func testUnrelatedTermStillGetsChecked() {
        let raw = "Email Hanna to review. Ask Nkechi to, like, send it, and to go."
        let answer = "Email Hanna to review. Ask VoiceiQ to send it, and go."
        for protected in [[], ["Hanna"]] {
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: raw, terms: ["VoiceiQ"], protected: protected),
                           "Email Hanna to review. Ask Nkechi to send it, and go.")
        }
    }

    func testNameContextSkipsHesitationsAndRecognizesAmpersands() {
        for (raw, answer, term, expected) in [
            ("Ask uh Karan tomorrow.", "Ask Kiran tomorrow.", "Kiran", "Ask Karan tomorrow."),
            ("Uh Karan", "Kiran", "Kiran", "Karan"),
            ("Karan and uh Harsh will meet.", "Karan and Harish will meet.", "Harish", "Karan and Harsh will meet."),
            ("Ask Hanna. Karan & Harsh will meet.", "Ask Hanna. Kiran & Harsh will meet.", "Kiran", "Ask Hanna. Karan & Harsh will meet.")
        ] {
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: raw, terms: [term]), expected, raw)
        }
        XCTAssertNil(DictionaryTermGuard.apply("Ask Hanna. Kiran & Harsh will meet.",
                                               transcript: "Ask Hanna. Karan & Harsh will meet.",
                                               terms: ["Kiran"], protected: ["Hanna"]))
    }

    func testNamesAcrossSkippedSpeechAndAdjacentWriterEdits() {
        for (raw, expected) in [
            ("Invite Hanna, uh, Hannah, and John tomorrow.", "Invite Hanna, Hannah, and John tomorrow."),
            ("Invite Hanna comma Hannah and John tomorrow.", "Invite Hanna, Hannah, and John tomorrow."),
            ("Invite Hannah um Hanna.", "Invite Hannah, Hanna."),
            ("Ask, you know, Hanna to review.", "Ask Hanna to review."),
            ("Ask, I mean, Hanna to review.", "Ask Hanna to review."),
            ("Ask John, sorry, Hanna to review.", "Ask Hanna to review."),
            ("That is Hanna tomorrow.", "That's Hanna tomorrow."),
            ("Ask Hanna, Hanna to review.", "Ask Hanna to review.")
        ] {
            let answer = expected.replacingOccurrences(of: #"\bHanna\b"#, with: "Hannah", options: .regularExpression)
            XCTAssertNil(DictionaryTermGuard.apply(answer, transcript: raw, terms: ["Hannah"], protected: ["Hanna"]), raw)
        }
    }

    func testPunctuationCannotHideAChangedName() {
        for (raw, answer) in [
            ("Ask Hanna van der Meer.", "Ask Hanna, Meer."),
            ("Ask Hanna and Patel.", "Ask Hanna vs. Patel."),
            ("Ask Patel and Hanna.", "Ask Patel vs. Hanna."),
            ("Ask Hanna, Patel to join.", "Ask Hanna to join."),
            ("Ask Patel, Hanna to join.", "Ask Hanna to join."),
            ("Ask Hanna today.", "Ask Hanna, Patel."),
            ("Ask Patel and John, I mean, Hanna.", "Ask Patel Hanna.")
        ] {
            XCTAssertNil(DictionaryTermGuard.apply(answer, transcript: raw, terms: [], protected: ["Hanna"]), raw)
        }
        let corrected = "Ask Patel and Hanna."
        XCTAssertEqual(DictionaryTermGuard.apply(corrected, transcript: "Ask Patel and John, I mean, Hanna.",
                                                 terms: [], protected: ["Hanna"]), corrected)
    }

    func testFillerWordsCanBeSurnames() {
        for name in ["Oh", "Well", "Right", "Just"] {
            let raw = "Ask Hanna \(name) today."
            XCTAssertNil(DictionaryTermGuard.apply(raw, transcript: "Ask Hanna today.", terms: [], protected: ["Hanna"]), name)
            for reply in ["Ask Hanna today.", "Ask \(name) Hanna today."] {
                XCTAssertNil(DictionaryTermGuard.apply(reply, transcript: raw, terms: [], protected: ["Hanna"]), raw)
            }
            XCTAssertNil(DictionaryTermGuard.apply("Ask Hanna today.", transcript: "Ask Hanna \(name.lowercased()) today.",
                                                   terms: [name], protected: ["Hanna"]), name)
        }
        let clean = "Ask Hanna today."
        XCTAssertEqual(DictionaryTermGuard.apply(clean, transcript: "Ask Hanna, well, today.", terms: [], protected: ["Hanna"]), clean)
    }

    func testConnectorChangesKeepTheRightHanna() {
        for (raw, reply) in [("Ask Hanna and van der Meer.", "Ask Hanna van der Meer."),
                             ("Ask Hanna and Meer.", "Ask Hanna van meer."),
                             ("Ask Hanna comma van der Meer.", "Ask Hanna van der Meer.")] {
            XCTAssertNil(DictionaryTermGuard.apply(reply, transcript: raw, terms: [], protected: ["Hanna"]), raw)
        }
        for (first, second) in [("Hanna", "Meer"), ("Meer", "Hanna")] {
            for (spoken, written) in [("and", "van"), ("or", "de la"), ("comma", "van der"), ("van", "and")] {
                let raw = "Ask \(first) \(spoken) \(second) to join."
                let changed = "Ask \(first) \(written) \(second) to join."
                XCTAssertNil(DictionaryTermGuard.apply(changed, transcript: raw, terms: [], protected: ["Hanna"]), raw)
            }
        }
        for (first, second) in [("Hanna", "Patel"), ("Patel", "Hanna")] {
            for (command, mark) in [("comma", ", "), ("uh comma", ", "), ("new line", "\n"), ("full stop", ". ")] {
                let raw = "Invite \(first) \(command) \(second) comma and John."
                let joined = "Invite \(first) \(second), and John."
                let separated = "Invite \(first)\(mark)\(second), and John."
                XCTAssertNil(DictionaryTermGuard.apply(joined, transcript: raw, terms: [], protected: ["Hanna"]), raw)
                XCTAssertEqual(DictionaryTermGuard.apply(separated, transcript: raw, terms: [], protected: ["Hanna"]), separated, raw)
            }
            for (spoken, written) in [("and", "&"), ("&", "and"), ("or", "/"), ("/", "or"), ("versus", "vs.")] {
                let raw = "Ask \(first) \(spoken) \(second) to join."
                let joined = "Ask \(first) \(second) to join."
                let separated = "Ask \(first) \(written) \(second) to join."
                XCTAssertNil(DictionaryTermGuard.apply(joined, transcript: raw, terms: [], protected: ["Hanna"]), raw)
                XCTAssertEqual(DictionaryTermGuard.apply(separated, transcript: raw, terms: [], protected: ["Hanna"]), separated)
            }
        }
        XCTAssertTrue(DictionaryTermGuard.preservesSpellings(["Hanna"], in: "Ask Hanna Patel.", transcript: "Ask Hanna uh Patel."))
        XCTAssertTrue(DictionaryTermGuard.preservesSpellings(["Hanna"], in: "Ask Hanna, Patel.", transcript: "Ask Hanna and Patel."))
        XCTAssertFalse(DictionaryTermGuard.preservesSpellings(["Hanna"], in: "Ask Hanna Patel.", transcript: "Ask Hanna about Patel."))
        XCTAssertFalse(DictionaryTermGuard.preservesSpellings(["Hanna"], in: "Ask Hanna Meer.", transcript: "Ask Hanna van der Meer."))
        for (said, written) in [("vs.", "versus"), ("/", "or"), ("&", "and")] {
            let answer = "Ask Hannah \(written) Hannah tomorrow."
            for (left, right) in [("Hanna", "Hannah"), ("Hannah", "Hanna")] {
                for tail in ["tomorrow", "tomorrow uh"] {
                    let raw = "Ask \(left) \(said) \(right) \(tail)."
                    XCTAssertNil(DictionaryTermGuard.apply(answer, transcript: raw, terms: ["Hannah"], protected: ["Hanna"]), raw)
                }
            }
        }
    }

    func testRejectsAmbiguousDuplicates() {
        let answer = "Ask Hannah and Hannah tomorrow."
        XCTAssertNil(DictionaryTermGuard.apply(answer, transcript: "Ask Hanna tomorrow.",
                                               terms: ["Hannah"], protected: ["Hanna"]))
        XCTAssertNil(DictionaryTermGuard.apply(answer, transcript: "Ask Hanna and Hannah and Hanna tomorrow.",
                                               terms: ["Hannah"], protected: ["Hanna"]))
    }

    func testProtectedNameKeepsSentenceCapitalization() {
        let resolved = PromptV1.resolvedSpellings("Web with two Bs is ready.", shown: ["webb@example.com"])
        XCTAssertEqual(resolved.protected, ["webb"])
        XCTAssertTrue(DictionaryTermGuard.preservesSpellings(resolved.protected, in: "Webb is ready.", transcript: resolved.text))
        XCTAssertFalse(DictionaryTermGuard.preservesSpellings(["webb"], in: "Ask Webb.", transcript: "Ask webb."))
        XCTAssertFalse(DictionaryTermGuard.preservesSpellings(["webb"], in: "WEBB is ready.", transcript: resolved.text))
        for term in ["Hanna", "Hannah"] {
            XCTAssertEqual(DictionaryTermGuard.apply("\(term) will join, and ask Hanna tomorrow.",
                                                     transcript: "hanna will join, and ask Hanna tomorrow.",
                                                     terms: [term], protected: ["Hanna"]),
                           term == "Hanna" ? "Hanna will join, and ask Hanna tomorrow." : nil)
        }
    }

    func testHesitationDoesNotHideDistinctName() {
        XCTAssertEqual(DictionaryTermGuard.apply("Kiran Petrova is presenting.", transcript: "Uh Karan Petrova is presenting.",
                                                 terms: ["Kiran"]), "Karan Petrova is presenting.")
        XCTAssertEqual(DictionaryTermGuard.apply("Ask Kiran tomorrow.", transcript: "Ask Karan uh tomorrow.",
                                                 terms: ["Kiran"]), "Ask Karan tomorrow.")
    }

    func testStackedNotesBeforeTimePhrases() {
        for when in ["today", "tonight", "by Friday", "on Monday", "tomorrow"] {
            let lead = "Send the draft to John, and send the invite to "
            let resolved = PromptV1.resolvedSpellings(lead + "Hannah with two Ns without the H \(when).", shown: [])
            XCTAssertEqual(resolved.protected, ["Hanna"], when)
            XCTAssertEqual(resolved.text, lead + "Hanna \(when).")
            XCTAssertNil(DictionaryTermGuard.apply(lead + "Hannah \(when).", transcript: resolved.text,
                                                   terms: ["Hannah"], protected: resolved.protected))
        }
    }

    func testAdjacentNamesKeepTheirOwnSpelling() {
        for (names, written) in [("Hanna, Hannah", "Hannah, Hannah"),
                                 ("Hannah, Hanna", "Hannah, Hannah"),
                                 ("Hannah, Hanna, Hannah", "Hannah, Hannah, Hannah")] {
            let answer = "Invite \(written), and John tomorrow."
            for tail in ["and John tomorrow", "and John tomorrow uh"] {
                let raw = "Invite \(names), \(tail)."
                XCTAssertNil(DictionaryTermGuard.apply(answer, transcript: raw, terms: ["Hannah"], protected: ["Hanna"]), raw)
                let exact = "Invite \(names), and John tomorrow."
                XCTAssertEqual(DictionaryTermGuard.apply(exact, transcript: raw, terms: ["Hannah"], protected: ["Hanna"]), exact)
            }
        }
    }

    func testResolvedNameSurvivesASplitOrJoinedDictionaryTerm() {
        for (name, term) in [("Maryann", "Mary Ann"), ("Mary Ann", "Maryann"),
                             ("Mary", "Mary Ann"), ("Ann", "Mary Ann")] {
            let raw = "Ask \(name) tomorrow."
            XCTAssertNil(DictionaryTermGuard.apply("Ask \(term) tomorrow.", transcript: raw,
                                                   terms: [term], protected: [name]))
        }
        XCTAssertNil(DictionaryTermGuard.apply("Ask Mary Ann tomorrow.", transcript: "Ask Maryann tomorrow.",
                                               terms: ["Mary"], protected: ["Maryann"]))
        XCTAssertNil(DictionaryTermGuard.apply("Ask Mary Ann tomorrow.", transcript: "Ask Mary tomorrow.",
                                               terms: ["Ann"], protected: ["Mary"]))
    }

    func testUnrelatedWordsBetweenRepeatedAnchorsCannotOverrideSpelling() {
        XCTAssertNil(DictionaryTermGuard.apply("Send the draft to John, and send the invite to Hannah tomorrow.",
                                               transcript: "Uh, send the draft to John, and send the invite to Hanna tomorrow.",
                                               terms: ["Hannah"], protected: ["Hanna"]))
        XCTAssertNil(DictionaryTermGuard.apply("Open the WMIR portal and we check WMIR Web Dock West.",
                                               transcript: "Uh, open the WMIR portal and we check WMIR Webb Dock West.",
                                               terms: ["Web"], protected: ["WMIR Webb Dock West"]))
    }

    func testIdenticalNeighboursKeepEachNamesOwnSpelling() {
        for (raw, first) in [("Uh, ask John to meet, and ask Hanna to review.", "John"),
                             ("Uh, ask Hannah to meet, and ask Hanna to review.", "Hannah"),
                             ("Ask Neil to meet, and ask Hanna to review.", "Anil")] {
            XCTAssertNil(DictionaryTermGuard.apply("Ask \(first) to meet, and ask Hannah to review.",
                                                   transcript: raw, terms: ["Anil", "Hannah"], protected: ["Hanna"]))
            let exact = "Ask \(first) to meet, and ask Hanna to review."
            XCTAssertEqual(DictionaryTermGuard.apply(exact, transcript: raw, terms: ["Anil", "Hannah"], protected: ["Hanna"]), exact)
        }
        XCTAssertNil(DictionaryTermGuard.apply("Open the WMIR East Dock and check WMIR Web Dock West.",
                                               transcript: "Uh, open the WMIR East Dock and check WMIR Webb Dock West.",
                                               terms: ["Web"], protected: ["WMIR Webb Dock West"]))
    }

    func testRepeatedAnchorsKeepResolvedSpellings() {
        for (raw, answer, term, expected) in [
            ("Send the draft to John, and send the invite to Hannah with two Ns without the H tomorrow.",
             "Send the draft to John, and send the invite to Hannah tomorrow.", "Hannah",
             "Send the draft to John, and send the invite to Hanna tomorrow."),
            ("Open the WMIR portal and check wmirweb with 2 Bs docwest.",
             "Open the WMIR portal and check WMIR Web Dock West.", "Web",
             "Open the WMIR portal and check WMIR Webb Dock West."),
            ("Ask Hannah with two Ns without the H to review it, and ask John about the entire quarterly budget to approve it.",
             "Ask Hannah to review it, and ask John about the entire quarterly budget to approve it.", "Hannah",
             "Ask Hanna to review it, and ask John about the entire quarterly budget to approve it.")
        ] {
            let resolved = PromptV1.resolvedSpellings(raw, shown: ["WMIR Webb Dock West"])
            XCTAssertEqual(resolved.text, expected)
            XCTAssertNil(DictionaryTermGuard.apply(answer, transcript: resolved.text, terms: [term], protected: resolved.protected))
        }
        XCTAssertNil(DictionaryTermGuard.apply("Open the WMIR portal and check WMIR Web Dock West.",
                                               transcript: "Uh, open the WMIR portal and check WMIR Webb Dock West.",
                                               terms: ["Web"], protected: ["WMIR Webb Dock West"]))
    }

    func testResolvedSpellingPreservesCaseAndDiacritics() {
        for term in ["WEBB", "Wébb"] {
            XCTAssertNil(DictionaryTermGuard.apply("WMIR \(term) Dock West.", transcript: "WMIR Webb Dock West.",
                                                   terms: [term], protected: ["WMIR Webb Dock West"]))
        }
    }

    func testPossessiveDoesNotHideADistinctName() {
        for suffix in ["'s", "’s"] {
            let raw = "Ask Karan\(suffix) team to join."
            XCTAssertEqual(DictionaryTermGuard.apply("Ask Kiran\(suffix) team to join.", transcript: raw, terms: ["Kiran"]), raw)
        }
    }

    func testDictionaryCorrectionsRespectNameAndSentenceBoundaries() {
        for (raw, answer, term) in [("Ask Stacy to join.", "Ask Stacey to join.", "Stacey"),
                                    ("Call Neil tomorrow.", "Call Anil tomorrow.", "Anil"),
                                    ("We met Karan. Tomorrow we leave.", "We met Kiran. Tomorrow we leave.", "Kiran")] {
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: raw, terms: [term]), answer)
        }
    }

    func testWriterCannotUndoResolvedSpellings() {
        for (raw, answer, term, expected) in [
            ("Ask Hannah with two Ns without the H to join.", "Ask Hannah to join.", "Hannah", "Ask Hanna to join."),
            ("wmirweb with 2 Bs docwest.", "WMIR Web Dock West.", "Web", "WMIR Webb Dock West."),
            ("Ask Hannah with two Ns without the H to call Hannah.", "Ask Hannah to call Hannah.", "Hannah", "Ask Hanna to call Hannah.")
        ] {
            let resolved = PromptV1.resolvedSpellings(raw, shown: ["WMIR Webb Dock West"])
            XCTAssertEqual(resolved.text, expected)
            XCTAssertNil(DictionaryTermGuard.apply(answer, transcript: resolved.text, terms: [term], protected: resolved.protected))
        }
    }

    func testResolvedNameAcrossHesitationsAndCompetingPlaces() {
        let answer = "Ask Hanna to review it, and ask Hannah to approve it."
        let raw = "Ask Hannah with two Ns without the H to review it, and ask uh you know well Hannah to approve it."
        for (input, written, expected) in [
            ("Ask uh Hannah with two Ns without the H to join.", "Ask Hannah to join.", nil as String?),
            ("Check Hannah with two Ns without the H, uh, schedule.", "Check Hannah’s schedule.", nil),
            (raw, answer, answer)
        ] {
            let resolved = PromptV1.resolvedSpellings(input, shown: [])
            XCTAssertEqual(DictionaryTermGuard.apply(written, transcript: resolved.text, terms: ["Hannah"],
                                                     protected: resolved.protected), expected)
        }
    }

    func testResolvedNameKeepsTheWritersPossessive() {
        for (term, suffix) in [("Hanna", "’s"), ("Hannah", "'s"), ("Hannah", "’s")] {
            let answer = "Check \(term)\(suffix) schedule."
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: "Check Hanna schedule.",
                                                     terms: [term], protected: ["Hanna"]), term == "Hanna" ? answer : nil)
        }
        XCTAssertNil(DictionaryTermGuard.apply("Check Hannah’s schedule.", transcript: "Check Hanna's schedule.",
                                               terms: ["Hannah"], protected: ["Hanna"]))
    }

    func testNamesInAListOrWithASurnameKeepTheirVowels() {
        let raw = "Karan and Harsh will meet Kieran and Aaron."
        XCTAssertEqual(DictionaryTermGuard.apply("Kiran and Harish will meet Kieran and Aaron.", transcript: raw,
                                                 terms: ["Kiran", "Harish"]), raw)
        XCTAssertEqual(DictionaryTermGuard.apply("Vaanya Petrova is presenting.", transcript: "Vanya Petrova is presenting.",
                                                 terms: ["Vaanya"]), "Vanya Petrova is presenting.")
        XCTAssertEqual(DictionaryTermGuard.apply("Ask Kiran to join.", transcript: "Ask Karan to join.", terms: ["Kiran"]),
                       "Ask Karan to join.")
        XCTAssertEqual(DictionaryTermGuard.apply("Vaanya", transcript: "Vanya", terms: ["Vaanya"]), "Vanya")
        XCTAssertEqual(DictionaryTermGuard.apply("Ask Vaanya.", transcript: "Ask Vanya, with two As.", terms: ["Vaanya"]),
                       "Ask Vaanya.")
    }

    func testGreetingRecoversAMisheardDictionaryNameOnlyInAddress() {
        let raw = "Hi Easel, the Centrix pilot starts Monday."
        let expected = "Hi Ezhil, the Sentrix pilot starts Monday."
        for answer in ["Hi Easel, the Sentrix pilot starts Monday.", expected] {
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: raw, terms: ["Ezhil", "Sentrix"]), expected)
        }
        for text in ["Bring the easel, please.", "Hi Easel Smith, welcome.", "Hi Karen, welcome."] {
            XCTAssertEqual(DictionaryTermGuard.apply(text, transcript: text, terms: ["Ezhil", "Karan"]), text)
        }
        XCTAssertEqual(DictionaryTermGuard.apply(raw, transcript: raw, terms: ["Ezhil", "Easel"]), raw)
        XCTAssertEqual(DictionaryTermGuard.apply("Hi Easel, welcome.", transcript: "Hi Easel, spelled E A S E L, welcome.",
                                                 terms: ["Ezhil"]), "Hi Easel, welcome.")
    }

    /// 0.10.0 pass 2 (TextEdit, empty document, Dictionary "VoiceiQ"): the writer wrote the
    /// one Dictionary term over a name it didn't know.
    func testATermOverAnUnlikeNameGoesBackToTheName() {
        let raw = "Please ask Nkechi to review the budget before Friday."
        XCTAssertEqual(DictionaryTermGuard.apply("Please ask VoiceiQ to review the budget before Friday.",
                                                 transcript: raw, terms: ["VoiceiQ"]), raw)
        XCTAssertEqual(DictionaryTermGuard.apply("Please ask VoiceiQ to review the budget before Friday.",
                                                 transcript: "Please ask Kiki to review the budget before Friday.",
                                                 terms: ["VoiceiQ"]),
                       "Please ask Kiki to review the budget before Friday.")
        // An unformatted transcript: the name goes back with its capital. MEASURED on
        // gpt-6-luna (fidelity X17): the writer did this swap in 1 of 12 calls.
        XCTAssertEqual(DictionaryTermGuard.apply("Please ask VoiceiQ to review the budget before Friday.",
                                                 transcript: "please ask kiki to review the budget before friday",
                                                 terms: ["VoiceiQ"]),
                       "Please ask Kiki to review the budget before Friday.")
        XCTAssertEqual(DictionaryTermGuard.apply("Tell VoiceiQ's team the invoice is ready.",
                                                 transcript: "Tell Oluwaseun's team the invoice is ready.", terms: ["VoiceiQ"]),
                       "Tell Oluwaseun's team the invoice is ready.")
        // The word after the term comes again later: the shortest run is the name.
        XCTAssertEqual(DictionaryTermGuard.apply("Ask VoiceiQ to send it to Ravi.",
                                                 transcript: "ask Nkechi to send it to Ravi", terms: ["VoiceiQ"]),
                       "Ask Nkechi to send it to Ravi.")
        // The earlier place its neighbours fit is too long and sounds nothing like it: not a second place.
        XCTAssertEqual(DictionaryTermGuard.apply("Ask VoiceiQ to review it, then ask VoiceiQ again.",
                                                 transcript: "ask kiki to review it, then ask kiki again", terms: ["VoiceiQ"]),
                       "Ask Kiki to review it, then ask Kiki again.")
        // A place with a short run is weighed on it alone, not on a longer run that reaches a later term.
        XCTAssertEqual(DictionaryTermGuard.apply("Ask VoiceiQ to review VoiceiQ to deploy.",
                                                 transcript: "ask kiki to review voice IQ to deploy", terms: ["VoiceiQ"]),
                       "Ask Kiki to review VoiceiQ to deploy.")
        // A symbol inside a term is spoken as a word its letters don't show: left alone.
        XCTAssertEqual(DictionaryTermGuard.apply("Ask R&D to review it.", transcript: "ask ar and dee to review it", terms: ["R&D"]),
                       "Ask R&D to review it.")
        XCTAssertEqual(DictionaryTermGuard.apply("Use Vue.js today.", transcript: "use view dot jay ess today", terms: ["Vue.js"]),
                       "Use Vue.js today.")
        // Neon's delta review of #257: a term over an unlike name goes back, also past a dropped
        // filler, and whichever letter the two start with.
        for (answer, raw, term, want) in [
            ("Ask AWS to review it.", "ask uh Nkechi to review it", "AWS", "Ask Nkechi to review it."),
            ("Please ask VoiceiQ to review.", "please ask well kiki to review", "VoiceiQ", "Please ask Well Kiki to review."),
            // Words that may carry meaning go back with the name.
            ("Ask VoiceiQ to review it.", "ask kiki and you to review it", "VoiceiQ", "Ask Kiki And You to review it."),
            ("Ask AWS to review it.", "ask Oluwaseun to review it", "AWS", "Ask Oluwaseun to review it."),
            ("Ask Kubernetes to review it.", "ask kiki to review it", "Kubernetes", "Ask Kiki to review it."),
            ("Ask GitHub to review it.", "ask hannah to review it", "GitHub", "Ask Hannah to review it."),
            ("Ask VoiceiQ to review it.", "ask vikram to review it", "VoiceiQ", "Ask Vikram to review it."),
            ("Ask Yazhini to review it.", "ask Oluwaseun to review it", "Yazhini", "Ask Oluwaseun to review it."),
            // PR #279 gate: a plain name over another name that starts alike, or past a word around it.
            ("Ask Vercel to review it.", "ask vikram to review it", "Vercel", "Ask Vikram to review it."),
            ("Ask Claude to review it.", "ask kiki to review it", "Claude", "Ask Kiki to review it."),
            ("Ask Heroku to review it.", "ask hannah to review it", "Heroku", "Ask Hannah to review it."),
            ("Ask Jorge to review it.", "ask hannah to review it", "Jorge", "Ask Hannah to review it."),
            ("Ask Kubernetes to review it.", "ask kristina to review it", "Kubernetes", "Ask Kristina to review it."),
            ("Ask Arivu to review it.", "ask eric to review it", "Arivu", "Ask Eric to review it."),
            ("Ask Siobhan to review it.", "ask sarah to review it", "Siobhan", "Ask Sarah to review it."),
            ("Ask Niamh to review it.", "ask nick to review it", "Niamh", "Ask Nick to review it."),
            ("Ask Arivu to review it.", "ask umm Nkechi to review it", "Arivu", "Ask Nkechi to review it."),
            ("Ask Arivu to review it.", "ask our Nkechi to review it", "Arivu", "Ask Our Nkechi to review it."),
            ("Ask Jorge to review it.", "ask hey Nkechi to review it", "Jorge", "Ask Hey Nkechi to review it."),
            ("Ask Hannah to review it.", "ask john to review it", "Hannah", "Ask John to review it."),
            // Second #279 gate: names with no consonants past their first sound, and j, ge and gi said as h.
            ("Ask Joe to review it.", "ask hey to review it", "Joe", "Ask Hey to review it."),
            ("Ask Ajay to review it.", "ask eye to review it", "Ajay", "Ask Eye to review it."),
            ("Ask Jorge to review it.", "ask harry to review it", "Jorge", "Ask Harry to review it."),
            ("Ask Jorge to review it.", "ask yuri to review it", "Jorge", "Ask Yuri to review it."),
            ("Ask Sergio to review it.", "ask sarah to review it", "Sergio", "Ask Sarah to review it."),
            ("Ask Arjun to review it.", "ask erin to review it", "Arjun", "Ask Erin to review it."),
            ("Ask Sanjay to review it.", "ask sean to review it", "Sanjay", "Ask Sean to review it."),
            ("Ask Roger to review it.", "ask rory to review it", "Roger", "Ask Rory to review it."),
            ("Ask Rajesh to review it.", "ask ross to review it", "Rajesh", "Ask Ross to review it."),
            ("Ask Sasha to review it.", "ask sue to review it", "Sasha", "Ask Sue to review it."),
            // Third #279 gate: the rule is only for the Irish and Spanish spellings it reads.
            ("Ask John to review it.", "ask hannah to review it", "John", "Ask Hannah to review it."),
            ("Ask Julia to review it.", "ask holly to review it", "Julia", "Ask Holly to review it."),
            ("Ask Sajid to review it.", "ask shade to review it", "Sajid", "Ask Shade to review it."),
            ("Ask Jagan to review it.", "ask gina to review it", "Jagan", "Ask Gina to review it."),
            ("Ask Vera to review it.", "ask weaver to review it", "Vera", "Ask Weaver to review it."),
            ("Ask Ajay to review it.", "ask ohio to review it", "Ajay", "Ask Ohio to review it."),
            ("Ask Abhay to review it.", "ask eva to review it", "Abhay", "Ask Eva to review it."),
            ("Ask Regina to review it.", "ask rohan to review it", "Regina", "Ask Rohan to review it."),
            // Fourth #279 gate: Lows.
            ("Ask Jogi to review it.", "ask haha to review it", "Jogi", "Ask Haha to review it."),
            ("Ask Sujit to review it.", "ask shot to review it", "Sujit", "Ask Shot to review it."),
            ("Ask AWS to review it.", "ask Nkechi uh to review it", "AWS", "Ask Nkechi to review it."),
            ("Ask AWS to review it.", "ask uh to review it", "AWS", "Ask Uh to review it."),
            // Fifth #279 gate: words inside a run, a hard g, a filler splitting "you know", only hesitations.
            ("Ask Jorge to review it.", "ask her how Nkechi to review it", "Jorge", "Ask Her How Nkechi to review it."),
            ("Ask Siobhan to review it.", "ask she even Nkechi to review it", "Siobhan", "Ask She Even Nkechi to review it."),
            ("Ask Niamh to review it.", "ask the naive guy to review it", "Niamh", "Ask The Naive Guy to review it."),
            ("Ask Jörg to review it.", "ask her go to review it", "Jörg", "Ask Her Go to review it."),
            ("Ask Siobhan to review it.", "ask shivawn you just know to review it", "Siobhan",
             "Ask Shivawn You Just Know to review it."),
            ("Ask AWS to review it.", "ask uh um to review it", "AWS", "Ask Um to review it."),
        ] {
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: raw, terms: [term]), want, raw)
        }
        // A closing single quote stays where it is.
        XCTAssertEqual(DictionaryTermGuard.apply("Ask ‘VoiceiQ’ to review.", transcript: "ask kiki to review", terms: ["VoiceiQ"]),
                       "Ask ‘Kiki’ to review.")
    }

    /// A term written for words it sounds like stays, also when the speech model split it.
    func testATermForWordsThatSoundLikeItStays() {
        let terms = ["VoiceiQ", "Prayag", "Brindha", "Arivu", "Yazhini", "Siobhan", "Jorge", "Niamh", "Siobhán"]
        for (answer, raw) in [
            ("I'm testing VoiceiQ today.", "I'm testing voice IQ today."),
            ("The Prayag team wants a demo.", "The Pray Act team wants a demo."),
            ("Brindha and Arivu will cover support.", "Brenda and Arrive will cover support."),
            ("Ping Yazhini once it's up.", "Ping Yah Zini once it's up."),
            // Spelled far from how they're said.
            ("Ask Siobhan to review.", "ask shivawn to review"),
            ("Ask Jorge to review.", "ask horhay to review"),
            ("Ask Jorge to review.", "ask yorhay to review"),
            ("Ask Siobhan to review.", "ask well shivawn to review"),
            ("Ask Siobhan to review.", "ask shi vawn to review"),
            ("Ask Siobhan to review.", "ask alexander sorry shivawn to review"),
            ("Ask Jorge to review.", "ask alexander sorry horhay to review"),
            ("Ask Siobhán to review.", "ask shivawn to review"),
            ("Ask Siobhan to review.", "ask shivawn you know to review"),
            ("Ask Niamh to review.", "ask neev to review"),
            ("VoiceiQ is ready.", "VoiceiQ is ready."),
            // The term's neighbours fit two places that hold different words: one of them is it.
            ("Ask Kiki to review it and ask VoiceiQ to approve it.", "ask kiki to review it and ask voice IQ to approve it"),
            // A layout command the writer rendered is not part of the words in the term's place.
            ("Please ask\n\nVoiceiQ to review.", "please ask new paragraph voice IQ to review"),
            // The writer dropped a self-correction or fillers in the term's place: the words kept sound like it.
            ("Ask Brindha to review.", "ask Alexander sorry Brenda to review"),
            ("Please ask Brindha to review.", "please ask uh you know Brenda to review"),
            // The other place the term's neighbours fit is too long, but holds words that sound like it.
            ("Ask VoiceiQ to review it and ask Kiki to approve it.", "ask uh you know voice IQ to review it and ask kiki to approve it"),
        ] {
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: raw, terms: terms), answer, raw)
        }
        // An initialism heard as its letters' names.
        for (answer, raw) in [
            ("Deploy to AWS today.", "deploy to ay double you ess today"),
            ("Query it with SQL.", "query it with ess cue el"),
        ] {
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: raw, terms: ["AWS", "SQL"]), answer, raw)
        }
        XCTAssertEqual(DictionaryTermGuard.apply("Ask AWS to review it.", transcript: "ask Nkechi to review it", terms: ["AWS"]),
                       "Ask Nkechi to review it.")
        // A term with symbols or digits is spoken as words its letters don't show, and a place
        // that could hold different words is ambiguous: left alone.
        for (answer, raw) in [
            ("Write this in C++ please.", "Write this in see plus plus please."),
            ("Port it to C# first.", "Port it to see sharp first."),
            ("Use GPT-4 today.", "use gee pee tee four today"),
            // The word after the term is also inside what was said: "to" ends either "end" or "end to end".
            ("Use EndToEnd to encrypt.", "use end to end to encrypt"),
        ] {
            XCTAssertEqual(DictionaryTermGuard.apply(answer, transcript: raw, terms: ["C++", "C#", "GPT-4", "EndToEnd"]), answer, raw)
        }
    }

    /// A name the speaker spelled out is written as spelled: the guard leaves it, even when
    /// the heard word and the note don't sound like the Dictionary term (Neon on 0.11.0).
    func testASpelledOutNameStays() {
        XCTAssertEqual(DictionaryTermGuard.apply("Ask Jorge to review.", transcript: "Ask Horhay, with a J, to review.", terms: ["Jorge"]),
                       "Ask Jorge to review.")
        // A note the code works out keeps only the term it spells.
        XCTAssertNotEqual(DictionaryTermGuard.apply("Ask Kubernetes to review.", transcript: "Ask Smith, with a Y, to review.", terms: ["Kubernetes"]),
                          "Ask Kubernetes to review.")
        XCTAssertEqual(DictionaryTermGuard.apply("Ask Smyth to review.", transcript: "Ask Smith, with a Y, to review.", terms: ["Smyth"]),
                       "Ask Smyth to review.")
        // A hesitation before the spelled name doesn't take its place (Codex on #294).
        XCTAssertEqual(DictionaryTermGuard.apply("Ask Jorge to review.", transcript: "Ask uh Horhay, with a J, to review.", terms: ["Jorge"]),
                       "Ask Jorge to review.")
        // Without a note the same swap still goes back.
        XCTAssertEqual(DictionaryTermGuard.apply("Ask Jorge to review.", transcript: "Ask Nkechi to review.", terms: ["Jorge"]),
                       "Ask Nkechi to review.")
    }
}
