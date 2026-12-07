import XCTest
import VoiceIQBridge

/// Each dictation swaps only its own draft. Earlier dictations' text and
/// anything the user typed stay as they are.
final class DraftLedgerTests: XCTestCase {
    private let a = UUID(), b = UUID()

    /// A field the way two dictations leave it: "Intro." then A's draft,
    /// then B's draft right after it, B spoken before A's writer finished.
    private func twoDrafts() -> DraftLedger {
        var ledger = DraftLedger(value: "Intro.")
        XCTAssertNotNil(ledger.add(a, text: " so um the build is green", at: 6, over: 0,
                                   landedIn: "Intro. so um the build is green"))
        XCTAssertNotNil(ledger.add(b, text: " and ship it", at: 31, over: 0,
                                   landedIn: "Intro. so um the build is green and ship it"))
        return ledger
    }

    /// Swaps `id` the way the app does: writes over exactly its range.
    private func swap(_ id: UUID, with written: String, in ledger: inout DraftLedger) {
        guard let span = ledger.draft(id), let new = span.replacing(in: ledger.value, with: written) else {
            return XCTFail("draft \(id) not found in \(ledger.value.debugDescription)")
        }
        ledger.replace(id, with: written, landedIn: new)
    }

    /// A dropped draft says why: an edit that leaves part of it is the
    /// transcript as the user made it; one that takes all of it, or Send's
    /// emptied field, is a deletion, whatever is typed after.
    func testADroppedDraftSaysWhetherPartOfItIsLeft() {
        var edited = DraftLedger(value: "Hi")
        _ = edited.add(a, text: " so this is what i said", at: 2, over: 0, landedIn: "Hi so this is what i said")
        edited.observe("Hi so this is what I really said")
        XCTAssertNil(edited.draft(a))
        XCTAssertEqual(edited.loss(a), .edited)
        // Typing after it leaves the edited text; Send's emptied field doesn't.
        edited.observe("Hi so this is what I really said. Ok")
        XCTAssertEqual(edited.loss(a), .edited)
        edited.observe("")
        XCTAssertEqual(edited.loss(a), .deleted)

        var deleted = DraftLedger(value: "Please call Alice.")
        _ = deleted.add(a, text: " call Bob tomorrow", at: 18, over: 0, landedIn: "Please call Alice. call Bob tomorrow")
        deleted.observe("Please call Alice.")
        deleted.observe("Tomorrow, please ask Bob.")
        XCTAssertEqual(deleted.loss(a), .deleted)

        var sent = DraftLedger(value: "")
        _ = sent.add(a, text: "thank you", at: 0, over: 0, landedIn: "thank you")
        sent.observe("")
        sent.observe("are you there")
        XCTAssertEqual(sent.loss(a), .deleted)

        sent.remove(a)
        XCTAssertNil(sent.loss(a))
    }

    /// With repeated letters or words a change can't be placed exactly
    /// (`FieldEdit.earliest`): one inside a draft is still an edit, and only
    /// one that could take all of it is a deletion.
    func testAnEditBesideRepeatedTextInsideADraftIsAnEdit() {
        for (draft, after) in [("I will call you tomorrow", "I wil call you tomorrow"), ("helo", "hello"),
                               ("the the cat", "the cat")] {
            var ledger = DraftLedger(value: "")
            _ = ledger.add(a, text: draft, at: 0, over: 0, landedIn: draft)
            ledger.observe(after)
            XCTAssertEqual(ledger.loss(a), .edited, "\(draft) → \(after)")
        }
        var twice = DraftLedger(value: "Hello ")
        _ = twice.add(a, text: "Hello ", at: 6, over: 0, landedIn: "Hello Hello ")
        twice.observe("Hello ")
        XCTAssertEqual(twice.loss(a), .deleted)

        // An edited draft deleted beside the same text is deleted too.
        var edited = DraftLedger(value: " Hello ")
        _ = edited.add(a, text: "Helo", at: 0, over: 0, landedIn: "Helo Hello ")
        edited.observe("Hello Hello ")
        XCTAssertEqual(edited.loss(a), .edited)
        edited.observe(" Hello ")
        XCTAssertEqual(edited.loss(a), .deleted)
    }

    func testBackToBackDictationsEachSwapOnlyTheirOwnText() {
        var ledger = twoDrafts()
        swap(a, with: " The build is green.", in: &ledger)
        XCTAssertEqual(ledger.value, "Intro. The build is green. and ship it")
        XCTAssertEqual(ledger.draft(b), DraftSpan(location: 26, text: " and ship it"), "B moved by A's change")
        swap(b, with: " Ship it.", in: &ledger)
        XCTAssertEqual(ledger.value, "Intro. The build is green. Ship it.")
    }

