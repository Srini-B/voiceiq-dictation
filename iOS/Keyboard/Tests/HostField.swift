import UIKit

/// A text field and the keyboard's view of it, which can disagree, as
/// measured in the iOS 27 Simulator (Messages, its search field, a SwiftUI
/// text field, 2026-11-28; `activities/2026-11-28-iphone-draft-swap-by-insert.md`).
///
/// `string` is the host's text. The host gets the calls of one turn as one
/// batch (`endTurn`) and applies its insertions, deletions and cursor moves
/// first, then new marked text, then `unmarkText`, whatever order they were
/// called in. An insert or new marked text replaces marked text; Delete on
/// marked text removes all of it.
///
/// What the proxy answers comes from a copy the keyboard's process edits
/// call by call: it leaves marked text out of the context until it is
/// unmarked, and Delete takes one character from it. The host sends its own
/// text only after a change made on its side (`hostDid`), never after the
/// keyboard's writes, so after a batch the host applied differently the copy
/// shows a field that isn't there.
final class HostField: NSObject, UITextDocumentProxy {
    private struct Text {
        var characters: [Character]
        var cursor: Int
        var selected = 0
        var marked: Range<Int>?

        mutating func insert(_ string: String) {
            let range = marked ?? cursor..<(cursor + selected)
            characters.replaceSubrange(range, with: string)
            cursor = range.lowerBound + string.count
            selected = 0
            marked = nil
        }

        mutating func mark(_ string: String) {
            let range = marked ?? cursor..<(cursor + selected)
            characters.replaceSubrange(range, with: string)
            marked = string.isEmpty ? nil : range.lowerBound..<(range.lowerBound + string.count)
            cursor = range.lowerBound + string.count
            selected = 0
        }

        mutating func deleteOne(scalar: Bool = false) {
            marked = nil
            if selected > 0 {
                characters.removeSubrange(cursor..<(cursor + selected))
                selected = 0
            } else if cursor > 0 {
                // Safari takes one scalar of a Tamil cluster per Delete.
                let scalars = characters[cursor - 1].unicodeScalars
                if scalar, scalars.count > 1 {
                    var view = String.UnicodeScalarView()
                    view.append(contentsOf: scalars.dropLast())
                    characters[cursor - 1] = Character(String(view))
                } else {
                    characters.remove(at: cursor - 1)
                    cursor -= 1
                }
            }
        }

        mutating func deleteAsHost(scalar: Bool) {
            guard let range = marked else { return deleteOne(scalar: scalar) }
            characters.removeSubrange(range)
            cursor = range.lowerBound
            marked = nil
        }

        mutating func move(by offset: Int) {
            marked = nil
            let target = (offset < 0 ? cursor : cursor + selected) + offset
            // A move past either end is ignored silently (Safari).
            guard (0...characters.count).contains(target) else { return }
            cursor = target
            selected = 0
        }

        var after: String { String(characters[(cursor + selected)...]) }

        var before: String {
            guard let marked, marked.upperBound <= cursor else { return String(characters[..<cursor]) }
            return String(characters[..<marked.lowerBound]) + String(characters[marked.upperBound..<cursor])
        }
    }

    private enum Edit {
        case insert(String)
        case delete
        case move(Int)
    }

    private var host: Text
    private var copy: Text
    private var edits: [Edit] = []
    private var unmarks = false
    private var marks: String?

    init(_ text: String) {
        host = Text(characters: Array(text), cursor: text.count)
        copy = host
    }

