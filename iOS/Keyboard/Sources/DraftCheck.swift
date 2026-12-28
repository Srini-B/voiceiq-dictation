import Foundation

/// A check that writes to the field and reads what its host reports, run by
/// `DraftChecker`: `DraftCheck` after a draft ends, `DraftCopyCheck` before
/// one is typed.
protocol FieldCheck {
    associatedtype Outcome: Equatable
    typealias Step = FieldStep<Outcome>
    /// Right after the check is made, in that turn.
    mutating func start() -> Step
    /// The host reported its text (`textDidChange`).
    mutating func pushed(_ reading: DraftCheck.Reading) -> Step
    /// The last wait ended; `reading` is what the proxy reads now.
    mutating func elapsed(_ reading: DraftCheck.Reading) -> Step
    /// The last `.write` was made; `prior` is what the proxy read just before it.
    mutating func wrote(prior: DraftCheck.Reading) -> Step
    /// The keyboard went or left the field before the check ended.
    static func abandoned(_ reason: String) -> Outcome
    /// The cursor move that undoes the check's moves made so far: what an
    /// abandoned check still owes the field.
    var owedMove: Int { get }
}

enum FieldStep<Outcome: Equatable>: Equatable {
    /// Make the write alone in a turn, then call `wrote()`.
    case write(DraftCheck.Write)
    /// Wait this long: `pushed` for each report, `elapsed` at the end.
    case wait(TimeInterval)
    /// Keep waiting as before.
    case listen
    case done(Outcome)
}

/// What a field really did with the write that ended a draft, found out
/// from the host's own reports, and the repair where it went wrong. A value
/// with no UIKit in it: `DraftChecker` makes its writes and feeds it what
/// the host reports.
///
/// Measured in the iOS 27 Simulator (`activities/2026-12-01-iphone-draft-*`):
/// - A field that refuses the insert (a delegate, a length limit) pushes its
///   state 3 to 6 ms later on its own, the text before the cursor not grown,
///   the draft still marked. `setMarkedText("")` alone in a turn, then
///   `unmarkText` alone in a turn, restore it; a nudge before that damages it.
/// - A page field whose script rewrites its value makes the draft plain
///   without telling the keyboard, and the insert lands beside it. After a
///   nudge (the cursor one back, then one forward, each alone in a turn) the
///   last push shows the stray draft right after the cursor. A move past it
///   and Deletes take it out. A draft kept with `unmarkText` there leaves
///   the cursor before it.
/// - A push may only echo the keyboard's own copy: Safari's first push after
///   a move, and after 100 Deletes in a rewritten page field an empty one,
///   with the page's true state 100 ms later. So no verdict rests on quiet
///   time: only a push that shows the nudge's -1 (the cursor one back), or
///   one showing a state the copy cannot, is an answer. A move past the end
///   of the text is ignored silently; one Delete removes what
///   the host chooses (Safari: one scalar of a Tamil cluster); hosts report
///   100 to 300 characters around the cursor; an upper-casing field shows
///   the draft upper-cased.
///
/// Anything else unexpected stops the check: the field keeps what it has.
struct DraftCheck: FieldCheck {
    /// The text around the cursor as the host last reported it, and its
    /// marked text where that can be read (nil where it can't).
    struct Reading: Equatable {
        var before: String
        var after: String
        var marked: String?

        init(before: String, after: String, marked: String? = nil) {
            self.before = before
            self.after = after
            self.marked = marked
        }
    }

    /// One write to the field, made alone in a run loop turn.
    enum Write: Equatable {
        /// `setMarkedText("")`.
        case clearMarked
        case unmark
        case insert(String)
        /// `adjustTextPosition(byCharacterOffset:)`.
        case move(Int)
        /// That many `deleteBackward` calls in one turn.
        case delete(Int)
    }

