import Foundation

/// Where a draft sits in a field's text, in UTF-16 units (the unit
/// Accessibility and UIKit report ranges in), and the exact text it holds.
public struct DraftSpan: Equatable, Sendable {
    public var location: Int
    public var text: String

    public init(location: Int, text: String) {
        self.location = location
        self.text = text
    }

    public var length: Int { text.utf16.count }
    public var end: Int { location + length }

    /// Whether `value` holds exactly the draft at its location.
    public func isIntact(in value: String) -> Bool {
        replacing(in: value, with: "") != nil
    }

    /// The draft's text as `value` holds it at its location. A field may
    /// read a pasted space back as a no-break space (Gmail in Chrome does),
    /// so a space and U+00A0 match each other; every other unit must be the
    /// same. Nil when the draft is not there.
    public func held(in value: String) -> String? {
        let units = Array(value.utf16)
        guard location >= 0, end <= units.count else { return nil }
        let found = units[location..<end]
        guard Self.matches(found, text.utf16) else { return nil }
        return String(decoding: found, as: UTF16.self)
    }

    /// Whether two texts are the same but for a space read back as U+00A0.
    public static func matches<A: Collection, B: Collection>(_ a: A, _ b: B) -> Bool
        where A.Element == UTF16.CodeUnit, B.Element == UTF16.CodeUnit {
        func isSpace(_ unit: UTF16.CodeUnit) -> Bool { unit == 0x20 || unit == 0xA0 }
        return a.count == b.count && zip(a, b).allSatisfy { $0 == $1 || (isSpace($0) && isSpace($1)) }
    }

    /// What took the draft's place when `new` is `old` changed only inside
    /// the draft, and that text is `written` but for its whitespace. Safari's
    /// rich page fields write a pasted "\n\n" as paragraphs and read back
    /// an extra line break (measured 2026-12-01), so the written text landed
    /// though it doesn't read as itself. Line breaks alone after the draft
    /// may read back otherwise too: Gmail in Chrome drops the empty line
    /// below from its value once the written text adds a paragraph above it
    /// (#247). Nil otherwise.
    public func replacement(from old: String, to new: String, loosely written: String) -> String? {
        guard isIntact(in: old) else { return nil }
        let before = Array(old.utf16), after = Array(new.utf16)
        var tail = before.count - end
        if !after.suffix(tail).elementsEqual(before[end...]), before[end...].allSatisfy({ $0 == 0x0A }) {
            tail = min(tail, after.reversed().prefix { $0 == 0x0A }.count)
        }
        guard after.count >= location + tail,
              after[..<location].elementsEqual(before[..<location]),
              after.suffix(tail).elementsEqual(before.suffix(tail)) else { return nil }
        let found = String(decoding: after[location..<(after.count - tail)], as: UTF16.self)
        func words(_ text: String) -> [Substring] {
            text.split(whereSeparator: { $0.isWhitespace })
        }
        let foundWords = words(found)
        return !foundWords.isEmpty && foundWords == words(written) ? found : nil
    }

    /// `value` with the draft replaced by `replacement`. Nil when the draft
    /// does not fit `value` at its location.
    public func replacing(in value: String, with replacement: String) -> String? {
        var units = Array(value.utf16)
        guard location >= 0, end <= units.count,
              units[location..<end].elementsEqual(text.utf16) else { return nil }
        units.replaceSubrange(location..<end, with: Array(replacement.utf16))
        return String(decoding: units, as: UTF16.self)
    }

    /// The selection after the draft became `replacementLength` units long:
    /// one before the draft stays, one after it moves with it, and one that
    /// touched it goes to the end of the new text.
    public func selection(_ selection: (location: Int, length: Int), afterReplacingWith replacementLength: Int)
        -> (location: Int, length: Int) {
        if selection.location + selection.length <= location { return selection }
        if selection.location >= end {
            return (selection.location + replacementLength - length, selection.length)
        }
        return (location + replacementLength, 0)
    }

