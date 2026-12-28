import UIKit
import XCTest

/// A dictation's draft and swap, then the check (`DraftCheck`), against
/// `HostField` hosts that behave as measured in the Simulator. Every
/// expectation is the field's own text (`string`), computed from the inputs.
@MainActor
final class DraftCheckTests: XCTestCase {
    private let fit: KeyboardDraft.Fit = { text, before, _ in
        before.isEmpty || before.last?.isWhitespace == true ? text : " " + text
    }

    /// A page field whose script rewrites its value: the draft turns plain
    /// with the cursor before it, and each move reports a stale state first.
    private func rewrittenField(_ text: String) -> HostField {
        let field = HostField(text)
        field.commitsMarkedText = true
        field.reportsMoves = true
        field.reportsStaleFirst = true
        field.deletesScalars = true
        return field
    }

    private func nativeField(_ text: String) -> HostField {
        let field = HostField(text)
        field.reportsMoves = true
        return field
    }

    func testAPreviewOnlyFinalIsVerifiedWithoutEverReplayingIt() {
        for refuses in [false, true] {
            let field = nativeField("Earlier.")
            field.refusesInserts = refuses
            field.insertText(" Later.")
            field.endTurn()
            let check = DraftCheck(before: "Earlier.", after: "", typed: " Later.", draft: "", ending: .plain)
            XCTAssertEqual(run(check, in: field), refuses ? .refused : .clean)
            XCTAssertEqual(field.string, refuses ? "Earlier." : "Earlier. Later.")
        }
    }

    func testAPlainInsertWhoseContextDisappearsRestoresTheCursorOnTimeout() {
        let hidden = DraftCheck.Reading(before: "", after: "", marked: nil)
        var check = DraftCheck(before: "", after: "", typed: "Ship it.", draft: "", ending: .plain)
        XCTAssertEqual(check.start(), .write(.move(-1)))
        _ = check.wrote(prior: hidden)
        XCTAssertEqual(check.owedMove, 1)
        XCTAssertEqual(check.elapsed(hidden), .write(.move(1)))
        _ = check.wrote(prior: hidden)
        XCTAssertEqual(check.owedMove, 0)
        guard case .done(.stopped) = check.elapsed(hidden) else { return XCTFail("Unverified write") }
    }

    func testARefusedPlainInsertAtTheStartDoesNotMoveIntoExistingText() {
        let unchanged = DraftCheck.Reading(before: "", after: " there")
        var check = DraftCheck(before: "", after: " there", typed: "Hi", draft: "", ending: .plain)
        XCTAssertEqual(check.start(), .write(.move(-1)))
        _ = check.wrote(prior: unchanged)
        XCTAssertEqual(check.owedMove, 0)
        guard case .done(.stopped) = check.elapsed(unchanged) else { return XCTFail("No move or retry is due") }
    }

    /// Types `heard` as a draft, swaps in `written`, and runs the check.
    /// `meanwhile` runs before the check's write number `at`.
    private func dictate(_ heard: String, written: String, into field: HostField,
                         meanwhile: ((HostField) -> Void)? = nil, at: Int = 0) throws -> DraftCheck.Outcome {
        let draft = try XCTUnwrap(KeyboardDraft.type(heard, id: UUID(), documentID: UUID(), into: field, fit: fit))
        field.endTurn()
        guard case .replaced(let typed) = draft.replace(draft.parts[0].id, with: written, in: field, fit: fit) else {
            XCTFail("no swap")
            return .stopped("no swap")
        }
        field.endTurn()
        let check = DraftCheck(before: draft.before, after: draft.after, typed: typed, draft: draft.text, ending: .insert)
        return run(check, in: field, meanwhile: meanwhile, at: at)
    }

    /// Makes the check's writes, each in its own turn, and hands it the
    /// host's reports as they arrive on the test's clock, then the end of
    /// each wait.
    /// `drainBy`: reports that arrived by then were read before the check
    /// started. At 0 (those of the turns before the swap) the swap's own
    /// push reaches the check, as it does in the keyboard.
    private func run<Check: FieldCheck>(_ check: Check, in field: HostField, drainBy: TimeInterval = 0,
                                        meanwhile: ((HostField) -> Void)? = nil, at: Int = 0) -> Check.Outcome {
        var check = check
        // Reports from before the check were read when they came.
        while field.takeReport(by: drainBy) != nil {}
        var step = check.start()
        var writes = 0
        var now: TimeInterval = 0
        var deadline: TimeInterval = 0
        for _ in 0..<2000 {
            switch step {
            case .done(let outcome):
                return outcome
            case .write(let write):
                if writes == at { meanwhile?(field) }
                writes += 1
                field.now = now
                let prior = field.reading
                switch write {
                case .clearMarked: field.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
                case .unmark: field.unmarkText()
                case .insert(let text): field.insertText(text)
                case .move(let offset): field.adjustTextPosition(byCharacterOffset: offset)
                case .delete(let count): for _ in 0..<count { field.deleteBackward() }
                }
                field.endTurn()
                now += 0.001
                step = check.wrote(prior: prior)
            case .wait(let seconds):
                deadline = now + seconds
                step = next(&check, field, &now, deadline) ?? step
            case .listen:
                step = next(&check, field, &now, deadline) ?? step
            }
        }
        XCTFail("the check never ended")
        return Check.abandoned("loop")
    }