    enum Outcome: Equatable {
        /// The field held what was expected.
        case clean
        /// A stray draft was taken out, or the cursor moved past a kept one.
        case repaired
        /// The field refused the write; it was restored, and the text went
        /// in as a plain insert.
        case refusedAndRecovered
        /// The field refused the write and the plain insert; it is as it was
        /// before the dictation.
        case refused
        /// The host reported nothing after a move: the field is unread, and
        /// most likely as written (every measured host reported).
        case unconfirmed
        /// Something else changed the field.
        case stopped(String)
    }

    /// How the draft ended.
    enum Ending: Equatable {
        /// An insert over the marked draft: the written text, or the draft's
        /// own text kept as heard.
        case insert
        /// `unmarkText`: the draft stays as heard.
        case unmark
        /// There was only a preview. Verify the single plain insert, never
        /// try a recovery insert or delete anything in this field.
        case plain
    }

    struct Timing: Equatable {
        /// How long after the write a refused insert's push may come.
        var refusal: TimeInterval = 0.05
        /// How long to wait for a report that shows each of the nudge's
        /// moves: the -1 before the +1 is sent, the +1 before the check
        /// ends without one.
        var move: TimeInterval = 0.3
    }

    /// The most Deletes in one turn.
    static let deleteBatch = 100
    /// A report this long may be a window cut from a longer text.
    static let window = 64

    private var before: String
    private var after: String
    /// What the ending write leaves before the cursor, after `before`.
    private let typed: String
    /// The marked text the write ended.
    private let draft: String
    private let ending: Ending
    let timing: Timing

    private enum Phase {
        case refusal
        /// The 50 ms reading still showed marked text: a refusal whose push
        /// is late. No nudge here (it damages a refusing field).
        case lateRefusal
        case clearing, unmarking, inserting
        /// The nudge's -1 is about to be written.
        case minus(Purpose)
        /// The -1 is written: waiting for a report that shows it.
        case back(Purpose)
        /// The +1 is written: waiting for a report with the cursor back.
        case forth(Purpose)
        /// A move past a draft, then its own nudge.
        case moving(Purpose)
        /// The +1 owed before the check stops.
        case undoing(Purpose, String)
        case deleting(Int)
        case done
    }

    /// What a settled reading is for.
    private enum Purpose: Equatable {
        case swap
        /// After the clearing and `unmarkText` of a refusal: was it one?
        case cleared
        case recovered
        case movedPastStray
        case movedPastKept
        /// After `count` Deletes, with `from` scalars of the stray draft left before them.
        case deleted(count: Int, from: Int)
    }

    private var phase = Phase.refusal
    private var writing = false
    /// What the proxy read just before the nudge's -1: the keyboard's own
    /// copy, which a host may push back unchanged (Safari's stale push after
    /// a move; after many Deletes, the emptied copy). A report it fits says
    /// nothing about the field.
    private var copy = Reading(before: "", after: "")
    /// The state a report that showed the -1 implies, the cursor put back.
    private var sawBack: Reading?
    /// A report with the cursor in place that shows a state the copy does
    /// not: news from the host, whenever it came.
    private var news: Reading?

    /// The timing checks run with; the draft probe sets the nudge's gap to
    /// measure it.
    @MainActor static var timing = Timing()

    static func abandoned(_ reason: String) -> Outcome { .stopped(reason) }

    var owedMove: Int {
        switch phase {
        case .back(let purpose): atStart(for: purpose) ? 0 : 1
        // The +1 is asked for and not made yet.
        case .forth, .undoing: writing ? 1 : 0
        default: 0
        }
    }

    init(before: String, after: String, typed: String, draft: String, ending: Ending, timing: Timing = Timing()) {
        self.before = before
        self.after = after
        self.typed = typed
        self.draft = draft
        self.ending = ending
        self.timing = timing
    }

