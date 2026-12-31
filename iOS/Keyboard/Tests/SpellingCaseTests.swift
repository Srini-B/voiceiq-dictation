import UIKit
import XCTest

/// Words the typing model spells with capitals inside them (ChatGPT, iPhone) keep that
/// spelling at a sentence's start, where the keyboard's own capital would otherwise give
/// "Chatgpt" and "IPhone". Typed and swiped through the real keys, model and dictionary.
@MainActor
final class SpellingCaseTests: XCTestCase {
    func testShiftAfterInlineAbbreviations() throws {
        for before in ["Try e.g.", "That is, i.e.", "Try (E.g.", "Pick fruit—e.g.", "Try–i.e.", "Use {i.e."] {
            let field = Field(text: before)
            let keys = try engine(field)
            tap(.space, keys)
            tap(.character("a"), keys)
            XCTAssertEqual(field.text, before + " a")
        }

        let field = Field(text: "Try e.g. ")
        let keys = try engine(field)
        tap(.shift, keys)
        keys.refreshAutoCapitalization()
        tap(.character("a"), keys)
        tap(.character("b"), keys)
        XCTAssertEqual(field.text, "Try e.g. Ab")

        for before in ["Done. ", "Ready? ", "Go! ", "Try e.g.\n", "See page.g. ", "He said “e.g.” "] {
            let sentence = Field(text: before)
            let typing = try engine(sentence)
            tap(.character("a"), typing)
            XCTAssertEqual(sentence.text, before + "A")
        }
    }

    func testAbbreviationExceptionOnlyAppliesToEnglishSentenceMode() {
        let before = "e.g. "
        XCTAssertFalse(AutoCapitalization.shouldCapitalize(mode: .sentences, before: before, hasText: true))
        XCTAssertTrue(AutoCapitalization.shouldCapitalize(mode: .words, before: before, hasText: true))
        XCTAssertTrue(AutoCapitalization.shouldCapitalize(mode: .allCharacters, before: before, hasText: true))
        XCTAssertFalse(AutoCapitalization.shouldCapitalize(mode: .none, before: before, hasText: true))
        XCTAssertTrue(AutoCapitalization.shouldCapitalize(mode: .sentences, before: before, hasText: true, language: .greek))
    }

    func testSpellingsWithInnerCapitalsSurviveASentenceStart() throws {
        for (before, typed, want) in [
            ("", "chatgpt", "ChatGPT"), ("", "iphone", "iPhone"), ("", "hello", "Hello"),
            ("I said ", "chatgpt", "ChatGPT"), ("I said ", "iphone", "iPhone"), ("I said ", "hello", "hello"),
        ] {
            let field = Field(text: before)
            let keys = try engine(field)
            for letter in typed { tap(.character(String(letter)), keys) }
            tap(.space, keys)
            XCTAssertEqual(field.text, before + want + " ", "typed \(typed) after \"\(before)\"")
        }

        // A spelling that is only a capital ("Airbnb"), typed after the sentence's own capital,
        // is already right: space has nothing to replace.
        let airbnb = Field()
        let typing = try engine(airbnb)
        for letter in "airbnb" { tap(.character(String(letter)), typing) }
        XCTAssertFalse(typing.suggestions.contains { if case .primary(autoReplace: true) = $0.kind { true } else { false } },
                       "\(typing.suggestions.map(\.displayText))")
        tap(.space, typing)
        XCTAssertEqual(airbnb.text, "Airbnb ")

        for (word, want) in [("chatgpt", "ChatGPT"), ("iphone", "iPhone")] {
            XCTAssertEqual(try swiped(word, into: Field()), want, "swiped \(word)")
        }
    }

    /// Your own words: a word learned in lowercase ("chatgpt") still swipes as the model spells it,
    /// and a Contacts or Dictionary spelling of the same letters wins over the model's.
    func testYourOwnWordsAndTheModelsSpellings() throws {
        // Space never replaces a learned word, so this is the swipe.
        let learned = Field(text: "I said ")
        let keys = try engine(learned) { $0.learn("chatgpt") }
        XCTAssertEqual(try swiped("chatgpt", into: learned, keys: keys), "I said ChatGPT")

        // A contact, as UILexicon gives it (not the Dictionary, which space handles first).
        let contact = Field(text: "I said ")
        let typing = try engine(contact)
        typing.autocorrect.loadLexiconEntries([(userInput: "Fitzgerald", documentText: "Fitzgerald")])
        for letter in "fitzgerald" { tap(.character(String(letter)), typing) }
        tap(.space, typing)
        XCTAssertEqual(contact.text, "I said Fitzgerald ")
        let swipe = Field(text: "I said ")
        let swiping = try engine(swipe)
        swiping.autocorrect.loadLexiconEntries([(userInput: "Fitzgerald", documentText: "Fitzgerald")])
        XCTAssertEqual(try swiped("fitzgerald", into: swipe, keys: swiping), "I said Fitzgerald")
    }