    /// The later dictation's writer can finish first.
    func testTheLaterDictationCanSwapFirst() {
        var ledger = twoDrafts()
        swap(b, with: " Ship it.", in: &ledger)
        XCTAssertEqual(ledger.draft(a), DraftSpan(location: 6, text: " so um the build is green"), "A did not move")
        swap(a, with: " The build is green.", in: &ledger)
        XCTAssertEqual(ledger.value, "Intro. The build is green. Ship it.")
    }

    /// Two dictations of the same words are told apart by where each went,
    /// not by searching for the text.
    func testIdenticalDraftsKeepTheirOwnPlaces() {
        var ledger = DraftLedger(value: "")
        _ = ledger.add(a, text: "ok", at: 0, over: 0, landedIn: "ok")
        _ = ledger.add(b, text: " ok", at: 2, over: 0, landedIn: "ok ok")
        swap(b, with: " Okay.", in: &ledger)
        swap(a, with: "OK,", in: &ledger)
        XCTAssertEqual(ledger.value, "OK, Okay.")
    }

    /// A's written text ends with B's words: a diff of the field would slide
    /// B onto A's text. The swap moves B by exactly A's change.
    func testAWrittenTextEndingLikeTheNextDraftDoesNotCaptureIt() {
        var ledger = DraftLedger(value: "")
        _ = ledger.add(a, text: "Hello", at: 0, over: 0, landedIn: "Hello")
        _ = ledger.add(b, text: " there", at: 5, over: 0, landedIn: "Hello there")
        swap(a, with: "Hello there", in: &ledger)
        XCTAssertEqual(ledger.draft(b), DraftSpan(location: 11, text: " there"))
        swap(b, with: " friend.", in: &ledger)
        XCTAssertEqual(ledger.value, "Hello there friend.")
    }

    /// Typing between and before the drafts moves them; the typed text stays.
    func testTypingAroundDraftsMovesThemAndIsKept() {
        var ledger = twoDrafts()
        ledger.observe("Hi! Intro. so um the build is green and ship it")          // before A
        ledger.observe("Hi! Intro. so um the build is green, OK, and ship it")     // between A and B
        ledger.observe("Hi! Intro. so um the build is green, OK, and ship it :)")  // after B
        swap(b, with: " ship it.", in: &ledger)
        swap(a, with: " The build is green.", in: &ledger)
        XCTAssertEqual(ledger.value, "Hi! Intro. The build is green., OK, ship it. :)")
    }

    /// An edit inside A makes A the user's text; B still swaps.
    func testAnEditedDraftIsDroppedAndTheOtherStillSwaps() {
        var ledger = twoDrafts()
        ledger.observe("Intro. so um the build is red and ship it")
        XCTAssertNil(ledger.draft(a))
        swap(b, with: " Ship it.", in: &ledger)
        XCTAssertEqual(ledger.value, "Intro. so um the build is red Ship it.")
    }

    /// Deleting text that ends where a draft starts moves it; deleting into it drops it.
    func testDeletionsBeforeAndIntoADraft() {
        var ledger = twoDrafts()
        ledger.observe(" so um the build is green and ship it")  // "Intro." deleted
        XCTAssertEqual(ledger.draft(a)?.location, 0)
        ledger.observe(" so um the build is green and ship")     // into B
        XCTAssertNil(ledger.draft(b))
        XCTAssertNotNil(ledger.draft(a))
    }

    /// A draft next to the same words: deleting one copy can't be told
    /// apart from deleting the other, so the draft is dropped and the
    /// remaining text, whichever copy it is, is never written over.
    func testDeletingNextToAnIdenticalCopyDropsTheDraft() {
        var ledger = DraftLedger(value: "Hello ")
        XCTAssertNotNil(ledger.add(a, text: "Hello ", at: 0, over: 0, landedIn: "Hello Hello "))
        ledger.observe("Hello ")
        XCTAssertNil(ledger.draft(a))
    }

    /// Typing next to an identical copy is just as ambiguous.
    func testTypingInsideRepeatedTextDropsADraftThere() {
        var ledger = DraftLedger(value: "aa")
        XCTAssertNotNil(ledger.add(a, text: "aa", at: 2, over: 0, landedIn: "aaaa"))
        ledger.observe("aaaaa")
        XCTAssertNil(ledger.draft(a))
    }