    /// Right after the write that ended the draft, in the same turn. An
    /// `unmarkText` is not refused as an insert is, and the recovery's
    /// insert would put the draft in a second time: no refusal test there.
    mutating func start() -> Step {
        switch ending {
        case .insert: .wait(timing.refusal)
        case .unmark: nudge(.swap)
        case .plain: nudge(.recovered)
        }
    }

    /// The host reported its text (`textDidChange`).
    mutating func pushed(_ reading: Reading) -> Step {
        guard !writing else { return .listen }
        switch phase {
        case .refusal:
            // A push that could also be the accepted text cut at a sentence
            // (`Ok.` after `Ok.`) is a refusal only with the draft still
            // marked, as every measured refusal pushed it: a recovery would
            // type the text twice. Otherwise the 50 ms reading decides.
            guard refused(reading) else { return .listen }
            let couldBeAccepted = !reading.before.isEmpty
                && (before + typed).lowercased().hasSuffix(reading.before.lowercased())
            return couldBeAccepted && (reading.marked ?? "").isEmpty ? .listen : recover()
        case .lateRefusal:
            return refused(reading) ? recover() : .listen
        case .back(let purpose), .forth(let purpose):
            return heard(reading, for: purpose)
        default:
            return .listen
        }
    }

    /// A report during the nudge. Quiet time is never evidence: the answer
    /// is a report that shows the -1, or one that shows what the keyboard's
    /// copy cannot. Reports the copy explains are passed over.
    private mutating func heard(_ reading: Reading, for purpose: Purpose) -> Step {
        if let restored = putBack(reading, for: purpose) {
            // After the +1 the cursor one back is no answer: the host may
            // be echoing the copy as it was before the +1.
            guard case .back = phase else { return .listen }
            sawBack = restored
            phase = .forth(purpose)
            return write(.move(1))
        }
        let states = matching(reading, for: purpose)
        let afterPlus: Bool
        if case .forth = phase { afterPlus = true } else { afterPlus = false }
        // After the +1, a report with the cursor back in the state the -1
        // showed is fresh by order.
        if afterPlus, let back = sawBack, !states.isDisjoint(with: matching(back, for: purpose)) {
            return settled(reading, for: purpose)
        }
        let empty = reading.before.isEmpty && reading.after.isEmpty
        let late = states.isEmpty && earlier(for: purpose).contains { fits(reading, $0.before, $0.after) }
        if (reading.before == copy.before && reading.after == copy.after) || (states.isEmpty && empty) || late {
            return .listen
        }
        if states.isEmpty, let found = aroundInField(reading, for: purpose) {
            // The copy the write was fitted to was stale (a page that moved
            // the cursor by script): the field shows what the write left all
            // the same. Read the text around it from the field, once.
            (before, after) = found
            rebased = true
            return heard(reading, for: purpose)
        }
        guard !states.isEmpty else { return stop("the field holds something else") }
        guard !states.isSubset(of: matching(copy, for: purpose)) else { return .listen }
        if afterPlus { return settled(reading, for: purpose) }
        news = reading
        return .listen
    }