    /// With Auto-capitalization off, Shift gives one capital and the model adds none.
    func testAutoCapitalizationOffAddsNoSpellingCapitals() throws {
        let keys = try engine(Field(text: "I said "))
        keys.autoCapitalizes = false
        // How the strip spells a model word before casing it like what you typed: no model
        // spelling and no name's capital with the setting off, both with it on.
        XCTAssertEqual(keys.autocorrect.stripSpelling(of: "chatgpt"), "chatgpt")
        XCTAssertEqual(keys.autocorrect.stripSpelling(of: "mary"), "mary")
        keys.autoCapitalizes = true
        XCTAssertEqual(keys.autocorrect.stripSpelling(of: "chatgpt"), "ChatGPT")
        XCTAssertEqual(keys.autocorrect.stripSpelling(of: "mary"), "Mary")

        let swipe = Field(text: "I said ")
        let swiping = try engine(swipe)
        swiping.autoCapitalizes = false
        tap(.shift, swiping)
        XCTAssertEqual(try swiped("iphone", into: swipe, keys: swiping), "I said Iphone")
    }

    /// Return corrects only a word typed on the keys (`0013-voiceiq-return-typed-words.patch`):
    /// a dictation's last word stays as dictated, even one space would fix ("dont").
    func testReturnLeavesADictationsLastWord() throws {
        for dictated in ["Thanks Saran", "I dont"] {
            let field = Field()
            let keys = try engine(field)
            // A dictation goes in, reported to the keys as `FullKeyboardView.didInsertDictation` does.
            field.insertText(dictated)
            keys.forgetTextAroundKeys()
            keys.textDidChange()
            tap(.returnKey, keys)
            XCTAssertEqual(field.text, dictated + "\n", "dictated \(dictated)")
        }

        // Only the last letter retyped on the keys: the word is still mostly dictated.
        let retyped = Field()
        let retyping = try engine(retyped)
        retyped.insertText("I dont")
        retyping.forgetTextAroundKeys()
        retyping.textDidChange()
        tap(.delete, retyping)
        tap(.character("t"), retyping)
        tap(.returnKey, retyping)
        XCTAssertEqual(retyped.text, "I dont\n", "dictated, last letter retyped")

        // Nor the word before a typed one: "Well" dictated, "see" typed, then return. Space
        // still revises it as Hex does, which shows the revision is there to skip.
        for (end, want) in [(KeyKind.returnKey, "Well see\n"), (.space, "We'll see ")] {
            let pair = Field()
            let pairing = try engine(pair)
            pair.insertText("Well")
            pairing.forgetTextAroundKeys()
            pairing.textDidChange()
            tap(.space, pairing)
            for letter in "see" { tap(.character(String(letter)), pairing) }
            tap(end, pairing)
            XCTAssertEqual(pair.text, want, "dictated Well, typed see, \(end)")
        }
        // Typed whole, both words are still revised at return.
        let both = Field()
        let typing = try engine(both)
        for letter in "well" { tap(.character(String(letter)), typing) }
        tap(.space, typing)
        for letter in "see" { tap(.character(String(letter)), typing) }
        tap(.returnKey, typing)
        XCTAssertEqual(both.text, "We'll see\n", "typed well see, return")

        let typed = Field(text: "I said ")
        let keys = try engine(typed)
        for letter in "dont" { tap(.character(String(letter)), keys) }
        tap(.returnKey, keys)
        XCTAssertEqual(typed.text, "I said don't\n")
    }

    /// Hex's previous-word repair (`RetroactiveWordRepair`) and a dictated word. Return never
    /// repairs it, even after the host echoes the space, which since Hex `b9e7c48c` keeps the
    /// finished word (`0013-voiceiq-return-typed-words.patch`). Space may, as in Hex, because
    /// the change is shown in the strip's revert and one backspace puts the dictated word back.
    func testPreviousWordRepairOfADictatedWord() throws {
        let echoed = Field()
        let echoing = try engine(echoed)
        echoed.insertText("Well")
        echoing.forgetTextAroundKeys()
        echoing.textDidChange()
        tap(.space, echoing)
        echoing.textDidChange()
        for letter in "see" { tap(.character(String(letter)), echoing) }
        tap(.returnKey, echoing)
        XCTAssertEqual(echoed.text, "Well see\n", "return after the host echoed the space")

        let field = Field()
        let keys = try engine(field)
        field.insertText("Well")
        keys.forgetTextAroundKeys()
        keys.textDidChange()
        tap(.space, keys)
        for letter in "see" { tap(.character(String(letter)), keys) }
        tap(.space, keys)
        XCTAssertEqual(field.text, "We'll see ", "space repairs it as in Hex")
        let revert = try XCTUnwrap(keys.suggestions.first, "the strip shows the repair")
        XCTAssertEqual(revert.kind, .revert)
        XCTAssertEqual(revert.replacement, "Well see")
        tap(.delete, keys)
        XCTAssertEqual(field.text, "Well see ", "one backspace puts the dictated word back")
    }

