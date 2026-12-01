import Foundation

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
/// - Only the last push of a move is true (Safari's first is stale); a move
///   past the end of the text is ignored silently; one Delete removes what
///   the host chooses (Safari: one scalar of a Tamil cluster); hosts report
///   100 to 300 characters around the cursor; an upper-casing field shows
///   the draft upper-cased.
///
/// Anything else unexpected stops the check: the field keeps what it has.
struct DraftCheck {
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
        /// Something else changed the field, or the host stopped reporting.
        case stopped(String)
    }

    enum Step: Equatable {
        /// Make the write alone in a turn, then call `wrote()`.
        case write(Write)
        /// Wait this long: `pushed` for each report, `elapsed` at the end.
        case wait(TimeInterval)
        /// Keep waiting as before.
        case listen
        case done(Outcome)
    }

    /// How the draft ended.
    enum Ending: Equatable {
        /// An insert over the marked draft: the written text, or the draft's
        /// own text kept as heard.
        case insert
        /// `unmarkText`: the draft stays as heard.
        case unmark
    }

    struct Timing: Equatable {
        /// How long after the write a refused insert's push may come.
        var refusal: TimeInterval = 0.05
        /// Between the nudge's -1 and +1.
        var nudgeGap: TimeInterval = 0
        /// How long to wait for the first push after a move.
        var firstPush: TimeInterval = 0.3
        /// How long no push must come after the last one: Safari's second
        /// push comes 10 to 25 ms after its first.
        var quiet: TimeInterval = 0.05
    }

    /// Pushes after one move before the latest is read without waiting.
    static let mostPushes = 8
    /// The most Deletes in one turn.
    static let deleteBatch = 100
    /// A report this long may be a window cut from a longer text.
    static let window = 64

    private let before: String
    private let after: String
    /// What the ending write leaves before the cursor, after `before`.
    private let typed: String
    /// The marked text the write ended.
    private let draft: String
    private let ending: Ending
    let timing: Timing

    private enum Phase {
        case refusal
        case clearing, unmarking, inserting
        /// The nudge's -1 is written or about to be.
        case minus(Purpose)
        /// Its +1, or another move, whose pushes are counted.
        case settling(Purpose)
        case deleting(Int)
        case done
    }

    /// What a settled reading is for.
    private enum Purpose: Equatable {
        case swap
        case recovered
        case movedPastStray
        case movedPastKept
        /// After `count` Deletes, with `from` scalars of the stray draft left before them.
        case deleted(count: Int, from: Int)
    }

    private var phase = Phase.refusal
    private var pushes = 0
    private var last: Reading?
    private var writing = false

    init(before: String, after: String, typed: String, draft: String, ending: Ending, timing: Timing = Timing()) {
        self.before = before
        self.after = after
        self.typed = typed
        self.draft = draft
        self.ending = ending
        self.timing = timing
    }

    /// Right after the write that ended the draft, in the same turn.
    mutating func start() -> Step {
        .wait(timing.refusal)
    }

    /// The host reported its text (`textDidChange`).
    mutating func pushed(_ reading: Reading) -> Step {
        guard !writing else { return .listen }
        switch phase {
        case .refusal:
            return refused(reading) ? recover() : .listen
        case .settling(let purpose):
            pushes += 1
            last = reading
            // A host that keeps pushing: its latest state is as true as any.
            return pushes >= Self.mostPushes ? settled(reading, for: purpose) : .wait(timing.quiet)
        default:
            return .listen
        }
    }

    /// The last wait ended; `reading` is what the proxy reads now.
    mutating func elapsed(_ reading: Reading) -> Step {
        guard !writing else { return .listen }
        switch phase {
        case .refusal:
            return refused(reading) ? recover() : nudge(.swap)
        case .minus(let purpose):
            phase = .settling(purpose)
            return write(.move(1))
        case .settling(let purpose):
            guard pushes > 0, let last else { return finish(.stopped("the host reported nothing")) }
            return settled(last, for: purpose)
        default:
            return .listen
        }
    }

    /// The last `.write` was made.
    mutating func wrote() -> Step {
        writing = false
        switch phase {
        case .clearing:
            phase = .unmarking
            return write(.unmark)
        case .unmarking:
            phase = .inserting
            return write(.insert(typed))
        case .inserting:
            return nudge(.recovered)
        case .minus:
            return .wait(timing.nudgeGap)
        case .settling:
            pushes = 0
            last = nil
            return .wait(timing.firstPush)
        case .deleting(let count):
            return nudge(.deleted(count: count, from: strayLeft))
        case .refusal, .done:
            return .listen
        }
    }

    // MARK: - Steps

    private mutating func write(_ write: Write) -> Step {
        writing = true
        return .write(write)
    }

    private mutating func finish(_ outcome: Outcome) -> Step {
        phase = .done
        return .done(outcome)
    }

    private mutating func recover() -> Step {
        phase = .clearing
        return write(.clearMarked)
    }

    private mutating func nudge(_ purpose: Purpose) -> Step {
        phase = .minus(purpose)
        return write(.move(-1))
    }

    /// Scalars of the stray draft still in the field.
    private var strayLeft = 0

    private mutating func settled(_ reading: Reading, for purpose: Purpose) -> Step {
        switch purpose {
        case .swap:
            let clean = fits(reading, before + typed, after)
            let stray = ending == .insert && fits(reading, before + typed, draft + after)
            let keptBehind = ending == .unmark && fits(reading, before, typed + after)
            switch (clean, stray, keptBehind) {
            case (true, false, false):
                return finish(.clean)
            case (false, true, false):
                strayLeft = draft.unicodeScalars.count
                phase = .settling(.movedPastStray)
                return write(.move(draft.count))
            case (false, false, true):
                phase = .settling(.movedPastKept)
                return write(.move(typed.count))
            default:
                return finish(.stopped("the field holds something else"))
            }
        case .recovered:
            if fits(reading, before + typed, after) { return finish(.refusedAndRecovered) }
            if fits(reading, before, after) { return finish(.refused) }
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
    /// grown, or still holds marked text.
    private func refused(_ reading: Reading) -> Bool {
        if let marked = reading.marked, !marked.isEmpty { return true }
        return Self.endsLike(reading.before, before) && !Self.endsLike(reading.before, before + typed)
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
    /// aside. A report this long may be cut from a longer text, and the
    /// expected text may itself be such a window.
    static func endsLike(_ reported: String, _ expected: String) -> Bool {
        let reported = reported.lowercased(), expected = expected.lowercased()
        return reported == expected
            || (reported.count >= window && expected.hasSuffix(reported))
            || (expected.count >= window && reported.hasSuffix(expected))
    }

    /// The same for the text after the cursor.
    static func startsLike(_ reported: String, _ expected: String) -> Bool {
        let reported = reported.lowercased(), expected = expected.lowercased()
        return reported == expected
            || (reported.count >= window && expected.hasPrefix(reported))
            || (expected.count >= window && reported.hasPrefix(expected))
    }
}