    /// The last wait ended; `reading` is what the proxy reads now.
    mutating func elapsed(_ reading: Reading) -> Step {
        guard !writing else { return .listen }
        switch phase {
        case .refusal:
            // A refusal only while the field still reads the draft as
            // marked. Where the host reports from the sentence's start, an
            // accepted repeat of a short sentence reads like the text before
            // the draft: `好.` after `好.` in a spaceless script, and `Ok.`
            // after `Ok.` in any script. Such a check stops: text and cursor
            // are right, but Undo and learning skip that dictation, and
            // drafts end for the input session.
            if refused(reading) {
                // With no marked text to read, a refusal and that copy look
                // the same: neither a plain insert (it could double the text)
                // nor a nudge (it damages a refusing field). Leave the field.
                return (reading.marked ?? "").isEmpty
                    ? finish(.stopped("the field reads like a refusal with no marked text")) : recover()
            }
            // A marked text read 50 ms after the insert came only with a
            // refusal (40 pushes of refused checks; nil in all 246 accepted
            // swaps): wait for its push without nudging.
            guard (reading.marked ?? "").isEmpty else {
                phase = .lateRefusal
                return .wait(timing.move)
            }
            return nudge(.swap)
        case .lateRefusal:
            return refused(reading) ? recover() : finish(.stopped("the field kept marked text and reported no refusal"))
        case .back(let purpose):
            phase = .forth(purpose)
            // A -1 from the start of the text moves nothing: no +1 is owed,
            // and one would put the cursor a character into the text.
            if atStart(for: purpose) { return elapsed(reading) }
            // No report showed the -1: the +1 is owed all the same.
            return write(.move(1))
        case .forth(let purpose):
            if let sawBack { return settled(sawBack, for: purpose) }
            if let news { return settled(news, for: purpose) }
            // A refusal was pushed and an empty field (where no move can
            // show anything) says nothing since: the written text goes in
            // rather than being lost. With text around, no report could
            // mean an accepted insert, and a second one would double it.
            if purpose == .cleared, before.isEmpty, after.isEmpty {
                phase = .inserting
                return write(.insert(typed))
            }
            // After a refusal or a stray draft, no report means nothing says
            // the written text is in the field as written: unconfirmed would
            // give it an Undo step and learning.
            switch purpose {
            case .cleared: return finish(.stopped("the field did not report after the clearing"))
            case .recovered: return finish(.stopped("the field did not report after the plain insert"))
            case .movedPastStray: return finish(.stopped("the field did not report after the move past the stray draft"))
            case .deleted: return finish(.stopped("the field did not report after the Deletes"))
            case .swap, .movedPastKept: return finish(.unconfirmed)
            }
        default:
            return .listen
        }
    }

    /// The last `.write` was made; `prior` is what the proxy read just
    /// before it.
    mutating func wrote(prior: Reading) -> Step {
        writing = false
        switch phase {
        case .clearing:
            phase = .unmarking
            return write(.unmark)
        case .unmarking:
            return nudge(.cleared)
        case .inserting:
            return nudge(.recovered)
        case .minus(let purpose):
            phase = .back(purpose)
            copy = prior
            sawBack = nil
            news = nil
            return .wait(timing.move)
        case .back, .forth:
            return .wait(timing.move)
        case .moving(let purpose):
            return nudge(purpose)
        case .undoing(_, let reason):
            return finish(.stopped(reason))
        case .deleting(let count):
            deleted = true
            return nudge(.deleted(count: count, from: strayLeft))
        case .refusal, .lateRefusal, .done:
            return .listen
        }
    }

    /// Whether any Delete went to the field: a check that ends without
    /// `repaired` after one may have left part of the stray draft.
    private(set) var deleted = false

    // MARK: - Steps

    private mutating func write(_ write: Write) -> Step {
        writing = true
        return .write(write)
    }

    private mutating func finish(_ outcome: Outcome) -> Step {
        phase = .done
        return .done(outcome)
    }

    /// Stops the check; a -1 written and not yet undone gets its +1 first,
    /// so the cursor is left where the write put it.
    private mutating func stop(_ reason: String) -> Step {
        guard case .back(let purpose) = phase, !atStart(for: purpose) else { return finish(.stopped(reason)) }
        phase = .undoing(purpose, reason)
        return write(.move(1))
    }

    /// Whether the -1 was sent from the start of the text, so it moved
    /// nothing. A host report since that shows the cursor at the start says
    /// so (a page that left a kept draft after the cursor). An empty copy
    /// alone says so only where the field may have nothing before the
    /// cursor: after Deletes in a windowed copy, or after a line break in a
    /// host that reports from the line's start, it is empty with text before.
    private func atStart(for purpose: Purpose) -> Bool {
        if let news, news.before.isEmpty { return true }
        // A completely empty copy can hide a successful insert. Text still
        // visible to the right, though, can show a refusal at the very start.
        if ending == .plain && !typed.isEmpty && copy.after.isEmpty { return false }
        return copy.before.isEmpty && states(for: purpose).contains { $0.before.isEmpty }
    }