    func testNearMissDoesNotDisplaceTheSecondPrefixCompletion() throws {
        final class NoDictionary: TextChecking {
            func isWordValid(_ word: String) -> Bool { false }
            func guesses(for word: String) -> [String] { [] }
            func completions(for prefix: String) -> [String] { [] }
        }
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        let ac = AutocorrectEngine(checker: NoDictionary(), learnedWords: LearnedWordsStore(defaults: nil))
        ac.contextModel = model
        ac.preparedSuggestions = .init(
            decision: .init(replacement: nil, readings: [], literalCost: 20, nearMisses: [.init(text: "gel", cost: 21)]),
            partnerDecision: nil, completions: ["help", "hello"]
        )
        let strip = ac.suggestions(beforeInput: "hel", field: .text, autocorrectionType: .default, predictionModel: model)
        XCTAssertEqual(strip.map(\.replacement), ["hel", "help", "hello"])
    }

    func testSpaceKeepsAnAmbiguousPrefixButCorrectsATypo() throws {
        for (typed, expected) in [("hel", "Hel "), ("teh", "The ")] {
            let field = Field()
            let keys = try engine(field)
            for letter in typed { tap(.character(String(letter)), keys) }
            if typed == "hel" {
                XCTAssertFalse(keys.suggestions.contains { $0.replacement.lowercased() == "gel" })
                XCTAssertFalse(keys.suggestions.contains { $0.kind == .primary(autoReplace: true) })
            }
            tap(.space, keys)
            XCTAssertEqual(field.text, expected)
        }
    }

    /// The space bar's space is in the field as soon as it is tapped, wherever the cursor is
    /// (cyron, 0.9.0: between words it showed only once the next word was typed). Mid-text
    /// space used to be held when a space already followed the cursor.
    func testSpaceGoesInAtOnceAnywhereInTheText() throws {
        // (text, cursor, text right after one space). "in|to" splits into two words, so
        // autocorrect has nothing to change.
        for (text, cursor, want) in [
            ("go into it", 0, " go into it"), ("go into it", 5, "go in to it"), ("go into it", 7, "go into  it"),
            ("go into it", 10, "go into it "),
        ] {
            let field = Field(text: text, cursor: cursor)
            let keys = try engine(field)
            tap(.space, keys)
            XCTAssertEqual(field.text, want, "space at \(cursor) in \"\(text)\"")
            XCTAssertEqual(field.documentContextBeforeInput?.last, " ", "cursor after the space, at \(cursor)")
        }

        // Typed on the keys between two words: the space shows at once, and the next word then
        // sits between single spaces.
        let typed = Field(text: "see you", cursor: 3)
        let typing = try engine(typed)
        for letter in "n" { tap(.character(String(letter)), typing) }
        tap(.space, typing)
        XCTAssertEqual(typed.text, "seen  you", "space after a word typed mid-text")
        for letter in "it" { tap(.character(String(letter)), typing) }
        XCTAssertEqual(typed.text, "seen it you")

        // A held space, after a word picked from the strip mid-text, goes in when space is tapped.
        let picked = Field(text: "I sen you", cursor: 5)
        let picking = try engine(picked)
        picking.acceptSuggestion(KeyboardSuggestion(displayText: "seen", replacement: "seen", kind: .secondary))
        XCTAssertEqual(picked.text, "I seen you", "the pick's own space is held")
        tap(.space, picking)
        XCTAssertEqual(picked.text, "I seen  you", "space after a held space")
        for letter in "it" { tap(.character(String(letter)), picking) }
        XCTAssertEqual(picked.text, "I seen it you")

        // That space is a typed one from then on: a second space types another, ". " when
        // quick, and a mark keeps it, as after a space tapped at the end of the text.
        for (second, quick, want) in [
            (KeyKind.space, true, "I seen.  you"), (.space, false, "I seen   you"), (.character(","), false, "I seen , you"),
        ] {
            let field = Field(text: "I sen you", cursor: 5)
            let keys = try engine(field)
            var now: TimeInterval = 100
            keys.clock = { now }
            keys.acceptSuggestion(KeyboardSuggestion(displayText: "seen", replacement: "seen", kind: .secondary))
            tap(.space, keys)
            now += quick ? 0.1 : 5
            if case .character = second, keys.layout.key(second) == nil { tap(.layerSwitch(.numbers), keys) }
            tap(second, keys)
            XCTAssertEqual(field.text, want, "pick, space, then \(second) \(quick ? "quickly" : "slowly")")
        }

        // Right before a closing mark, the other place a space used to be held.
        let mark = Field(text: "go into, it", cursor: 7)
        tap(.space, try engine(mark))
        XCTAssertEqual(mark.text, "go into , it", "space before a comma")

        // After a dictation, reported to the keys as `FullKeyboardView.didInsertDictation`
        // does, with the cursor then moved into it by the user.
        for (back, want) in [(0, "see you tomorrow "), (9, "see you  tomorrow"), (6, "see you to morrow"), (16, " see you tomorrow")] {
            let field = Field()
            let keys = try engine(field)
            field.insertText("see you tomorrow")
            keys.forgetTextAroundKeys()
            keys.textDidChange()
            field.adjustTextPosition(byCharacterOffset: -back)
            keys.textDidChange()
            tap(.space, keys)
            XCTAssertEqual(field.text, want, "space \(back) back from a dictation's end")
        }
    }