    /// The host's text, as the user sees it.
    var string: String { String(host.characters) }
    /// The host's marked text, which it draws underlined.
    var marked: String? { host.marked.map { String(host.characters[$0]) } }
    /// A host that makes marked text plain as soon as it gets it, without
    /// telling the keyboard, with the cursor left before it (a page field
    /// whose script rewrites its value on every change).
    var commitsMarkedText = false
    /// With `commitsMarkedText`: the cursor stays after the text it made
    /// plain.
    var leavesCursorAfterCommit = false
    /// A host that refuses every insert (a delegate that returns false, a
    /// length limit). It pushes its state right after, marked text and all.
    var refusesInserts = false
    /// A host that refuses only an insert over marked text, and takes a
    /// plain one.
    var refusesInsertsOverMarkedText = false
    /// How many characters around the cursor the host reports (Safari 100).
    var window: Int?
    /// Safari after a move: the text around the cursor cut to this many
    /// characters each side, at a word's edge.
    var wordWindow: Int?
    /// A native text view: the text before the cursor from the start of
    /// the current sentence only.
    var reportsSentence = false
    /// A host that reports its text after every cursor move of the
    /// keyboard's, as every measured host did. Off, the keyboard learns
    /// nothing after a move, as in the tests written before the check.
    var reportsMoves = false
    /// Safari: the first report after a move is the state before it; the
    /// true one follows.
    var reportsStaleFirst = false
    /// Safari: one Delete takes one scalar of a cluster.
    var deletesScalars = false
    /// A page field that upper-cases its text on every change.
    var upperCases = false
    /// What the host reported, oldest first, not yet read
    /// (`takeReport`): each is a `textDidChange` with the context in it.
    private var reports: [(reading: DraftCheck.Reading, at: TimeInterval, copy: Text?)] = []
    /// The test's clock, in seconds; a report arrives `reportDelay` after
    /// the turn that caused it.
    var now: TimeInterval = 0
    /// How long after its turn a report arrives; the argument is the turn's
    /// cursor move, nil for a turn without one.
    var reportDelay: (Int?) -> TimeInterval = { _ in 0.005 }
    /// A native text view: a -1 from after an emoji stops between the halves
    /// of its UTF-16 pair, and the report shows each half as a character. In
    /// a cluster of several scalars (ZWJ, skin tone, flag) it splits the last
    /// one (assumed from the single emoji; unmeasured).
    var splitsPairs = false
    /// A host that first pushes back the keyboard's own copy after a move,
    /// this long after the turn, before its true report (Safari).
    var echoesCopy: TimeInterval?
    /// A proxy whose copy holds only `window` characters each side of the
    /// cursor, so Deletes can empty it (Safari after 100 Deletes).
    var copyKeepsWindow = false
    /// A host whose proxy still reads the marked text after an accepted
    /// insert (unmeasured at 50 ms; round 6 read nil at 400 ms).
    var readsStaleMarkedText = false
    /// A host that reports its state from before `unmarkText` right after it.
    var reportsStaleUnmark = false
    /// A host whose pushes reach the keyboard's copy only when they arrive,
    /// not in the turn that caused them (a refusal pushed after 50 ms).
    var pushesLate = false
    /// A host that reports its state from before an accepted insert right
    /// after it (assumed; no host was measured sending it).
    var reportsStaleInsert = false
    private var lastMarked: String?

    /// The run loop turn ends: the host gets the keyboard's calls of this turn.
    func endTurn() {
        let start = host
        var refused = false, moved = false, inserted = false
        let offset: Int?
        for edit in edits {
            switch edit {
            case .insert(let string):
                if refusesInserts || (refusesInsertsOverMarkedText && host.marked != nil) {
                    refused = true
                } else {
                    host.insert(string)
                    inserted = true
                }
            case .delete: host.deleteAsHost(scalar: deletesScalars)
            case .move(let offset):
                // In a refusing field, a move while the host holds marked
                // text takes the word before it in again (round 5: `HiHi `).
                if refusesInserts || refusesInsertsOverMarkedText, let range = host.marked, range.upperBound <= host.cursor, range.lowerBound >= 2 {
                    host.marked = nil
                    host.characters.insert(contentsOf: host.characters[(range.lowerBound - 2)..<range.lowerBound], at: range.lowerBound)
                    host.cursor += 2
                }
                host.move(by: offset)
                moved = true
                lastOffset = offset
            }
        }
        if let marks { host.mark(marks) }
        if unmarks {
            if commitsMarkedText, let range = host.marked { host.cursor = range.lowerBound }
            host.marked = nil
        }
        if commitsMarkedText, let range = host.marked {
            host.marked = nil
            if marks != nil, !leavesCursorAfterCommit { host.cursor = range.lowerBound }
        }
        if upperCases { host.characters = host.characters.map { Character($0.uppercased()) } }
        let unmarked = unmarks
        edits = []
        unmarks = false
        marks = nil
        offset = moved ? lastOffset : nil
        defer { copyBeforeTurn = copy }
        if refused { report(host, marked: host.marked.map { String(host.characters[$0]) }, move: nil) }
        if reportsStaleInsert, inserted, start.marked != nil {
            var stale = start
            if let range = start.marked { stale.characters.removeSubrange(range); stale.cursor = range.lowerBound }
            stale.marked = nil
            report(stale, marked: nil, move: nil)
        }
        if unmarked && reportsStaleUnmark {
            var stale = start
            stale.marked = nil
            if let range = start.marked { stale.characters.removeSubrange(range); stale.cursor = range.lowerBound }
            report(stale, marked: nil, move: nil)
        }
        if moved, let echo = echoesCopy {
            reports.append((context(of: copyBeforeTurn), now + echo, nil))
            reports.sort { $0.at < $1.at }
        }
        if moved && reportsMoves {
            if reportsStaleFirst { report(start, marked: nil, move: offset) }
            report(host, marked: nil, move: offset)
        }
    }

    private var lastOffset: Int?
    /// The keyboard's copy as the last turn left it: what `echoesCopy` pushes.
    private lazy var copyBeforeTurn = copy