    private mutating func recover() -> Step {
        phase = .clearing
        return write(.clearMarked)
    }

    private mutating func nudge(_ purpose: Purpose) -> Step {
        phase = .minus(purpose)
        return write(.move(-1))
    }

    private mutating func move(_ offset: Int, then purpose: Purpose) -> Step {
        phase = .moving(purpose)
        return write(.move(offset))
    }

    /// Scalars of the stray draft still in the field.
    private var strayLeft = 0
    /// Whether `before` and `after` were read from the field instead.
    private var rebased = false

    /// Whether a copy's text and the field's are the same text, case aside.
    /// One may run past the other only on a side where the shorter was cut
    /// (a report of `window` characters or more on that side): text the
    /// field has past an uncut edge of the copy was never in the copy, such
    /// as a draft left before the written text.
    static func sameText(copy: (String, String), field: (String, String), fieldCut: (Bool, Bool)) -> Bool {
        let c = (copy.0 + copy.1).lowercased(), f = (field.0 + field.1).lowercased()
        let copyCut = (copy.0.count >= window, copy.1.count >= window)
        func within(_ short: String, _ long: String, _ cut: (Bool, Bool)) -> Bool {
            (cut.0 && cut.1 && long.contains(short)) || (cut.0 && long.hasSuffix(short)) || (cut.1 && long.hasPrefix(short))
        }
        return c == f || within(c, f, copyCut) || within(f, c, fieldCut)
    }

    /// The text around what the write left, read from the field instead of
    /// the copy, where `reading` (also with the cursor one character back)
    /// shows one of the swap's states with other text around it: the stray
    /// draft right after the written text, a kept draft right after the
    /// cursor, or the written text right before it. A stale copy has the
    /// wrong cursor but the right text, so the text around must join to the
    /// copy's text; where it does not, the draft's words were in the field
    /// already (the user's own), and they are never taken for a stray
    /// draft. Nil, and the check stops, unless exactly one reading of the
    /// field passes. Only once.
    private func aroundInField(_ reading: Reading, for purpose: Purpose) -> (String, String)? {
        guard !rebased, purpose == .swap, !typed.isEmpty else { return nil }
        let shapes: [(String, String)] = ending == .insert
            ? [(typed, draft), (typed, "")]
            : (keepsBehindApart ? [("", typed)] : []) + [(typed, "")]
        var shifted = [reading]
        if let first = reading.after.first {
            shifted.append(Reading(before: reading.before + String(first), after: String(reading.after.dropFirst())))
        }
        var found: [(String, String)] = []
        for (ends, starts) in shapes where !(ends + starts).isEmpty {
            for candidate in shifted {
                let before = candidate.before, after = candidate.after
                guard before.lowercased().hasSuffix(ends.lowercased()),
                      after.lowercased().hasPrefix(starts.lowercased()) else { continue }
                let around = (String(before.dropLast(ends.count)), String(after.dropFirst(starts.count)))
                let fieldCut = (reading.before.count >= Self.window, reading.after.count >= Self.window)
                guard Self.sameText(copy: (self.before, self.after), field: around, fieldCut: fieldCut),
                      !found.contains(where: { $0 == around }) else { continue }
                found.append(around)
            }
        }
        return found.count == 1 ? found[0] : nil
    }