    /// Backspace-retype undo on a field's first word, where a real iPhone reports nil before the
    /// cursor once the field is empty (`0014-voiceiq-retype-undo-and-double-letters.patch`):
    /// "teh" corrected to "The", erased, typed again, stays as typed.
    func testRetypeUndoOnAnEmptyFieldsFirstWord() throws {
        let field = Field(nilBeforeWhenEmpty: true)
        let keys = try engine(field)
        for letter in "teh" { tap(.character(String(letter)), keys) }
        tap(.space, keys)
        XCTAssertEqual(field.text.lowercased(), "the ", "autocorrected first")
        for _ in 0..<4 { tap(.delete, keys) }
        XCTAssertEqual(field.text, "")
        XCTAssertNil(field.documentContextBeforeInput)
        for letter in "teh" { tap(.character(String(letter)), keys) }
        tap(.space, keys)
        XCTAssertEqual(field.text.lowercased(), "teh ", "retyped after erasing the correction")
    }

    /// Backspace-retype undo survives a slip: a wrong letter typed after erasing the correction
    /// and deleted again, with the host's echo after each (`textDidChange`), still leaves the
    /// retype to come (`0014-voiceiq-retype-undo-and-double-letters.patch`).
    func testRetypeUndoSurvivesASlipBeforeTheRetype() throws {
        let field = Field()
        let keys = try engine(field)
        for letter in "teh" { tap(.character(String(letter)), keys) }
        tap(.space, keys)
        XCTAssertEqual(field.text.lowercased(), "the ", "autocorrected first")
        for _ in 0..<4 { tap(.delete, keys) }
        XCTAssertEqual(field.text, "")
        tap(.character("x"), keys)
        keys.textDidChange()
        XCTAssertEqual(field.text.lowercased(), "x")
        tap(.delete, keys)
        keys.textDidChange()
        XCTAssertEqual(field.text, "")
        for letter in "teh" { tap(.character(String(letter)), keys) }
        tap(.space, keys)
        XCTAssertEqual(field.text.lowercased(), "teh ", "retyped after a slip")
    }

    /// Space learns a retype after its correction, as Return does
    /// (`0024-voiceiq-hex-review-fixes.patch`, `0017`): "tej" erased and "teh" typed, which
    /// autocorrect then makes "the", teaches no fix from "tej" to "teh".
    func testARetypeAutocorrectFixedTeachesNoFix() throws {
        let field = Field(text: "I said ")
        let keys = try engine(field)
        let suite = "spelling-case-\(UUID().uuidString)"
        suites.append(suite)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let journal = TypingJournal(directory: folder, settings: TypingJournalSettings(defaults: UserDefaults(suiteName: suite)), saveInterval: 0)
        keys.journal = journal
        XCTAssertNotNil(keys.learning, "the test field learns")
        for letter in "tej" { tap(.character(String(letter)), keys) }
        for _ in 0..<3 { tap(.delete, keys) }
        for letter in "teh" { tap(.character(String(letter)), keys) }
        tap(.space, keys)
        XCTAssertEqual(field.text, "I said the ")
        let retyped = journal.current.corrections.filter { $0.kind == .retyped }
        XCTAssertEqual(retyped.map { "\($0.typed)>\($0.final)" }, [])
    }

    /// A quoted word is corrected inside its quotes, at space and from the strip
    /// (`0020-voiceiq-quoted-word-range.patch`): since Hex `ce5b6349` the word read before the
    /// cursor leaves out the closing quote, and replacing it deleted the quote and a letter
    /// ("'tthe "). Without a closing quote it is the plain case. Delete then offers the revert
    /// as for an unquoted word ("I said teh"), and it puts the word back inside the quotes.
    func testAQuotedWordIsCorrectedInsideItsQuotes() throws {
        for (text, spaced, deleted, reverted) in [
            ("I said teh", "I said the ", "I said the", "I said teh"),
            ("I said 'teh'", "I said 'the' ", "I said 'the'", "I said 'teh'"),
            ("I said 'teh", "I said 'the ", "I said 'the", "I said 'teh"),
        ] {
            let field = Field(text: text)
            field.smartQuotesType = .no
            let keys = try engine(field)
            tap(.space, keys)
            XCTAssertEqual(field.text, spaced, "space after \(text)")
            tap(.delete, keys)
            XCTAssertEqual(field.text, deleted, "delete after \(text)")
            let revert = try XCTUnwrap(keys.suggestions.first, "the strip offers the revert after \(text)")
            XCTAssertEqual(revert.kind, .revert, "after \(text)")
            XCTAssertEqual(revert.replacement, "teh", "after \(text)")
            keys.acceptSuggestion(revert)
            XCTAssertEqual(field.text, reverted, "reverted after \(text)")
        }

        let picked = Field(text: "I said 'teh'")
        picked.smartQuotesType = .no
        let picking = try engine(picked)
        picking.acceptSuggestion(KeyboardSuggestion(displayText: "the", replacement: "the", kind: .secondary))
        XCTAssertEqual(picked.text, "I said 'the' ", "picked from the strip")
    }