    /// An unambiguous edit far from the repeated text still keeps the draft.
    func testAnUnambiguousEditKeepsTheDraft() {
        var ledger = DraftLedger(value: "Hello ")
        XCTAssertNotNil(ledger.add(a, text: "Hello ", at: 0, over: 0, landedIn: "Hello Hello "))
        ledger.observe("Hello Hello !")
        XCTAssertEqual(ledger.draft(a), DraftSpan(location: 0, text: "Hello "))
    }

    /// Gmail in Chrome reads a pasted leading space back as U+00A0, for the
    /// draft and again for the written text pasted over it. Both still count
    /// as this dictation's text, as the field holds it.
    func testASpaceReadBackAsNoBreakSpaceStillCountsAsTheDraft() throws {
        var ledger = DraftLedger(value: "Hi Priya,")
        let draft = " I wanted to follow up on the budget review from last week."
        let field = "Hi Priya,\u{00A0}I wanted to follow up on the budget review from last week."
        XCTAssertNotNil(ledger.add(a, text: draft, at: 9, over: 0, landedIn: field))
        let span = try XCTUnwrap(ledger.draft(a))
        XCTAssertEqual(span.text, "\u{00A0}I wanted to follow up on the budget review from last week.")
        XCTAssertTrue(DraftSpan.matches(draft.utf16, span.text.utf16), "unchanged written text: nothing to swap")

        let written = " I wanted to follow up on last week's budget review."
        let swapped = "Hi Priya,\u{00A0}I wanted to follow up on last week's budget review."
        let held = try XCTUnwrap(DraftSpan(location: 9, text: written).held(in: swapped))
        XCTAssertEqual(held, "\u{00A0}I wanted to follow up on last week's budget review.")
        XCTAssertEqual(span.replacing(in: ledger.value, with: held), swapped, "the swap covers exactly the draft")
        ledger.replace(a, with: held, landedIn: swapped)
        XCTAssertEqual(ledger.value, swapped)
        XCTAssertNil(DraftSpan(location: 9, text: written).held(in: field), "the draft is not the written text")

        var other = DraftLedger(value: "Hi")
        XCTAssertNil(other.add(b, text: " there", at: 2, over: 0, landedIn: "Hi\u{00A0}where"),
                     "only the space may read back differently")
    }

    /// An empty Gmail body reads as "\n", and the draft's paste replaces it
    /// (seen on the Mac). The other empty-line shapes are Chromium on Linux.
    func testADraftThatReplacesAnEmptyLinesLineBreakStillCountsAsTheDraft() {
        let draft = "Let's meet at 1 PM. Actually, no, make it 2 PM."
        let cases: [(before: String, at: Int, after: String)] = [
            ("\n", 0, draft),
            ("Hi Priya,\n\n", 10, "Hi Priya,\n" + draft),
            ("Hi Priya,\n\n\nThanks, Sam", 10, "Hi Priya,\n" + draft + "\nThanks, Sam"),
            ("\n\n-- Sam", 0, draft + "\n-- Sam"),
        ]
        for (before, at, after) in cases {
            var ledger = DraftLedger(value: before)
            XCTAssertEqual(ledger.add(a, text: draft, at: at, over: 0, landedIn: after),
                           DraftSpan(location: at, text: draft), before.debugDescription)
            let written = "Let's meet at 2 PM."
            let expected = after.replacingOccurrences(of: draft, with: written)
            XCTAssertEqual(ledger.draft(a)?.replacing(in: ledger.value, with: written), expected)
        }

        var kept = DraftLedger(value: "\n")
        XCTAssertNotNil(kept.add(b, text: draft, at: 0, over: 0, landedIn: draft + "\n"), "a body that keeps it")
        var other = DraftLedger(value: "\n")
        XCTAssertNil(other.add(b, text: draft, at: 0, over: 0, landedIn: "Let's meet at 1 PM. Actually, no, make it 3 PM."))
        var notEmpty = DraftLedger(value: "Hi\nyou")
        XCTAssertNil(notEmpty.add(b, text: "x", at: 2, over: 0, landedIn: "Hixyou"), "a line break that isn't an empty line")
    }

    /// A change that is not exactly this dictation's insert records nothing.
    func testAddRejectsAChangeThatIsNotItsInsert() {
        var ledger = DraftLedger(value: "Hi")
        XCTAssertNil(ledger.add(a, text: " there", at: 2, over: 0, landedIn: "Hi there!"))
        XCTAssertEqual(ledger.value, "Hi there!")
        XCTAssertNil(ledger.draft(a))
        XCTAssertNotNil(ledger.add(b, text: "Hey", at: 0, over: 2, landedIn: "Hey there!"), "over a selection")
    }
}