    private mutating func settled(_ reading: Reading, for purpose: Purpose) -> Step {
        switch purpose {
        case .swap:
            let clean = fits(reading, before + typed, after)
            let stray = ending == .insert && fits(reading, before + typed, draft + after)
            let keptBehind = ending == .unmark && keepsBehindApart && fits(reading, before, typed + after)
            switch (clean, stray, keptBehind) {
            case (true, false, false):
                return finish(.clean)
            case (false, true, false):
                strayLeft = draft.unicodeScalars.count
                return move(draft.count, then: .movedPastStray)
            case (false, false, true):
                return move(typed.count, then: .movedPastKept)
            default:
                return finish(.stopped("the field holds something else"))
            }
        case .cleared:
            // A push of the state before an accepted insert reads as a
            // refusal; the field then holds the written text, and a plain
            // insert would put it in twice.
            // A report of exactly the text before, short enough to be whole,
            // is that text, though it may also read as a window cut at a
            // word from the written text after it (`ok` in `ok ok`).
            let unchanged = asBefore(reading)
            let written = fits(reading, before + typed, after), atBefore = fits(reading, before, after)
            // A cut report that fits both (`ok` of `Hi ok` and of `Hi ok ok`,
            // `好.` of `Hi. 好.` and of `Hi. 好.好.`) says neither: no second
            // insert, and no clean either.
            if !unchanged, couldBeWritten(reading), atBefore {
                return finish(.stopped("the field reads the same with the written text and without it"))
            }
            if !unchanged, written { return finish(.clean) }
            guard unchanged || atBefore else {
                return finish(.stopped("the field holds something else after the clearing"))
            }
            phase = .inserting
            return write(.insert(typed))
        case .recovered:
            let atBefore = fits(reading, before, after)
            let written = fits(reading, before + typed, after)
            // A report that fits `before` and that the written text also ends with
            // may be the plain insert cut back to it (at a sentence's or
            // line's start, a word, a window): `Ok.` after `Ok.`, `ok` after
            // `ok`. Saying it was refused would send the user to Paste last,
            // doubling it. In a spaceless script (`好.` after `好.`) no word
            // edge marks the cut, so `fits` misses it and the suffix doesn't.
            if atBefore, couldBeWritten(reading) {
                return finish(.stopped("the field reads the same with the written text and without it"))
            }
            if written { return finish(ending == .plain ? .clean : .refusedAndRecovered) }
            if atBefore { return finish(.refused) }
            return finish(.stopped("the field holds something else after the plain insert"))
        case .movedPastKept:
            return fits(reading, before + typed, after)
                ? finish(.repaired) : finish(.stopped("the move past the kept draft did not land"))
        case .movedPastStray:
            guard fits(reading, before + typed + draft, after) else {
                return finish(.stopped("the move past the stray draft did not land"))
            }
            return deleteBatch()
        case .deleted(let count, let from):
            let left = Self.candidates(in: draft, from: from, after: count).filter {
                fits(reading, before + typed + Self.prefix(draft, scalars: $0), after)
            }
            guard left.count == 1, let found = left.first else {
                return finish(.stopped("the Deletes left something unexpected"))
            }
            strayLeft = found
            return found == 0 ? finish(.repaired) : deleteBatch()
        }
    }

    private mutating func deleteBatch() -> Step {
        // At most one cluster per Delete, so never past the stray draft.
        let count = min(Self.prefix(draft, scalars: strayLeft).count, Self.deleteBatch)
        phase = .deleting(count)
        return write(.delete(count))
    }

    /// A refused write: the host pushed the text before the cursor not
    /// grown and the text after it unchanged. Marked text alone never says
    /// so: its private reading 50 ms after an accepted insert is unmeasured,
    /// and a false refusal would type the text a second time.
    private func refused(_ reading: Reading) -> Bool {
        // A full report equal to the text before the draft is a refusal even
        // where that text already ends with the written words.
        let exact = !typed.isEmpty && before.count < Self.window && reading.before.lowercased() == before.lowercased()
        return Self.endsLike(reading.before, before) && (exact || !Self.endsLike(reading.before, before + typed))
            && Self.startsLike(reading.after, after)
    }