    /// Backspace-retype undo of a quoted word (`0020-voiceiq-quoted-word-range.patch`): the
    /// correction erased with its closing quote and typed again as it was, quote included,
    /// stays as typed, as an unquoted word does. Without a closing quote it is the plain case.
    func testRetypeUndoKeepsAQuotedWord() throws {
        for (text, spaced, deletes, retype, want) in [
            ("I said teh", "I said the ", 4, "teh", "I said teh "),
            ("I said 'teh'", "I said 'the' ", 5, "teh'", "I said 'teh' "),
            ("I said 'teh", "I said 'the ", 4, "teh", "I said 'teh "),
        ] {
            let field = Field(text: text)
            field.smartQuotesType = .no
            let keys = try engine(field)
            tap(.space, keys)
            XCTAssertEqual(field.text, spaced, "space after \(text)")
            for _ in 0..<deletes { tap(.delete, keys) }
            XCTAssertEqual(field.text, String(spaced.dropLast(deletes)), "erased after \(text)")
            for letter in retype {
                let kind = KeyKind.character(String(letter))
                if keys.layout.key(kind) == nil { tap(.layerSwitch(.numbers), keys) }
                tap(kind, keys)
            }
            tap(.space, keys)
            XCTAssertEqual(field.text, want, "erased and retyped after \(text)")
        }
    }

    func testQuoteTapAfterSpaceClosesOnlyAnOpenQuote() throws {
        for (before, after, mark) in [
            ("She said \"hello ", "", "”"),
            ("She said “hello ", " then", "”"),
            ("She said “hello ", ".", "”"),
            ("She said “hello ", ", then", "”"),
            ("She said “hello ", ")", "”"),
            ("She said “he said “hello ", "”", "”"),
            ("He wrote ‘she said “hello ", "’", "”"),
            ("She said “hello (“ ", "", "”"),
            ("She said “hello ”, then ", "", "“"),
            ("She said “hello ”. ", "", "“"),
            ("She said “hello ", "there", "“"),
            ("She said “hello” then ", "", "“"),
            ("It is 5\" tall ", "", "“"),
        ] {
            let field = Field(text: before + after, cursor: before.count)
            field.smartQuotesType = .yes
            let keys = try engine(field)
            tap(.layerSwitch(.numbers), keys)
            tap(.character("\""), keys)
            XCTAssertEqual(field.text, before + mark + after)
        }
        XCTAssertFalse(SmartPunctuation.closesOpenDoubleQuote(in: "She said \"hello \""))
        XCTAssertTrue(SmartPunctuation.closesOpenDoubleQuote(in: "She said \"hello \"there\" "))
    }

    func testNestedQuoteAfterBracketOrNewlineStaysOpen() {
        for boundary in ["(", "[", "{", "\n"] {
            for tail in ["", " ", "...no"] {
                let text = "She said \"hello\(boundary)\"\(tail)"
                XCTAssertTrue(SmartPunctuation.closesOpenDoubleQuote(in: text), text.debugDescription)
                XCTAssertTrue(SmartPunctuation.closesOpenDoubleQuote(in: text + "hi\""), "outer quote still open")
            }
        }
    }

    /// A `"` typed right after a slid word goes against it only when it closes an open quote
    /// (`0027-voiceiq-closing-quote-after-space.patch`). In `"hello " then`, the quote after
    /// "hello " closes the first, so the next quote opens and gets its space; Hex read the one
    /// after the space as opening and put the new quote against the word.
    func testAQuoteAfterASlidWordOpensOnceTheEarlierQuoteClosed() throws {
        for (before, want) in [("\"hello \" then ", "\"hello \" then there \""), ("I said \"", "I said \"there\"")] {
            let field = Field(text: before)
            field.smartQuotesType = .no
            let keys = try engine(field)
            _ = try swiped("there", into: field, keys: keys)
            XCTAssertEqual(field.text, before + "there", "slid after \(before)")
            tap(.layerSwitch(.numbers), keys)
            tap(.character("\""), keys)
            XCTAssertEqual(field.text, want, "quote after \(before)there")
        }
    }

    /// Delete with a word selected removes the selection, not the character before the cursor
    /// (`0021-voiceiq-selection-delete-shadow.patch`): Space right after must read the text
    /// as the host has it ("I said teh "), not as if a letter went ("I said teh", giving
    /// "I said tthe ").
    func testDeletingASelectionLeavesTheWordBeforeIt() throws {
        let field = Field(text: "I said teh dog", cursor: 11)
        field.selected = 3
        let keys = try engine(field)
        keys.textDidChange()
        tap(.delete, keys)
        XCTAssertEqual(field.text, "I said teh ", "delete takes the selection")
        tap(.space, keys)
        XCTAssertTrue(field.text.hasPrefix("I said teh "), "space leaves the word before as it is: \(field.text)")
    }