    /// The next report by `deadline`, or the wait's end; nil to keep waiting.
    private func next<Check: FieldCheck>(_ check: inout Check, _ field: HostField, _ now: inout TimeInterval,
                                         _ deadline: TimeInterval) -> Check.Step? {
        if let report = field.takeReport(by: deadline) {
            now = max(now, report.at)
            let step = check.pushed(report.reading)
            return step == .listen ? .listen : step
        }
        now = deadline
        return check.elapsed(field.reading)
    }

    // MARK: - Fields that take the swap

    /// A native field takes the swap: the check finds it clean, and its
    /// nudge leaves text and cursor where they were.
    func testAFieldThatTookTheSwapIsCleanAndUnchanged() throws {
        let field = nativeField("Hi there,")
        XCTAssertEqual(try dictate("see you at noon", written: "See you at noon.", into: field), .clean)
        XCTAssertEqual(field.string, "Hi there, See you at noon.")
        field.insertText("!")
        field.endTurn()
        XCTAssertEqual(field.string, "Hi there, See you at noon.!", "the cursor is back at the end")
    }

    /// A native text view's -1 from after an emoji splits its UTF-16 pair:
    /// the check still finds the swap clean, and its +1 puts the cursor
    /// back after the emoji, so the next key goes after it. The same for
    /// emoji of several scalars: a skin tone, a ZWJ family, a flag.
    func testANudgeThatSplitsAnEmojiStillEndsAfterIt() throws {
        for emoji in ["👋", "👋🏽", "👨‍👩‍👧", "🇮🇳"] {
            let field = nativeField("Hi")
            field.splitsPairs = true
            XCTAssertEqual(try dictate("see you waving", written: "See you \(emoji)", into: field), .clean, emoji)
            field.insertText("!")
            field.endTurn()
            XCTAssertEqual(field.string, "Hi See you \(emoji)!")
        }
    }

    /// The copy check over an emoji's split pair confirms at once, and a
    /// reading without the U+FFFD halves is the host's own state, not the
    /// split: it is confirmed again from it.
    func testACopyEndingInAnEmojiIsConfirmed() {
        for emoji in ["👋", "🇮🇳"] {
            let field = nativeField("Hi \(emoji)")
            field.splitsPairs = true
            XCTAssertEqual(run(DraftCopyCheck(copy: field.reading), in: field), .confirmed, emoji)
            field.insertText("!")
            field.endTurn()
            XCTAssertEqual(field.string, "Hi \(emoji)!")
        }
    }

    /// A draft kept as heard at the start of a field whose script left the
    /// cursor before it: the -1 can't move and nobody reports it, so no +1
    /// follows and the cursor stays where the field put it, not one
    /// character into the transcript.
    func testANudgeAtTheStartOwesNoMove() {
        let field = HostField("")
        field.hostDid { $0.insertAfterCursor("so this") }
        let check = DraftCheck(before: "", after: "", typed: "so this", draft: "so this", ending: .unmark)
        _ = run(check, in: field)
        field.insertText("A")
        field.endTurn()
        XCTAssertEqual(field.string, "Aso this")
    }

    /// The same through a page whose script made the draft plain with the
    /// cursor before it: the keyboard's copy has the draft before the
    /// cursor, the field after it. The -1 from the field's start moves
    /// nothing, its report says the cursor is at the start, and the check
    /// moves past the kept draft without a +1 first.
    func testAKeptDraftAtAPagesStartOwesNoMove() throws {
        for rest in ["", " more"] {
            let field = rewrittenField("")
            field.hostDid { $0.insertAfterCursor(rest) }
            let draft = try XCTUnwrap(KeyboardDraft.type("so this", id: UUID(), documentID: UUID(), into: field, fit: fit))
            field.endTurn()
            XCTAssertTrue(draft.keep(field, .alone))
            field.endTurn()
            let check = DraftCheck(before: draft.before, after: draft.after, typed: draft.text, draft: draft.text, ending: .unmark)
            _ = run(check, in: field)
            field.insertText("!")
            field.endTurn()
            XCTAssertEqual(field.string, "so this!" + rest)
        }
    }

    /// An empty copy is no start of the text where the field has text
    /// before the cursor: after 100 Deletes in a page field reporting 100
    /// characters each side, a nudge whose -1 is never reported still gets
    /// its +1, and the next key goes at the end.
    func testAnEmptiedCopyStillOwesThePlus() throws {
        let field = rewrittenField("Start.")
        field.reportsStaleFirst = false
        field.window = 100
        field.copyKeepsWindow = true
        var moves = 0
        // The nudge after the first batch of Deletes is the 6th move.
        field.reportDelay = { move in
            guard move != nil else { return 0.005 }
            moves += 1
            return moves > 5 ? .infinity : 0.1
        }
        let heard = (1...120).map { "word\($0)" }.joined(separator: " ").prefix(599)
        XCTAssertEqual(try dictate(String(heard), written: "Words.", into: field), .stopped("the field did not report after the Deletes"))
        field.insertText("!")
        field.endTurn()
        XCTAssertEqual(field.string.last, "!")
    }

    /// A check left mid-nudge owes the field the +1 (`owedMove`), which the
    /// keyboard makes while it still reaches the field.
    func testACheckLeftAfterTheMinusOwesThePlus() {
        let field = nativeField("Hi")
        var check = DraftCheck(before: "Hi", after: "", typed: "", draft: "", ending: .unmark)
        XCTAssertEqual(check.start(), .write(.move(-1)))
        XCTAssertEqual(check.owedMove, 0, "not made yet")
        let prior = field.reading
        field.adjustTextPosition(byCharacterOffset: -1)
        field.endTurn()
        _ = check.wrote(prior: prior)
        field.adjustTextPosition(byCharacterOffset: check.owedMove)
        field.insertText("!")
        field.endTurn()
        XCTAssertEqual(field.string, "Hi!")
    }