    /// The states a settled reading for `purpose` may show.
    private func states(for purpose: Purpose) -> [(before: String, after: String)] {
        switch purpose {
        case .swap:
            // Each ending's own states (`settled`): the kept-behind state of
            // an `unmarkText` is, for an insert, the clean state one character
            // back, and taking it for one broke every one-character swap.
            return ending == .insert
                ? [(before + typed, after), (before + typed, draft + after)]
                : [(before + typed, after)] + (keepsBehindApart ? [(before, typed + after)] : [])
        case .cleared, .recovered:
            return [(before + typed, after), (before, after)]
        case .deleted(let count, let from):
            return Self.candidates(in: draft, from: from, after: count)
                .map { (before + typed + Self.prefix(draft, scalars: $0), after) }
        case .movedPastStray:
            return [(before + typed + draft, after)]
        case .movedPastKept:
            return [(before + typed, after)]
        }
    }

    /// The states the field held before the write this nudge checks, which
    /// a late report of that write may still show: the place a move started
    /// from, or a batch of Deletes not all applied yet.
    private func earlier(for purpose: Purpose) -> [(before: String, after: String)] {
        switch purpose {
        case .swap, .cleared, .recovered:
            return []
        case .movedPastStray:
            return [(before + typed, draft + after)]
        case .movedPastKept:
            return [(before, typed + after)]
        case .deleted(let count, let from):
            return (max(0, from - count + 1)...max(0, from)).map { (before + typed + Self.prefix(draft, scalars: $0), after) }
        }
    }

    /// The indices of the states in `states(for:)` that `reading` fits.
    private func matching(_ reading: Reading, for purpose: Purpose) -> Set<Int> {
        let states = states(for: purpose)
        return Set(states.indices.filter { fits(reading, states[$0].before, states[$0].after) })
    }

    /// When `reading` is one of those states with the cursor one cluster or
    /// one scalar back, what the nudge's -1 leaves: that state with the
    /// cursor put back. Nil for a reading that already fits a state as it is.
    private func putBack(_ reading: Reading, for purpose: Purpose) -> Reading? {
        guard matching(reading, for: purpose).isEmpty,
              let character = reading.after.first, let scalar = reading.after.unicodeScalars.first else { return nil }
        var rest = String.UnicodeScalarView()
        rest.append(contentsOf: reading.after.unicodeScalars.dropFirst())
        let steps = [(String(character), String(reading.after.dropFirst())), (String(scalar), String(rest))]
        for (step, after) in steps {
            let restored = Reading(before: reading.before + step, after: after, marked: reading.marked)
            if !matching(restored, for: purpose).isEmpty { return restored }
        }
        for state in states(for: purpose) {
            if let restored = Self.joined(reading, splitting: state.before.unicodeScalars.last),
               fits(restored, state.before, state.after) { return restored }
        }
        return nil
    }

    /// A native text view moves one UTF-16 unit back from after an emoji
    /// and reports the halves of the split pair as two U+FFFD, one each side
    /// (Simulator, 2026-12-02). In a cluster of several scalars (ZWJ, skin
    /// tone, flag) the pair split is its last scalar. `reading` with the
    /// halves joined back into `scalar`; nil where it is no such split.
    static func joined(_ reading: Reading, splitting scalar: Unicode.Scalar?) -> Reading? {
        guard let scalar, scalar.value > 0xFFFF,
              reading.before.unicodeScalars.last == "\u{FFFD}", reading.after.unicodeScalars.first == "\u{FFFD}" else { return nil }
        var before = String.UnicodeScalarView(reading.before.unicodeScalars.dropLast())
        before.append(scalar)
        let after = String.UnicodeScalarView(reading.after.unicodeScalars.dropFirst())
        return Reading(before: String(before), after: String(after), marked: reading.marked)
    }

    /// Whether `reading` may show the written text in the field: it fits it,
    /// or, in a spaceless script where no word edge marks a cut (`好.` after
    /// `好.`), the written text ends with what it reports.
    private func couldBeWritten(_ reading: Reading) -> Bool {
        fits(reading, before + typed, after)
            || (!reading.before.isEmpty && (before + typed).lowercased().hasSuffix(reading.before.lowercased()))
    }