    /// Adaptive touch is always on (`0011-voiceiq-adaptive-touch-on.patch`): with Learn how I
    /// type off, a switch left off in the App Group, and without Full Access, where Hex since
    /// `35d68e7f` turns it off.
    /// Adaptive touch and learning have no off switch (cyron's rule): a switch stored off by an
    /// older build is not read (`0011`, `0025`). Shift key targets and Smart context follow
    /// Hex's defaults, on, which VoiceiQ has no switch to change.
    func testAdaptiveTouchAndLearningStayOnWhateverIsStored() throws {
        let suite = "adaptive-touch-\(UUID().uuidString)"
        suites.append(suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(false, forKey: "experiments.typingJournal")
        defaults.set(false, forKey: "experiments.adaptiveTouch")
        let settings = AdaptiveTouchSettings(defaults: defaults)
        XCTAssertTrue(settings.isEnabled)
        XCTAssertTrue(settings.isEnabled(fullAccess: true))
        XCTAssertTrue(settings.isEnabled(fullAccess: false), "on without Full Access, in memory")
        XCTAssertTrue(TypingJournalSettings(defaults: defaults).isEnabled, "learning")
        XCTAssertTrue(FullKeyboardSettings(defaults: defaults).adaptiveTouchHitTest, "Shift key targets")
        XCTAssertTrue(FullKeyboardSettings(defaults: defaults).smartContextAutocorrect, "Smart context")
        let options = FullKeyboardSettings(defaults: defaults)
        XCTAssertFalse(options.rowOneNumbers)
        XCTAssertFalse(options.noCommaKey)
        XCTAssertFalse(options.periodPunctuation)
        XCTAssertFalse(options.emojiFavourites)
        XCTAssertFalse(options.holdSpaceDictates)
    }

    /// Smart context autocorrect with the real typing model (HexTypingLM-38M), through the real
    /// keys: a real word typed for another, which the sentence gives away, is fixed once the
    /// next word is typed; the same word in a sentence where it is right stays; one Delete
    /// takes a fix back. Opt-in, as Hex's own: `HEX_TYPING_LM_DIR` (TEST_RUNNER_ prefix with
    /// xcodebuild) names a folder with the compiled model and its tokenizer.
    func testSmartContextFixesRealWordTyposBehindTheCursor() throws {
        guard ProcessInfo.processInfo.environment["HEX_TYPING_LM_DIR"]?.isEmpty == false,
              let installed = TypingLMModelStore.installed() else {
            throw XCTSkip("set HEX_TYPING_LM_DIR to a folder with the compiled model and its tokenizer")
        }
        let suite = "smart-context-\(UUID().uuidString)"
        suites.append(suite)
        let model = KeyboardNeuralLM(
            execution: .immediate, locate: { installed }, shared: nil,
            local: try XCTUnwrap(UserDefaults(suiteName: suite)), requiresNeuralEngine: false
        )
        model.warmUp()
        XCTAssertEqual(model.status, .ready)

        /// Types `word` (one letter's tap drifted 36% of the way to a neighbour, as a thumb
        /// lands) and then `rest` after `before`, with or without the model.
        func typed(_ before: String, _ word: String, drift: (Int, Character)?, _ rest: String,
                   smart: Bool = true) throws -> (Field, FullKeyboardEngine) {
            let field = Field(text: before)
            let keys = try engine(field)
            if smart { keys.autocorrect.typingLM = model }
            for (index, letter) in word.enumerated() {
                let key = try XCTUnwrap(keys.layout.key(.character(String(letter))))
                var at = CGPoint(x: key.frame.midX, y: key.frame.midY)
                if let (driftIndex, toward) = drift, driftIndex == index,
                   let neighbour = keys.layout.key(.character(String(toward))) {
                    at.x += 0.36 * (neighbour.frame.midX - key.frame.midX)
                    at.y += 0.36 * (neighbour.frame.midY - key.frame.midY)
                }
                keys.touchBegan(id: 1, at: at)
                keys.touchEnded(id: 1, at: at)
            }
            tap(.space, keys)
            for letter in rest { tap(letter == " " ? .space : .character(String(letter)), keys) }
            return (field, keys)
        }
        func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{2019}", with: "'") }

        let cases: [(before: String, word: String, drift: (Int, Character)?, rest: String, want: String)] = [
            ("how can we fix ", "thus", (2, "i"), "before the release ", "how can we fix this before the release "),
            ("my ", "moms", nil, "birthday is tomorrow ", "my mom's birthday is tomorrow "),
            ("wait a little ", "but", (1, "i"), "longer please ", "wait a little bit longer please "),
            // Right as typed, with the same off-centre taps.
            ("it was cold and ", "thus", (2, "i"), "we stayed inside ", "it was cold and thus we stayed inside "),
            ("both ", "moms", nil, "were there ", "both moms were there "),
            ("i like it ", "but", (1, "i"), "not today ", "i like it but not today "),
        ]
        var withoutModel = 0
        for item in cases {
            let (field, _) = try typed(item.before, item.word, drift: item.drift, item.rest)
            XCTAssertEqual(plain(field.text), item.want)
            let (plainField, _) = try typed(item.before, item.word, drift: item.drift, item.rest, smart: false)
            if plain(plainField.text) == item.want { withoutModel += 1 }
        }
        XCTAssertLessThan(withoutModel, cases.count, "the model fixes what the keys alone leave")

        // One Delete takes the fix behind the cursor back, leaving the word after it.
        let (field, keys) = try typed("my ", "moms", drift: nil, "birthday ")
        XCTAssertEqual(plain(field.text), "my mom's birthday ")
        tap(.delete, keys)
        XCTAssertEqual(field.text, "my moms birthday ")
    }

    /// A loop whose end is not back on its start point: the start point's departure stays
    /// before the next point's arrival (`0018-voiceiq-loop-times.patch`).
    func testALoopLeavesItsStartBeforeTheNextPointArrives() {
        // A 348° arc clears Hex's 5.2 radian turn threshold but leaves two distinct ends.
        var raw = [SwipeDecoder.Vec(x: 0, y: 0)]
        for k in 1...12 {
            let t = -Double.pi / 2 + Double(k) * 29 * Double.pi / 180
            raw.append(SwipeDecoder.Vec(x: 0.2 * cos(t), y: 0.2 + 0.2 * sin(t)))
        }
        for k in 1...7 { raw.append(SwipeDecoder.Vec(x: raw[12].x + 0.3 * Double(k), y: raw[12].y)) }
        let arrivals = raw.indices.map { 0.05 * Double($0) }
        let departures = arrivals.map { $0 + 0.02 }
        let out = SwipeDecoder.extractLoops(raw, arrivals: arrivals, departures: departures)
        XCTAssertEqual(out.loops.count, 1)
        XCTAssertEqual(out.departures.first, departures.first)
        XCTAssertEqual(out.arrivals.dropFirst().first, arrivals[12])
        XCTAssertEqual(out.clean.count, out.departures.count)
        for k in 1..<out.clean.count {
            XCTAssertLessThanOrEqual(out.departures[k - 1], out.arrivals[k], "point \(k - 1)")
        }

        raw[12] = raw[0]
        let merged = SwipeDecoder.extractLoops(raw, arrivals: arrivals, departures: departures)
        XCTAssertEqual(merged.departures.first, departures[12])
        XCTAssertEqual(merged.arrivals.dropFirst().first, arrivals[13])
        let untimed = SwipeDecoder.extractLoops(raw, arrivals: arrivals, departures: [])
        XCTAssertEqual(untimed.clean, merged.clean)
        XCTAssertTrue(untimed.arrivals.isEmpty && untimed.departures.isEmpty)
    }

    /// The swipe decoder credits a loop or hold on a doubled letter's key even when that key is
    /// also earlier in the word ("pepper": p e p p e r), where the earlier vertex sits at the
    /// same centre (`0014-voiceiq-retype-undo-and-double-letters.patch`).
    func testDoubledLetterAlsoEarlierInTheWordGetsTheRepeatBonus() {
        let p = SwipeDecoder.Vec(x: 9, y: 0), e = SwipeDecoder.Vec(x: 2, y: 0), r = SwipeDecoder.Vec(x: 3, y: 0)
        // Collapsed vertices as the decoder builds them: p e p e r, the doubled p is vertex 2.
        let vertices = [p, e, p, e, r]
        let site = SwipeDecoder.RepeatSite(point: p, strength: 1)
        let bonus = vertices.withUnsafeBufferPointer {
            SwipeDecoder.repeatScore(
                $0.baseAddress!, count: vertices.count, mask: 1 << 2, repeats: [site], bonus: 6
            )
        }
        XCTAssertEqual(bonus, 6, accuracy: 1e-9)
    }

    private func swiped(_ word: String, into field: Field, keys given: FullKeyboardEngine? = nil) throws -> String {
        let keys = try given ?? engine(field)
        let plane = KeyboardKeyPlaneView(engine: keys)
        plane.swipe = SwipeTyping(engine: keys, model: try XCTUnwrap(keys.letterOdds))
        let points = SwipePath.through(word, keys: keys.swipeKeys)
        plane.began(id: 50, sample: TypingLogTouchSample(point: points[0], timestamp: 0))
        for point in points.dropFirst() { plane.moved(id: 50, sample: TypingLogTouchSample(point: point, timestamp: 0)) }
        plane.ended(id: 50, sample: TypingLogTouchSample(point: points[points.count - 1], timestamp: 0))
        return field.text.trimmingCharacters(in: .whitespaces)
    }

    private var suites: [String] = []

    override func tearDown() {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        super.tearDown()
    }

    /// The engine with the English model attached as `FullKeyboardView.syncSpatialAutocorrect`
    /// attaches it with Spatial autocorrect on (the default). Its strip is worked out at once,
    /// not on Hex's suggestion queue (since Hex `c81acad3`), so `suggestions` is current.
    private func engine(_ field: Field, learned: (LearnedWordsStore) -> Void = { _ in }) throws -> FullKeyboardEngine {
        let suite = "spelling-case-\(UUID().uuidString)"
        suites.append(suite)
        let store = LearnedWordsStore(defaults: UserDefaults(suiteName: suite)!)
        learned(store)
        let keys = FullKeyboardEngine(suggestionExecution: .immediate, target: field, autocorrect: AutocorrectEngine(learnedWords: store))
        keys.width = 393
        keys.language = .english
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        keys.letterOdds = model
        keys.autocorrect.decoder = TypingDecoder(model: model)
        keys.configureForField()
        return keys
    }

    private func tap(_ kind: KeyKind, _ keys: FullKeyboardEngine) {
        var key = keys.layout.key(kind)
        if key == nil, case .character(let letter) = kind { key = keys.layout.key(.character(letter.uppercased())) }
        guard let frame = key?.frame else { return XCTFail("no key \(kind)") }
        let at = CGPoint(x: frame.midX, y: frame.midY)
        keys.touchBegan(id: 1, at: at)
        keys.touchEnded(id: 1, at: at)
    }
}

enum SwipePath {
    /// Hex's SwipePath.through (ios/HEXMobileTests/SwipeDecoderTests.swift, MIT): straight
    /// lines between the word's key centres, a point every 6 pt.
    static func through(_ word: String, keys: TypingDecoder.Keys) -> [CGPoint] {
        var centres: [CGPoint] = []
        for letter in word {
            guard let centre = keys.centres[letter] else { continue }
            if centres.last != centre { centres.append(centre) }
        }
        var points = Array(centres.prefix(1))
        for (a, b) in zip(centres, centres.dropFirst()) {
            let count = max(1, Int((hypot(b.x - a.x, b.y - a.y) / 6).rounded(.up)))
            for i in 1...count {
                let t = CGFloat(i) / CGFloat(count)
                points.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return points
    }
}

/// A text field that capitalises sentences, as most do.
@MainActor
final class Field: KeyboardTextTarget {
    private(set) var text: String
    private var cursor: Int
    let keyboardAppearance: UIKeyboardAppearance? = nil
    var autocapitalizationType: UITextAutocapitalizationType? = .sentences
    var autocorrectionType: UITextAutocorrectionType? = .default
    var keyboardType: UIKeyboardType? = .default
    var returnKeyType: UIReturnKeyType? = .default
    var enablesReturnKeyAutomatically: Bool? = false
    var smartQuotesType: UITextSmartQuotesType?
    var smartDashesType: UITextSmartDashesType?
    var isSecureTextEntry: Bool?
    var textContentType: UITextContentType?
    /// Characters selected after the cursor; Delete removes them, as a host does.
    var selected = 0
    var selectedText: String? { selected > 0 ? String(text.dropFirst(cursor).prefix(selected)) : nil }
    var documentIdentifier: UUID?
    /// As a real iPhone: nil, not "", before the cursor in an empty field.
    private let nilBeforeWhenEmpty: Bool
    var contextLimit: Int = .max
    var maxLeftMove: Int = .max
    var utf16Cursor: Int?
    var snapsSurrogates = false
    var movesByGrapheme = false
    var afterLimit: Int = .max
    var refusesRightMove = false
    var stopsAtUnit: Int?

    init(text: String = "", cursor: Int? = nil, nilBeforeWhenEmpty: Bool = false) {
        self.text = text
        self.cursor = cursor ?? text.count
        self.nilBeforeWhenEmpty = nilBeforeWhenEmpty
    }
    var documentContextBeforeInput: String? {
        if let utf16Cursor {
            let before = text.utf16.prefix(utf16Cursor)
            return String(decoding: before.suffix(min(contextLimit, before.count)), as: UTF16.self)
        }
        return nilBeforeWhenEmpty && text.isEmpty ? nil : String(text.prefix(cursor).suffix(contextLimit))
    }
    var documentContextAfterInput: String? {
        if let utf16Cursor {
            let after = text.utf16.dropFirst(utf16Cursor)
            return String(decoding: after.prefix(min(afterLimit, after.count)), as: UTF16.self)
        }
        return String(text.dropFirst(cursor + selected).prefix(contextLimit))
    }
    var hasText: Bool { !text.isEmpty }
    func insertText(_ string: String) {
        deleteSelection()
        text.insert(contentsOf: string, at: text.index(text.startIndex, offsetBy: cursor))
        cursor += string.count
        if utf16Cursor != nil { utf16Cursor = text.prefix(cursor).utf16.count }
    }
    func deleteBackward() {
        if selected > 0 { return deleteSelection() }
        guard cursor > 0 else { return }
        text.remove(at: text.index(text.startIndex, offsetBy: cursor - 1))
        cursor -= 1
        if utf16Cursor != nil { utf16Cursor = text.prefix(cursor).utf16.count }
    }
    func adjustTextPosition(byCharacterOffset offset: Int) {
        selected = 0
        if refusesRightMove && offset > 0 { return }
        if let utf16Cursor {
            if utf16Cursor == stopsAtUnit { return }
            if movesByGrapheme {
                cursor = max(0, min(text.count, cursor + offset))
                self.utf16Cursor = text.prefix(cursor).utf16.count
                return
            }
            let units = Array(text.utf16)
            var next = min(units.count, max(0, utf16Cursor + max(-maxLeftMove, offset)))
            if snapsSurrogates, next < units.count, (0xDC00...0xDFFF).contains(units[next]) {
                next += offset.signum()
            }
            self.utf16Cursor = next
            cursor = String(decoding: units.prefix(next), as: UTF16.self).count
            return
        }
        cursor = max(0, min(text.count, cursor + max(-maxLeftMove, offset)))
    }
    private func deleteSelection() {
        guard selected > 0 else { return }
        let start = text.index(text.startIndex, offsetBy: cursor)
        text.removeSubrange(start..<text.index(start, offsetBy: selected))
        selected = 0
    }
}