    /// A one-character swap (`i` to `I`): the nudge's -1 reads the written
    /// character after the cursor, which is no kept draft for an insert. The
    /// check finds it clean and puts the cursor back, at a field's start too.
    func testAOneCharacterSwapIsClean() throws {
        for start in ["", "Hi"] {
            let field = nativeField(start)
            XCTAssertEqual(try dictate("i", written: "I", into: field), .clean, start)
            field.insertText("!")
            field.endTurn()
            XCTAssertEqual(field.string, start.isEmpty ? "I!" : "Hi I!")
        }
    }

    /// A one-character draft kept as heard (`I`) in a field that took it:
    /// the -1 reads like a draft kept behind the cursor, which can't be told
    /// apart for one character. The check calls it clean and leaves the
    /// cursor after it, with text after the cursor or none.
    func testAOneCharacterKeptDraftIsClean() throws {
        for rest in ["", "there"] {
            let field = nativeField("Hi ")
            field.hostDid { $0.insertAfterCursor(rest) }
            let draft = try XCTUnwrap(KeyboardDraft.type("I", id: UUID(), documentID: UUID(), into: field, fit: fit))
            field.endTurn()
            XCTAssertTrue(draft.keep(field, .alone))
            field.endTurn()
            let check = DraftCheck(before: draft.before, after: draft.after, typed: draft.text, draft: draft.text, ending: .unmark)
            XCTAssertEqual(run(check, in: field), .clean, rest)
            field.insertText("!")
            field.endTurn()
            XCTAssertEqual(field.string, "Hi I!" + rest)
        }
    }

    /// The user dictates a phrase in front of an earlier copy of it, in a
    /// field that takes the swap. However the host cuts its report, the
    /// field's own text after the cursor also reads as a stray draft, so the
    /// check may stop but must never delete the earlier copy.
    func testAnEarlierCopyOfTheDraftAfterTheCursorIsNeverDeleted() throws {
        let phrase = "so this is what i said"
        let tails = [" " + phrase + " and more", " " + Array(repeating: phrase, count: 6).joined(separator: " ")]
        for tail in tails {
            for window in [nil, 100] as [Int?] {
                for wordWindow in [nil, 30] as [Int?] {
                    let field = nativeField("Hi")
                    field.window = window
                    field.wordWindow = wordWindow
                    field.hostDid { $0.insertAfterCursor(tail) }
                    let outcome = try dictate(phrase, written: "So this is what I wrote.", into: field)
                    XCTAssertNotEqual(outcome, .repaired, "window \(String(describing: window)), tail \(tail.count)")
                    XCTAssertEqual(field.string, "Hi So this is what I wrote." + tail,
                                   "window \(String(describing: window)), word window \(String(describing: wordWindow))")
                }
            }
        }
    }

    /// A text view reports the text before the cursor from the current
    /// sentence's start only: the check still finds the swap clean.
    func testAHostThatReportsOnlyTheSentenceIsClean() throws {
        let field = nativeField("Hi there. Noted.")
        field.reportsSentence = true
        XCTAssertEqual(try dictate("so this is it", written: "So this is it.", into: field), .clean)
        XCTAssertEqual(field.string, "Hi there. Noted. So this is it.")
    }

    // MARK: - A script that rewrites the field

    /// The draft turned plain and the written text went in beside it: the
    /// check takes the stray draft out, at the end and mid-text. Safari's
    /// first report after each move is stale; reading it would see no stray.
    func testAStrayDraftIsTakenOutAtTheEndAndInTheMiddle() throws {
        let end = rewrittenField("Hi")
        XCTAssertEqual(try dictate("abc", written: "XYZ", into: end), .repaired)
        XCTAssertEqual(end.string, "Hi XYZ")

        let middle = rewrittenField("Hi")
        middle.hostDid { $0.insertAfterCursor(" there") }
        XCTAssertEqual(try dictate("abc", written: "XYZ", into: middle), .repaired)
        XCTAssertEqual(middle.string, "Hi XYZ there")
    }

    /// A page that moved the cursor by script without telling the keyboard
    /// (an in-app web view, Simulator, 2026-12-02): the keyboard's copy put
    /// the cursor at the end, the field had it mid-text. The stray draft
    /// right after the written text is still taken out, once.
    func testAStrayDraftIsTakenOutWhenTheKeyboardsCopyWasStale() throws {
        let field = rewrittenField("Hi ")
        field.hostDid { $0.insertAfterCursor("there") }
        let draft = try XCTUnwrap(KeyboardDraft.type("abc", id: UUID(), documentID: UUID(), into: field, fit: fit))
        field.endTurn()
        guard case .replaced(let typed) = draft.replace(draft.parts[0].id, with: "XYZ", in: field, fit: fit) else {
            return XCTFail("no swap")
        }
        field.endTurn()
        let stale = DraftCheck(before: "Hi there", after: "", typed: typed, draft: draft.text, ending: .insert)
        XCTAssertEqual(run(stale, in: field), .repaired)
        XCTAssertEqual(field.string, "Hi XYZthere")
    }

