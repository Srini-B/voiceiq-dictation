import Foundation

/// Before a new draft is typed: whether the keyboard's copy of the field
/// (`documentContextBefore/AfterInput`) is the field. The draft, its swap and
/// the check of the swap (`DraftCheck`) are all fitted to that copy, and a
/// stale one made the check take the user's own words after the cursor for
/// a stray draft and delete them.
///
/// Measured in the iOS 27 Simulator (round 8, `scripts/draft-probe/round8.py`,
/// 304 moves): a page in a `WKWebView` that sets the caret by script left the
/// copy stale in every run; every fresh host pushed the copy moved by a -1
/// (Messages, text views and fields, Safari) within 6 to 47 ms (median), and
/// in the stale page the -1's push showed the true caret instead, never the
/// copy's prediction (0 of 22), after which the copy was fresh. A host may
/// first push back the state from before the move; that says nothing. A move
/// that cannot change anything (a -1 at the start) is still pushed, so it
/// confirms nothing. 296 of 304 moves had their push within 250 ms.
///
/// So: one move the copy says will change the field (-1, or +1 where the copy
/// has nothing before the cursor), alone in a turn; a push equal to the copy
/// so moved confirms it. A push of another state is the host's own: the
/// cursor goes back and the copy is confirmed once more from that state.
/// Each move back waits for its own push before anything else is written.
/// Anything else, and no push within `limit`, types no draft. An empty copy
/// needs no move: there is nothing a check could delete.
struct DraftCopyCheck: FieldCheck {
    typealias Reading = DraftCheck.Reading

    enum Outcome: Equatable {
        case confirmed
        case unconfirmed(String)
    }

    /// How long to wait for the move's push.
    static let limit: TimeInterval = 0.25

    private enum Phase {
        case moving
        case waiting
        /// The cursor is being put back; then the outcome, or another round
        /// from the copy the host showed.
        case restoring(then: Outcome?, copy: Reading)
        /// The cursor is put back: waiting for the push that shows it. Safari
        /// applies a move after a later turn's marked text when the draft
        /// follows at once (the cursor ended inside the draft, 2026-12-03).
        case settling(then: Outcome?, copy: Reading)
        case done
    }

    private var copy: Reading
    private var offset = 0
    private var rounds = 0
    private var phase = Phase.moving

    init(copy: Reading) {
        self.copy = Reading(before: copy.before, after: copy.after)
    }

    mutating func start() -> Step {
        copy.before.isEmpty && copy.after.isEmpty ? finish(.confirmed) : move()
    }

    mutating func pushed(_ reading: Reading) -> Step {
        let reading = Reading(before: reading.before, after: reading.after)
        if case .settling(let outcome, let fresh) = phase {
            guard Self.same(reading, fresh) else { return .listen }
            if let outcome { return finish(outcome) }
            copy = fresh
            return move()
        }
        guard case .waiting = phase else { return .listen }
        if Self.same(reading, copy) { return .listen }
        if let expected = Self.moved(copy, by: offset), Self.shows(reading, expected, from: copy) {
            return restore(then: .confirmed, copy: copy)
        }
        // The host's own state, the copy's cursor was not the field's. A
        // move it cannot have made (to an end) can't be told from one that
        // happened, so putting it back could displace the cursor.
        let atEnd = offset < 0 ? reading.before.isEmpty : reading.after.isEmpty
        guard rounds < 2, !atEnd, let fresh = Self.moved(reading, by: -offset) else {
            return finish(.unconfirmed("the field's text is not the keyboard's copy"))
        }
        return restore(then: nil, copy: fresh)
    }

    mutating func elapsed(_ reading: Reading) -> Step {
        switch phase {
        case .waiting:
            return restore(then: .unconfirmed("the field did not report the move"), copy: copy)
        case .settling:
            return finish(.unconfirmed("the field did not report the cursor put back"))
        default:
            return .listen
        }
    }

    mutating func wrote(prior: Reading) -> Step {
        switch phase {
        case .moving:
            phase = .waiting
            return .wait(Self.limit)
        case .restoring(let outcome, let fresh):
            phase = .settling(then: outcome, copy: fresh)
            return .wait(Self.limit)
        case .waiting, .settling, .done:
            return .listen
        }
    }

    static func abandoned(_ reason: String) -> Outcome { .unconfirmed(reason) }

    private mutating func move() -> Step {
        rounds += 1
        offset = copy.before.isEmpty ? 1 : -1
        phase = .moving
        return .write(.move(offset))
    }

    private mutating func restore(then outcome: Outcome?, copy fresh: Reading) -> Step {
        phase = .restoring(then: outcome, copy: fresh)
        return .write(.move(-offset))
    }

    private mutating func finish(_ outcome: Outcome) -> Step {
        phase = .done
        return .done(outcome)
    }

    /// `reading` with the cursor one character back (-1) or on (+1); nil at
    /// that end.
    static func moved(_ reading: Reading, by offset: Int) -> Reading? {
        if offset < 0 {
            guard let last = reading.before.last else { return nil }
            return Reading(before: String(reading.before.dropLast()), after: String(last) + reading.after)
        }
        guard let first = reading.after.first else { return nil }
        return Reading(before: reading.before + String(first), after: String(reading.after.dropFirst()))
    }

    /// The same text around the cursor, allowing a long report (`DraftCheck.window`
    /// or more) to be cut from a longer text. A report cut at a word's start
    /// is not enough here: a stale copy can share a word-cut end with the field.
    static func same(_ reading: Reading, _ expected: Reading) -> Bool {
        func ends(_ reported: String, _ expected: String) -> Bool {
            reported == expected || (reported.count >= DraftCheck.window && expected.hasSuffix(reported))
                || (expected.count >= DraftCheck.window && reported.hasSuffix(expected))
        }
        func starts(_ reported: String, _ expected: String) -> Bool {
            reported == expected || (reported.count >= DraftCheck.window && expected.hasPrefix(reported))
                || (expected.count >= DraftCheck.window && reported.hasPrefix(expected))
        }
        return ends(reading.before, expected.before) && starts(reading.after, expected.after)
    }

    /// Whether `reading` shows `expected`, the copy moved. A native text
    /// view's -1 from after an emoji stops between the halves of its UTF-16
    /// pair and reports each half as a character (Simulator, 2026-12-02).
    private static func shows(_ reading: Reading, _ expected: Reading, from copy: Reading) -> Bool {
        if same(reading, expected) { return true }
        guard let pair = copy.before.last, pair.utf16.count > 1,
              reading.before.count == copy.before.count, reading.after.count == copy.after.count + 1 else { return false }
        return same(Reading(before: String(reading.before.dropLast()), after: String(reading.after.dropFirst())),
                    Reading(before: String(copy.before.dropLast()), after: copy.after))
    }
}