    /// The text around the draft, with the draft taken out, for fitting the
    /// written text where the draft was.
    public func surrounding(in value: String) -> SurroundingText? {
        guard let without = replacing(in: value, with: "") else { return nil }
        return SurroundingText(value: without, selectionLocation: location, selectionLength: 0)
    }
}

/// The one contiguous change that turns `old` into `new`: the longest
/// common start and end are kept, the rest is the edit. Two changes in far
/// apart places read as one edit spanning both, which only ever makes a
/// draft between them count as touched.
public struct FieldEdit: Equatable, Sendable {
    public var location: Int
    public var removed: Int
    public var inserted: String

    public init(location: Int, removed: Int, inserted: String) {
        self.location = location
        self.removed = removed
        self.inserted = inserted
        earliest = location
    }

    public init?(from old: String, to new: String) {
        let a = Array(old.utf16), b = Array(new.utf16)
        guard a != b else { return nil }
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
            suffix += 1
        }
        location = prefix
        removed = a.count - prefix - suffix
        inserted = String(decoding: b[prefix..<(b.count - suffix)], as: UTF16.self)
        // The same change read from the end first: with repeated text
        // ("Hello Hello " → "Hello ") it can sit further left, and which
        // copy changed can't be told.
        var endFirst = 0
        while endFirst < a.count, endFirst < b.count, a[a.count - 1 - endFirst] == b[b.count - 1 - endFirst] {
            endFirst += 1
        }
        earliest = max(0, min(prefix, a.count - endFirst - removed))
    }

    /// The leftmost place the same change could have been made; equal to
    /// `location` when the change can only be in one place.
    public var earliest: Int

    public var insertedLength: Int { inserted.utf16.count }
}

/// Every draft in one field, followed through each change to the field. A
/// draft is one dictation's own text: an edit before it moves it, an edit
/// after it leaves it, and an edit that touches it makes it the user's
/// text, so it is dropped and never replaced. Each dictation swaps only its
/// own draft; earlier dictations' text, already written or still a draft,
/// and anything the user typed are never written over.
public struct DraftLedger: Equatable, Sendable {
    public private(set) var value: String
    public private(set) var drafts: [UUID: DraftSpan] = [:]
    /// Why each dropped draft was dropped, read from the change that touched
    /// it: `edited` when part of it is still there, `deleted` when the change
    /// took all of it or can't be placed.
    public private(set) var losses: [UUID: Loss] = [:]

    public enum Loss: Equatable, Sendable {
        case edited, deleted
    }

    /// Where an edited draft's text is now: the draft and the edit that
    /// touched it, followed until a change takes all of it (`deleted`).
    private var remnants: [UUID: Remnant] = [:]

    private struct Remnant: Equatable, Sendable {
        var location: Int
        var length: Int
        var end: Int { location + length }
    }

    public init(value: String) {
        self.value = value
    }

    /// The field now reads `new`, changed by someone else (the user, the
    /// app): the change is read as one edit (`FieldEdit`).
    public mutating func observe(_ new: String) {
        guard let edit = FieldEdit(from: value, to: new) else { return }
        apply(edit, giving: new)
    }

    /// This dictation put `text` in at `location`, over `selected` units,
    /// and the field now reads `new`. The draft is recorded only when that
    /// is exactly the change, as the field holds it (`DraftSpan.held`);
    /// otherwise the change is read as someone else's and nil is returned.
    /// An empty Gmail body reads as a lone line break that the first insert
    /// replaces (seen on the Mac; Chromium on Linux does it on any empty
    /// line): a draft that took an empty line's line break counts.
    public mutating func add(_ id: UUID, text: String, at location: Int, over selected: Int,
                             landedIn new: String) -> DraftSpan? {
        let units = Array(value.utf16)
        let onEmptyLine = selected == 0 && location >= 0 && location < units.count && units[location] == 0x0A
            && (location == 0 || units[location - 1] == 0x0A)
            && new.utf16.count == units.count - 1 + text.utf16.count
        let over = onEmptyLine ? 1 : selected
        guard !text.isEmpty, location >= 0, selected >= 0, value.utf16.count >= location + over,
              let landed = DraftSpan(location: location, text: text).held(in: new),
              DraftSpan(location: location, text: Self.slice(value, location, over)).replacing(in: value, with: landed) == new
        else {
            observe(new)
            return nil
        }
        apply(FieldEdit(location: location, removed: over, inserted: landed), giving: new)
        let added = DraftSpan(location: location, text: landed)
        drafts[id] = added
        return added
    }