    /// The draft's words already in the field after the cursor, with a
    /// stale copy (the cursor at the end): they are the user's own, since
    /// the copy's text held them, and are never deleted. Read as the
    /// written text right before the cursor, the field is as the swap left
    /// it.
    func testTheUsersOwnWordsAfterAStaleCopyAreNeverDeleted() throws {
        for (start, rest, heard, written, stale, expected) in [
            ("Hi ", "abcthere ", "abc", "XYZ", "Hi abcthere ", "Hi XYZabcthere "),
            ("Ok", " yes please", "yes", "Yes.", "Ok yes please", "Ok Yes. yes please"),
        ] {
            let field = nativeField(start)
            field.hostDid { $0.insertAfterCursor(rest) }
            let draft = try XCTUnwrap(KeyboardDraft.type(heard, id: UUID(), documentID: UUID(), into: field, fit: fit))
            field.endTurn()
            guard case .replaced(let typed) = draft.replace(draft.parts[0].id, with: written, in: field, fit: fit) else {
                return XCTFail("no swap")
            }
            field.endTurn()
            let check = DraftCheck(before: stale, after: "", typed: typed, draft: draft.text, ending: .insert)
            let outcome = run(check, in: field)
            XCTAssertEqual(field.string, expected)
            XCTAssertNotEqual(outcome, .repaired)
        }
    }

    /// The High case from review: a page's script put the cursor in `Ok| ok`
    /// while the keyboard's copy says `Ok ok|`. A draft fitted to that copy
    /// made the check take the user's ` ok` for a stray draft and delete it.
    /// The copy is confirmed before the draft: the -1 shows the true cursor,
    /// the copy is confirmed again from it, and the swap is clean.
    func testAStaleCopyIsConfirmedFromTheFieldBeforeTheDraft() throws {
        let field = nativeField("Ok ok")
        field.scriptMovesCursor(to: 2)
        XCTAssertEqual(run(DraftCopyCheck(copy: field.reading), in: field), .confirmed)
        XCTAssertEqual(field.reading, DraftCheck.Reading(before: "Ok", after: " ok"))
        // The report ` ok` could also be a window cut from ` ok ok`, so the
        // check may stop; it never deletes.
        XCTAssertNotEqual(try dictate("ok", written: "Ok.", into: field), .repaired)
        XCTAssertEqual(field.string, "Ok Ok. ok")
    }

    /// At the start of a field the copy is confirmed with a +1, and the
    /// cursor ends where it was.
    func testACopyAtTheStartIsConfirmedForward() {
        let field = nativeField("")
        field.hostDid { $0.insertAfterCursor("Hi there") }
        XCTAssertEqual(run(DraftCopyCheck(copy: field.reading), in: field), .confirmed)
        field.insertText("A")
        field.endTurn()
        XCTAssertEqual(field.string, "AHi there")
    }

    /// No report of the move: no draft, and the cursor is put back.
    func testACopyTheFieldNeverReportsIsNotConfirmed() {
        let field = nativeField("Hi")
        field.reportDelay = { move in move == nil ? 0.005 : .infinity }
        guard case .unconfirmed = run(DraftCopyCheck(copy: field.reading), in: field) else { return XCTFail("confirmed") }
        field.insertText("!")
        field.endTurn()
        XCTAssertEqual(field.string, "Hi!")
    }

    /// The move back is not reported: no draft, since the host may still
    /// apply it after one is typed (Safari, 2026-12-03).
    func testACursorPutBackWithoutAReportIsNotConfirmed() {
        let field = nativeField("Hi")
        field.reportDelay = { move in move == 1 ? .infinity : 0.005 }
        guard case .unconfirmed = run(DraftCopyCheck(copy: field.reading), in: field) else { return XCTFail("confirmed") }
    }

    /// A stale copy whose -1 shows the cursor at the start: the move may not
    /// have happened, so the cursor is left alone and no draft is typed.
    func testAStaleCopyAtTheStartIsNotConfirmed() {
        let field = nativeField("Hi there")
        field.scriptMovesCursor(to: 0)
        guard case .unconfirmed = run(DraftCopyCheck(copy: field.reading), in: field) else { return XCTFail("confirmed") }
        field.insertText("A")
        field.endTurn()
        XCTAssertEqual(field.string, "AHi there")
    }

    /// M1 from review: a host makes the draft plain at once and leaves the
    /// cursor after it, so the written text lands after the heard words.
    /// The check never calls that clean: the copy's text `Hi` does not
    /// join to the field's `Hi yes`.
    func testWrittenTextAfterAPlainDraftIsNotClean() throws {
        let long = "This is a fairly long paragraph that is at least sixty four characters"
        for start in ["Hi", long] {
            let field = rewrittenField(start)
            field.leavesCursorAfterCommit = true
            guard case .stopped = try dictate("yes", written: "Yes.", into: field) else { return XCTFail("not stopped: \(start)") }
            XCTAssertEqual(field.string, start + " yes Yes.")
        }
    }

    /// A refusing field whose text already ends with the dictated word: the
    /// refusal is still seen, and the written text goes in once.
    func testARefusalAfterTheSameWordIsStillARefusal() throws {
        let field = nativeField("ok")
        field.refusesInsertsOverMarkedText = true
        XCTAssertEqual(try dictate("ok", written: "ok", into: field), .refusedAndRecovered)
        XCTAssertEqual(field.string, "ok ok")
    }