    /// The host pushes `state`: the keyboard's copy becomes it.
    private func report(_ state: Text, marked: String?, move: Int?) {
        let current = copy
        copy = state
        if copyKeepsWindow, let window {
            let low = max(0, copy.cursor - window), high = min(copy.characters.count, copy.cursor + window)
            copy.characters = Array(copy.characters[low..<high])
            copy.cursor -= low
            copy.marked = copy.marked.flatMap { range in
                range.lowerBound >= low && range.upperBound <= high ? (range.lowerBound - low)..<(range.upperBound - low) : nil
            }
        }
        var reading = DraftCheck.Reading(before: documentContextBeforeInput ?? "",
                                         after: documentContextAfterInput ?? "", marked: marked)
        if splitsPairs, move == -1, let cluster = reading.after.first, let last = cluster.unicodeScalars.last,
           last.value > 0xFFFF {
            var before = String.UnicodeScalarView(reading.before.unicodeScalars)
            before.append(contentsOf: cluster.unicodeScalars.dropLast())
            reading = DraftCheck.Reading(before: String(before) + "\u{FFFD}",
                                         after: "\u{FFFD}" + reading.after.dropFirst(), marked: marked)
        }
        reports.append((reading, now + reportDelay(move), pushesLate ? copy : nil))
        reports.sort { $0.at < $1.at }
        if pushesLate { copy = current }
    }

    /// The oldest report that has arrived by `deadline`, and its time.
    func takeReport(by deadline: TimeInterval = .infinity) -> (reading: DraftCheck.Reading, at: TimeInterval)? {
        guard let first = reports.first, first.at <= deadline else { return nil }
        reports.removeFirst()
        if let pushed = first.copy { copy = pushed }
        return (first.reading, first.at)
    }

    /// What the proxy reads now, its private marked text included.
    var reading: DraftCheck.Reading {
        let marked = copy.marked.map { String(copy.characters[$0]) }
        return DraftCheck.Reading(before: documentContextBeforeInput ?? "", after: documentContextAfterInput ?? "",
                                  marked: readsStaleMarkedText ? marked ?? lastMarked : marked)
    }

    /// The user or the host changes the field without the keyboard. The host
    /// then reports its text, marked text included, and the copy is that text.
    func hostDid(_ change: (HostField) -> Void) {
        endTurn()
        change(self)
        copy = host
        copy.marked = nil
        reports.append((DraftCheck.Reading(before: documentContextBeforeInput ?? "", after: documentContextAfterInput ?? ""), now, nil))
    }

    /// A page's script puts the cursor at `offset` and tells the keyboard
    /// nothing: its copy keeps the old cursor (the zoo's `WKWebView`,
    /// round 8).
    func scriptMovesCursor(to offset: Int) {
        endTurn()
        host.cursor = offset
    }

    /// For `hostDid`: text after the cursor, which stays where it is.
    func insertAfterCursor(_ text: String) {
        host.characters.insert(contentsOf: text, at: host.cursor)
    }

    /// For `hostDid`: the user selects the last occurrence of `word`.
    func select(_ word: String) {
        guard let range = string.range(of: word, options: .backwards) else { return }
        host.cursor = string.distance(from: string.startIndex, to: range.lowerBound)
        host.selected = word.count
        host.marked = nil
    }

    /// For `hostDid`: Send. The field is empty afterwards.
    func send() {
        host = Text(characters: [], cursor: 0)
    }

    // MARK: - UITextDocumentProxy, answered from the copy

    var documentContextBeforeInput: String? { context(of: copy).before }
    var documentContextAfterInput: String? { context(of: copy).after }

    private func context(of text: Text) -> DraftCheck.Reading {
        var before = window.map { String(text.before.suffix($0)) } ?? text.before
        if let wordWindow, before.count > wordWindow {
            let cut = before.suffix(wordWindow)
            before = String(cut.drop { !$0.isWhitespace }.drop { $0.isWhitespace })
        }
        if reportsSentence, let end = before.dropLast().lastIndex(where: { ".!?".contains($0) }) {
            before = String(before[before.index(after: end)...].drop { $0.isWhitespace })
        }
        var after = String(text.characters[(text.cursor + text.selected)...])
        after = window.map { String(after.prefix($0)) } ?? after
        if let wordWindow, after.count > wordWindow, let end = after.prefix(wordWindow).lastIndex(where: \.isWhitespace) {
            after = String(after[..<end])
        }
        return DraftCheck.Reading(before: before, after: after)
    }
    var selectedText: String? {
        copy.selected > 0 ? String(copy.characters[copy.cursor..<(copy.cursor + copy.selected)]) : nil
    }
    var documentInputMode: UITextInputMode? { nil }
    let documentIdentifier = UUID()
    var hasText: Bool { !copy.characters.isEmpty }

    func insertText(_ text: String) {
        copy.insert(text)
        edits.append(.insert(text))
    }

    func deleteBackward() {
        copy.deleteOne(scalar: deletesScalars)
        edits.append(.delete)
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        copy.move(by: offset)
        edits.append(.move(offset))
    }

    func setMarkedText(_ markedText: String, selectedRange: NSRange) {
        if !markedText.isEmpty { lastMarked = markedText }
        copy.mark(markedText)
        marks = markedText
    }

    func unmarkText() {
        copy.marked = nil
        unmarks = true
    }
}