    /// This dictation's draft became `written` and the field now reads
    /// `new`. The other drafts move by exactly that change, so the swap of
    /// one dictation never shifts another onto the wrong text. When the
    /// field reads something else (the app adjusted the text), the change is
    /// read as an edit like any other.
    public mutating func replace(_ id: UUID, with written: String, landedIn new: String) {
        guard let span = drafts.removeValue(forKey: id) else { return observe(new) }
        if span.replacing(in: value, with: written) == new {
            apply(FieldEdit(location: span.location, removed: span.length, inserted: written), giving: new)
        } else {
            observe(new)
        }
    }

    private mutating func apply(_ edit: FieldEdit, giving new: String) {
        value = new
        let delta = edit.insertedLength - edit.removed
        for (id, remnant) in remnants {
            switch Self.meets(edit, remnant.location, remnant.end) {
            case .before: remnants[id]?.location += delta
            case .after: continue
            case .takesAll:
                remnants[id] = nil
                losses[id] = .deleted
            case .edits(let start, let end): remnants[id] = Remnant(location: start, length: end - start)
            }
        }
        for (id, span) in drafts {
            switch Self.meets(edit, span.location, span.end) {
            case .before, .after:
                var moved = span
                if edit.location + edit.removed <= span.location { moved.location += delta }
                if moved.isIntact(in: new) { drafts[id] = moved } else { drop(id, .deleted) }
            case .takesAll: drop(id, .deleted)
            case .edits(let start, let end):
                // It touched the draft: the text is the user's now.
                drop(id, .edited)
                remnants[id] = Remnant(location: start, length: end - start)
            }
        }
    }

    private enum Meeting: Equatable {
        case before, after, takesAll
        /// Part of the stretch is left; `start..<end` holds it and the change, after it.
        case edits(start: Int, end: Int)
    }

    /// How `edit` meets the stretch `location..<end`. With repeated text the
    /// change could sit anywhere from `edit.earliest` (`FieldEdit`): when one
    /// of those places takes all of the stretch, it counts as taken.
    private static func meets(_ edit: FieldEdit, _ location: Int, _ end: Int) -> Meeting {
        let editEnd = edit.location + edit.removed
        // An insert at the stretch's first character counts as before it.
        if editEnd <= location { return .before }
        if edit.earliest >= end { return .after }
        if edit.earliest <= location, editEnd >= end, edit.removed >= end - location { return .takesAll }
        let start = min(location, edit.earliest)
        return .edits(start: start, end: max(end, editEnd) + edit.insertedLength - edit.removed)
    }

    private mutating func drop(_ id: UUID, _ loss: Loss) {
        drafts[id] = nil
        losses[id] = loss
    }

    private static func slice(_ value: String, _ location: Int, _ length: Int) -> String {
        let units = Array(value.utf16)
        return String(decoding: units[location..<(location + length)], as: UTF16.self)
    }

    /// This dictation's draft, if it is still exactly there.
    public func draft(_ id: UUID) -> DraftSpan? { drafts[id] }

    /// Why this dictation's draft was dropped, if a change dropped it.
    public func loss(_ id: UUID) -> Loss? { losses[id] }

    /// Forgets a draft: swapped, kept, or ended.
    public mutating func remove(_ id: UUID) {
        drafts[id] = nil
        losses[id] = nil
        remnants[id] = nil
    }
}