    /// A refusal pushed whole, then a report cut at a word after the
    /// clearing (Safari cuts only after a move): `ok` reads both as `Hi ok`
    /// and as `Hi ok ok`. The check calls it neither clean (the text would
    /// be lost and Undo would take the user's ` ok`) nor refused, and
    /// writes nothing more.
    func testACutReportAfterTheClearingIsNotClean() {
        typealias Reading = DraftCheck.Reading
        let timing = DraftCheck.Timing()
        let before = Reading(before: "Hi ok", after: "")
        var check = DraftCheck(before: "Hi ok", after: "", typed: " ok", draft: " ok", ending: .insert)
        XCTAssertEqual(check.start(), .wait(timing.refusal))
        XCTAssertEqual(check.pushed(Reading(before: "Hi ok", after: "", marked: " ok")), .write(.clearMarked))
        XCTAssertEqual(check.wrote(prior: before), .write(.unmark))
        XCTAssertEqual(check.wrote(prior: before), .write(.move(-1)))
        XCTAssertEqual(check.wrote(prior: before), .wait(timing.move))
        XCTAssertEqual(check.pushed(Reading(before: "o", after: "k")), .write(.move(1)))
        XCTAssertEqual(check.wrote(prior: Reading(before: "Hi o", after: "k")), .wait(timing.move))
        guard case .done(.stopped) = check.elapsed(before) else { return XCTFail("not stopped") }
    }

    /// A field that refuses the swap and takes the plain insert, reporting
    /// from the sentence's start: after `Ok.` the written `Ok.` reads `Ok.`
    /// as if refused. The check stops instead of saying it was refused, which
    /// would send the user to Paste last and double it.
    func testAPlainInsertThatReadsAsBeforeIsNotCalledRefused() throws {
        let field = nativeField("Ok.")
        field.reportsSentence = true
        field.refusesInsertsOverMarkedText = true
        guard case .stopped = try dictate("ok.", written: "Ok.", into: field) else { return XCTFail("not stopped") }
        XCTAssertEqual(field.string, "Ok. Ok.")

        // A host that cuts its report at a word, with no sentence mark.
        let cut = nativeField("ok")
        cut.wordWindow = 3
        cut.refusesInsertsOverMarkedText = true
        guard case .stopped = try dictate("ok", written: "ok", into: cut) else { return XCTFail("not stopped: word cut") }
        XCTAssertEqual(cut.string, "ok ok")

        // A spaceless script: no word edge marks where the report was cut.
        let spaceless = nativeField("好.")
        spaceless.reportsSentence = true
        spaceless.refusesInsertsOverMarkedText = true
        let asIs: KeyboardDraft.Fit = { text, _, _ in text }
        let draft = try XCTUnwrap(KeyboardDraft.type("好.", id: UUID(), documentID: UUID(), into: spaceless, fit: asIs))
        spaceless.endTurn()
        guard case .replaced(let typed) = draft.replace(draft.parts[0].id, with: "好.", in: spaceless, fit: asIs) else {
            return XCTFail("no swap")
        }
        spaceless.endTurn()
        let check = DraftCheck(before: draft.before, after: draft.after, typed: typed, draft: draft.text, ending: .insert)
        guard case .stopped = run(check, in: spaceless) else { return XCTFail("not stopped: spaceless") }
        XCTAssertEqual(spaceless.string, "好.好.")
    }

    /// `好.` after `Hi. 好.`, in a field that reports from the sentence's
    /// start, so each report after a move (`好.`) is shorter than the text
    /// before the draft. Driven step by step: the stale push of the text
    /// before reads as a refusal, the field is cleared and nudged.
    /// `stale`: the swap went in, and the cut report after the clearing may
    /// show it, so nothing is typed again. Otherwise the clearing reads the
    /// whole text before, the plain insert goes in, and its cut report is no
    /// refusal either: the check stops instead of sending the user to Paste
    /// last.
    func testACutSpacelessReportIsNeitherTypedAgainNorRefused() {
        typealias Reading = DraftCheck.Reading
        let timing = DraftCheck.Timing()
        let before = Reading(before: "Hi. 好.", after: "")
        let cutBack = Reading(before: "好", after: "."), cut = Reading(before: "好.", after: "")
        for stale in [true, false] {
            var check = DraftCheck(before: "Hi. 好.", after: "", typed: "好.", draft: "好.", ending: .insert)
            XCTAssertEqual(check.start(), .wait(timing.refusal))
            XCTAssertEqual(check.pushed(before), .write(.clearMarked))
            XCTAssertEqual(check.wrote(prior: before), .write(.unmark))
            XCTAssertEqual(check.wrote(prior: before), .write(.move(-1)))
            XCTAssertEqual(check.wrote(prior: before), .wait(timing.move))
            XCTAssertEqual(check.pushed(stale ? cutBack : Reading(before: "Hi. 好", after: ".")), .write(.move(1)))
            XCTAssertEqual(check.wrote(prior: before), .wait(timing.move))
            if stale {
                guard case .done(.stopped) = check.elapsed(cut) else { return XCTFail("typed again") }
                continue
            }
            XCTAssertEqual(check.elapsed(before), .write(.insert("好.")))
            XCTAssertEqual(check.wrote(prior: before), .write(.move(-1)))
            XCTAssertEqual(check.wrote(prior: Reading(before: "Hi. 好.好.", after: "")), .wait(timing.move))
            XCTAssertEqual(check.pushed(cutBack), .write(.move(1)))
            XCTAssertEqual(check.wrote(prior: cutBack), .wait(timing.move))
            guard case .done(.stopped) = check.elapsed(cut) else { return XCTFail("called refused") }
        }
    }