    /// Whether a draft kept behind the cursor can be told from the clean
    /// state seen with the nudge's -1: not for a single character (`I`),
    /// where both read `before|I after`. Such a keep is taken as clean.
    private var keepsBehindApart: Bool { typed.count > 1 }

    /// Whether `reading` is the text before the draft exactly and whole,
    /// with the text after it fitting.
    private func asBefore(_ reading: Reading) -> Bool {
        before.count < Self.window && reading.before.lowercased() == before.lowercased()
            && Self.startsLike(reading.after, after)
    }

    private func fits(_ reading: Reading, _ expectedBefore: String, _ expectedAfter: String) -> Bool {
        Self.endsLike(reading.before, expectedBefore) && Self.startsLike(reading.after, expectedAfter)
    }

    // MARK: - Comparing

    /// The stray draft's first `scalars` scalars.
    static func prefix(_ draft: String, scalars: Int) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: draft.unicodeScalars.prefix(scalars))
        return String(view)
    }

    /// How many scalars of the stray draft may be left after `count` Deletes
    /// from `from`: each removes at least one scalar and at most one cluster.
    static func candidates(in draft: String, from: Int, after count: Int) -> [Int] {
        let left = prefix(draft, scalars: from)
        let fewest = max(0, from - left.suffix(count).unicodeScalars.count)
        let most = max(0, from - count)
        return fewest <= most ? Array(fewest...most) : []
    }

    /// Whether the host's text before the cursor is `expected`'s end, case
    /// aside. A report this long, or one cut at a word's start, may be a
    /// window of a longer text: a native text view reports from the current
    /// sentence's start, and Safari, after a move, from a word's start
    /// (`"IS WHAT I WROTE. SO THIS IS WHAT I SAID"`, Simulator, 2026-12-02).
    /// The expected text may itself be such a window.
    static func endsLike(_ reported: String, _ expected: String) -> Bool {
        let reported = reported.lowercased(), expected = expected.lowercased()
        return reported == expected
            || (expected.hasSuffix(reported)
                && (reported.count >= window || (!reported.isEmpty && expected.dropLast(reported.count).last?.isWhitespace == true)))
            || (expected.count >= window && reported.hasSuffix(expected))
    }

    /// The same for the text after the cursor.
    static func startsLike(_ reported: String, _ expected: String) -> Bool {
        let reported = reported.lowercased(), expected = expected.lowercased()
        return reported == expected
            || (expected.hasPrefix(reported)
                && (reported.count >= window || (!reported.isEmpty && expected.dropFirst(reported.count).first?.isWhitespace == true)))
            || (expected.count >= window && reported.hasPrefix(expected))
    }
}

extension DraftCheck.Outcome {
    /// What a check's end teaches: the place (`DraftPlaces`) and the input
    /// session the draft was typed in.
    struct Lesson: Equatable {
        /// The written text went in clean: the place covers fields that work.
        var placeClean = false
        /// The field failed the draft: a failure for the place.
        var placeFailed = false
        /// No more drafts in this input session.
        var endsSession = false
    }

    /// `swappedIn`: a written text replaced the draft. A draft kept as heard
    /// shows nothing about the swap, so it records nothing clean. A check
    /// that stopped or ended unconfirmed teaches the place nothing (the
    /// user may have changed the field), but a field the keyboard could not
    /// read gets no more drafts while the keyboard stays in it.
    func lesson(swappedIn: Bool) -> Lesson {
        switch self {
        case .clean: Lesson(placeClean: swappedIn)
        case .repaired, .refusedAndRecovered, .refused: Lesson(placeFailed: true, endsSession: true)
        case .unconfirmed, .stopped: Lesson(endsSession: true)
        }
    }
}