final class DraftSpanTests: XCTestCase {
    func testReplacingCountsUTF16() {
        let span = DraftSpan(location: 3, text: "hi")
        XCTAssertEqual(span.replacing(in: "😀 hi there", with: "Hello"), "😀 Hello there")
        XCTAssertNil(span.replacing(in: "😀 ho there", with: "Hello"))
    }

    func testSelectionMovesWithTheText() {
        let span = DraftSpan(location: 4, text: "abc")  // 4..<7, becomes 5 long
        XCTAssertEqual(span.selection((2, 1), afterReplacingWith: 5).location, 2, "before stays")
        XCTAssertEqual(span.selection((4, 0), afterReplacingWith: 5).location, 4, "at its start stays")
        XCTAssertEqual(span.selection((7, 0), afterReplacingWith: 5).location, 9, "at its end follows the new end")
        XCTAssertEqual(span.selection((10, 2), afterReplacingWith: 5).location, 12, "after shifts")
        let inside = span.selection((5, 1), afterReplacingWith: 5)
        XCTAssertEqual(inside.location, 9); XCTAssertEqual(inside.length, 0)
    }

    /// The written text is fitted against the field without the draft, so
    /// the draft's own leading space is not doubled.
    func testSurroundingLeavesTheDraftOut() {
        let span = DraftSpan(location: 5, text: " see you")
        let around = span.surrounding(in: "Hello see you. Bye")
        XCTAssertEqual(around?.before, "Hello")
        XCTAssertEqual(around?.after, ". Bye")
    }

    /// Safari's rich fields write a pasted "\n\n" as paragraphs and read an
    /// extra line break back: that is the written text. A changed word, or
    /// a change outside the draft (a key typed after it), is not.
    func testAWrittenTextOnlyItsWhitespaceChangedIsTheSwap() {
        let old = "Hi Priya,\u{00A0}can you send it by Monday, sorry, I mean Wednesday."
        let span = DraftSpan(location: 9, text: "\u{00A0}can you send it by Monday, sorry, I mean Wednesday.")
        let written = "\n\nCan you send it by Wednesday?"
        XCTAssertEqual(span.replacement(from: old, to: "Hi Priya,\n\n\nCan you send it by Wednesday?", loosely: written),
                       "\n\n\nCan you send it by Wednesday?")
        XCTAssertNil(span.replacement(from: old, to: "Hi Priya,\n\n\nCan you send it by Friday?", loosely: written))
        XCTAssertNil(span.replacement(from: old, to: "Hi Priya,\n\n\nCan you send it by Wednesday?x", loosely: written))
        XCTAssertNil(span.replacement(from: old, to: "Hi Priya!\n\nCan you send it by Wednesday?", loosely: written))
        XCTAssertNil(span.replacement(from: old, to: "Hi Priya,", loosely: written))
        XCTAssertNil(span.replacement(from: old, to: "Hi Priya,\n\nCan yousend it by Wednesday?", loosely: written),
                     "two words run together are a change")
    }

    /// Gmail in Chrome, the draft at the end of "Hi Priya," with an empty
    /// line below (#247): once the written text adds a paragraph, the value
    /// no longer reads that empty line. Text after the draft must still read
    /// as it was.
    func testAnEmptyLineBelowTheDraftMayDropOutOfTheReadBack() {
        let old = "Hi Priya,\u{00A0}please share the updated budget numbers before Friday.\n"
        let span = DraftSpan(location: 9, text: "\u{00A0}please share the updated budget numbers before Friday.")
        let written = "\n\nPlease share the updated budget numbers before Friday."
        XCTAssertEqual(span.replacement(from: old, to: "Hi Priya,\n\nPlease share the updated budget numbers before Friday.",
                                        loosely: written), written)
        XCTAssertNil(span.replacement(from: old, to: "Hi Priya,\n\nPlease share the updated budget numbers before Monday.",
                                      loosely: written))
        XCTAssertNil(span.replacement(from: old + "Sam", to: "Hi Priya,\n\nPlease share the updated budget numbers before Friday.\n",
                                        loosely: written), "text after the draft dropped")
        // Two empty lines below, one dropped: the one left is not the written text's.
        let two = DraftSpan(location: 9, text: "\u{00A0}please share it.")
        XCTAssertEqual(two.replacement(from: "Hi Priya,\u{00A0}please share it.\n\n", to: "Hi Priya,\n\nPlease share it.\n",
                                       loosely: "\n\nPlease share it."), "\n\nPlease share it.")
    }
}