    /// A refused swap at a field's start with text after it: the clearing's
    /// -1 moves nothing and no report shows it. The written text never went
    /// in, so the check stops, without an Undo step or learning for it, and
    /// the cursor stays at the start.
    func testARefusalAtTheStartWithTextAfterStops() throws {
        let field = nativeField("")
        field.hostDid { $0.insertAfterCursor(" there") }
        field.refusesInsertsOverMarkedText = true
        guard case .stopped = try dictate("hi", written: "Hi", into: field) else { return XCTFail("not stopped") }
        field.insertText("A")
        field.endTurn()
        XCTAssertEqual(field.string, "A there")
    }

    /// A refusal after the same word with a long text after the cursor: the
    /// text before is short and whole, so the clearing's report is that text,
    /// and the written text goes in once.
    func testARefusalAfterTheSameWordWithALongTextAfterRecovers() throws {
        let tail = " " + String(repeating: "and more words ", count: 6)
        let field = nativeField("ok")
        field.hostDid { $0.insertAfterCursor(tail) }
        field.refusesInsertsOverMarkedText = true
        XCTAssertEqual(try dictate("ok", written: "ok", into: field), .refusedAndRecovered)
        XCTAssertEqual(field.string, "ok ok" + tail)
    }

    /// In an empty field a refusal's push shows nothing before the cursor,
    /// which every written text ends with: it is still a refusal, and the
    /// recovery starts.
    func testARefusalPushInAnEmptyFieldRecovers() {
        var check = DraftCheck(before: "", after: "", typed: "XYZ", draft: "abc", ending: .insert)
        _ = check.start()
        XCTAssertEqual(check.pushed(DraftCheck.Reading(before: "", after: "", marked: nil)), .write(.clearMarked))
    }

    /// A field reporting from the sentence's start, and a short sentence
    /// dictated again (`Ok.` after `Ok.`, `好.` after `好.`): the 50 ms
    /// reading, and a push within it, of the accepted text read like a
    /// refusal, with no marked text. Neither types it again; the check
    /// stops with nothing written.
    func testAnAcceptedRepeatThatReadsLikeARefusalIsNotDoubled() throws {
        let asIs: KeyboardDraft.Fit = { text, _, _ in text }
        for (start, heard) in [("Ok.", "ok."), ("好.", "好.")] {
            for pushes in [false, true] {
                let field = nativeField(start)
                field.reportsSentence = true
                field.reportsStaleInsert = pushes
                let draft = try XCTUnwrap(KeyboardDraft.type(heard, id: UUID(), documentID: UUID(), into: field, fit: asIs))
                field.endTurn()
                guard case .replaced(let typed) = draft.replace(draft.parts[0].id, with: start, in: field, fit: asIs) else {
                    return XCTFail("no swap")
                }
                field.endTurn()
                let check = DraftCheck(before: draft.before, after: draft.after, typed: typed, draft: draft.text, ending: .insert)
                guard case .stopped = run(check, in: field) else { return XCTFail("not stopped: \(start), push \(pushes)") }
                XCTAssertEqual(field.string, start + start, "push \(pushes)")
            }
        }
    }

    /// The stop itself writes nothing: no nudge, no plain insert.
    func testAReadingLikeARefusalWithNoMarkedTextWritesNothing() {
        var check = DraftCheck(before: "Ok.", after: "", typed: "Ok.", draft: "ok.", ending: .insert)
        XCTAssertEqual(check.start(), .wait(DraftCheck.Timing().refusal))
        guard case .done(.stopped) = check.elapsed(DraftCheck.Reading(before: "Ok.", after: "", marked: nil)) else {
            return XCTFail("wrote to the field")
        }
    }

    /// A spaceless script, a host that reports from the sentence's start,
    /// and the same short sentence dictated again: the copy after the
    /// accepted insert reads `好.`, like the text before the draft. That is
    /// no refusal, and the written text goes in once.
    func testTheSameSentenceAgainInASpacelessScriptIsNotDoubled() throws {
        let field = nativeField("好.")
        field.reportsSentence = true
        let asIs: KeyboardDraft.Fit = { text, _, _ in text }
        let draft = try XCTUnwrap(KeyboardDraft.type("好.", id: UUID(), documentID: UUID(), into: field, fit: asIs))
        field.endTurn()
        guard case .replaced(let typed) = draft.replace(draft.parts[0].id, with: "好.", in: field, fit: asIs) else {
            return XCTFail("no swap")
        }
        field.endTurn()
        let check = DraftCheck(before: draft.before, after: draft.after, typed: typed, draft: draft.text, ending: .insert)
        guard case .stopped = run(check, in: field) else { return XCTFail("not stopped") }
        XCTAssertEqual(field.string, "好.好.")
        field.insertText("!")
        field.endTurn()
        XCTAssertEqual(field.string, "好.好.!", "the cursor is at the end")
    }

    /// What a check teaches. A kept draft that checks clean says nothing
    /// about the swap, so a refusing place can still be learned; a field the
    /// keyboard could not read gets no more drafts in that session, and its
    /// place learns nothing.
    func testWhatAChecksEndTeaches() {
        typealias Lesson = DraftCheck.Outcome.Lesson
        XCTAssertEqual(DraftCheck.Outcome.clean.lesson(swappedIn: true), Lesson(placeClean: true))
        XCTAssertEqual(DraftCheck.Outcome.clean.lesson(swappedIn: false), Lesson())
        XCTAssertEqual(DraftCheck.Outcome.refused.lesson(swappedIn: false), Lesson(placeFailed: true, endsSession: true))
        XCTAssertEqual(DraftCheck.Outcome.repaired.lesson(swappedIn: true), Lesson(placeFailed: true, endsSession: true))
        XCTAssertEqual(DraftCheck.Outcome.stopped("x").lesson(swappedIn: true), Lesson(endsSession: true))
        XCTAssertEqual(DraftCheck.Outcome.unconfirmed.lesson(swappedIn: true), Lesson(endsSession: true))
    }

    /// Safari reports the text before the cursor from a word's start after
    /// a move: such a window still shows where the stray draft is.
    func testAStrayDraftIsFoundThroughAWindowCutAtAWord() throws {
        let field = rewrittenField("Hi")
        field.upperCases = true
        field.wordWindow = 30
        field.hostDid { $0.insertAfterCursor(" there") }
        XCTAssertEqual(try dictate("so this is what i said", written: "So this is what I wrote.", into: field), .repaired)
        XCTAssertEqual(field.string, "HI SO THIS IS WHAT I WROTE. THERE")
    }

    /// A field that upper-cases its text shows the stray draft upper-cased.
    func testAStrayDraftIsFoundInAnUpperCasingField() throws {
        let field = rewrittenField("Hi")
        field.upperCases = true
        XCTAssertEqual(try dictate("see you", written: "See you.", into: field), .repaired)
        XCTAssertEqual(field.string, "HI SEE YOU.")
    }

    /// The move goes by grapheme clusters and each Delete takes one scalar
    /// (Safari), so a draft ending in Tamil and an emoji family comes out
    /// whole; a move counted in UTF-16 units would run past the end and be
    /// ignored.
    func testAStrayDraftOfClustersComesOutWhole() throws {
        let field = rewrittenField("Note:")
        XCTAssertEqual(try dictate("வணக்கம் நண்பரே 👨‍👩‍👧‍👦", written: "வணக்கம், நண்பரே! 👋", into: field), .repaired)
        XCTAssertEqual(field.string, "Note: வணக்கம், நண்பரே! 👋")
    }

    /// A 600-character stray draft in a host that reports 100 characters
    /// around the cursor comes out in checked batches.
    func testALongStrayDraftComesOutInBatches() throws {
        let field = rewrittenField("Start.")
        field.window = 100
        let heard = String(repeating: "one two three ", count: 43)
        XCTAssertEqual(heard.count, 602)
        XCTAssertEqual(try dictate(heard, written: "One, two, three.", into: field), .repaired)
        XCTAssertEqual(field.string, "Start. One, two, three.")
    }

    /// A draft kept as heard with `unmarkText` leaves the cursor before it
    /// in such a field; the check moves past it, so the next key goes after.
    func testTheCursorIsMovedPastADraftKeptAsHeard() throws {
        let field = rewrittenField("Hi")
        let draft = try XCTUnwrap(KeyboardDraft.type("abc", id: UUID(), documentID: UUID(), into: field, fit: fit))
        field.endTurn()
        XCTAssertTrue(draft.keep(field, .alone))
        field.endTurn()
        let check = DraftCheck(before: draft.before, after: draft.after, typed: draft.text, draft: draft.text, ending: .unmark)
        XCTAssertEqual(run(check, in: field), .repaired)
        field.insertText("k")
        field.endTurn()
        XCTAssertEqual(field.string, "Hi abck")
    }

    /// The nudge's -1 reports late, after the +1 was sent, and the +1's
    /// report comes later than the quiet wait: the cursor-one-back state is
    /// not taken for the answer, so the stray draft still comes out.
    func testALateReportOfTheNudgesBackStepIsNotTheAnswer() throws {
        let field = rewrittenField("Hi")
        field.reportDelay = { move in move == -1 ? 0.02 : move == 1 ? 0.12 : 0.005 }
        XCTAssertEqual(try dictate("abc", written: "XYZ", into: field), .repaired)
        XCTAssertEqual(field.string, "Hi XYZ")
    }

    /// Run A in the Simulator: after the nudge the host pushed back only the
    /// keyboard's own copy, which shows no stray draft, and its true report
    /// came late. Quiet after the echo is no answer: the check waits for
    /// the report that shows the move, and the draft comes out.
    func testAnEchoOfTheCopyIsNotTakenForClean() throws {
        let field = rewrittenField("Hi")
        field.reportsStaleFirst = false
        field.echoesCopy = 0.014
        field.reportDelay = { move in move == nil ? 0.005 : 0.2 }
        XCTAssertEqual(try dictate("abc", written: "XYZ", into: field), .repaired)
        XCTAssertEqual(field.string, "Hi XYZ")
    }

    /// The same host when the true report never comes: never `clean`.
    func testNoReportOfTheMoveIsNeverClean() throws {
        let field = rewrittenField("Hi")
        field.reportsStaleFirst = false
        field.echoesCopy = 0.014
        field.reportDelay = { move in move == nil ? 0.005 : .infinity }
        XCTAssertEqual(try dictate("abc", written: "XYZ", into: field), .unconfirmed)
    }

    /// Run B: a 599-character stray draft in a page field that reports 100
    /// characters each side. After 100 Deletes the keyboard's copy is empty
    /// and the host first pushes that back; its true state comes 100 ms
    /// later. The check waits for it and takes the whole draft out.
    func testAnEmptiedCopyAfterDeletesIsNotTheAnswer() throws {
        let field = rewrittenField("Start.")
        field.reportsStaleFirst = false
        field.window = 100
        field.copyKeepsWindow = true
        field.echoesCopy = 0.014
        field.reportDelay = { move in move == nil ? 0.005 : 0.1 }
        let heard = (1...120).map { "word\($0)" }.joined(separator: " ").prefix(599)
        XCTAssertEqual(try dictate(String(heard), written: "Words.", into: field), .repaired)
        XCTAssertEqual(field.string, "Start. Words.")
    }

    // MARK: - A field that refuses the insert

    /// Marked text still readable after an accepted insert (never measured:
    /// nil in all 246 accepted swaps) is no refusal: the written text is not
    /// typed a second time, and with no push the check stops without a
    /// nudge.
    func testMarkedTextAloneIsNoRefusal() throws {
        let field = nativeField("Hi")
        field.readsStaleMarkedText = true
        guard case .stopped = try dictate("abc", written: "XYZ", into: field) else { return XCTFail("not stopped") }
        XCTAssertEqual(field.string, "Hi XYZ")
    }

    /// A refusal whose push comes after the 50 ms wait, while the proxy
    /// still reads the draft as marked: no nudge (it would put `Hi` in
    /// again), and the written text goes in once when the push comes.
    func testALateRefusalGetsNoNudge() throws {
        let field = nativeField("Hi")
        field.refusesInsertsOverMarkedText = true
        field.readsStaleMarkedText = true
        field.pushesLate = true
        field.reportDelay = { move in move == nil ? 0.12 : 0.005 }
        XCTAssertEqual(try dictate("abc", written: "XYZ", into: field), .refusedAndRecovered)
        XCTAssertEqual(field.string, "Hi XYZ")
        XCTAssertNil(field.marked)
    }

    /// A push of the state from before an accepted insert reads as a
    /// refusal. After the clearing the check sees the written text in the
    /// field and does not type it again.
    func testAStalePushAfterAnAcceptedInsertDoesNotDoubleIt() throws {
        let field = nativeField("Hi")
        field.reportsStaleInsert = true
        let draft = try XCTUnwrap(KeyboardDraft.type("abc", id: UUID(), documentID: UUID(), into: field, fit: fit))
        field.endTurn()
        guard case .replaced(let typed) = draft.replace(draft.parts[0].id, with: "XYZ", in: field, fit: fit) else {
            return XCTFail("no swap")
        }
        field.endTurn()
        let check = DraftCheck(before: draft.before, after: draft.after, typed: typed, draft: draft.text, ending: .insert)
        // The stale push reaches the check as a push, read as a refusal.
        XCTAssertEqual(run(check, in: field), .clean)
        XCTAssertEqual(field.string, "Hi XYZ")
    }

    /// A draft kept with `unmarkText` gets no refusal test, so a host that
    /// reports the text before it right after cannot get it typed again.
    func testADraftKeptWithUnmarkIsNeverTypedAgain() throws {
        let field = nativeField("Hi")
        field.reportsStaleUnmark = true
        let draft = try XCTUnwrap(KeyboardDraft.type("abc", id: UUID(), documentID: UUID(), into: field, fit: fit))
        field.endTurn()
        XCTAssertTrue(draft.keep(field, .alone))
        field.endTurn()
        let check = DraftCheck(before: draft.before, after: draft.after, typed: draft.text, draft: draft.text, ending: .unmark)
        XCTAssertEqual(run(check, in: field), .clean)
        XCTAssertEqual(field.string, "Hi abc")
    }


    /// The insert over the draft is refused and the field takes a plain one:
    /// the draft is cleared first, then the written text goes in once. A
    /// nudge before the clearing would put the word before it in again.
    func testARefusedSwapIsClearedAndTypedPlain() throws {
        let field = nativeField("Hi")
        field.refusesInsertsOverMarkedText = true
        XCTAssertEqual(try dictate("abc", written: "XYZ", into: field), .refusedAndRecovered)
        XCTAssertEqual(field.string, "Hi XYZ")
        XCTAssertNil(field.marked)
    }

    /// A field that refuses every insert ends exactly as before the dictation.
    func testAFieldThatRefusesEverythingEndsAsBefore() throws {
        let field = nativeField("Hi")
        field.hostDid { $0.insertAfterCursor(" there") }
        field.refusesInserts = true
        XCTAssertEqual(try dictate("abc", written: "XYZ", into: field), .refused)
        XCTAssertEqual(field.string, "Hi there")
        XCTAssertNil(field.marked)
    }

    /// An empty field that refuses the swap and the plain insert: no report
    /// can show either. The written text is not in the field, so the check
    /// never takes it as written (an Undo step and learning for it).
    func testAnEmptyFieldThatRefusesEverythingIsNotTakenAsWritten() throws {
        let field = nativeField("")
        field.refusesInserts = true
        let outcome = try dictate("abc", written: "XYZ", into: field)
        switch outcome {
        case .stopped, .refused: break
        default: XCTFail("\(outcome)")
        }
        XCTAssertEqual(field.string, "")
        XCTAssertNil(field.marked)
    }

    // MARK: - Someone else changed the field

    /// The user sent the message while the check ran: it stops, and deletes
    /// nothing from what the field now holds.
    func testAFieldChangedDuringTheCheckIsLeftAlone() throws {
        let field = rewrittenField("Hi")
        let outcome = try dictate("abc", written: "XYZ", into: field, meanwhile: { field in
            field.hostDid { $0.send() }
            field.hostDid { $0.insertAfterCursor("next message") }
        }, at: 2)
        guard case .stopped = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(field.string, "next message")
    }
}
