import Foundation

/// Whether a posted ⌘V actually put the text in the field. A synthetic paste
/// has no delivery receipt, so the field is read before the paste and again
/// at about 0.15, 0.5 and 1.5 s (a dictation's, once more at about 2.35 s,
/// after its lazily offered text can no longer be read late). Only a field
/// that is still readable and
/// exactly unchanged at the last read counts as missed; anything else is
/// landed or unknown, and unknown says nothing. FluidVoice checks its pastes
/// the same way (altic-dev/FluidVoice); this is our own implementation.
public enum PasteCheck {
    public struct Reading: Equatable, Sendable {
        public var value: String
        public var caret: Int
        public var selectionLength: Int

        public init(value: String, caret: Int, selectionLength: Int) {
            self.value = value
            self.caret = caret
            self.selectionLength = selectionLength
        }
    }

    public enum Verdict: Equatable, Sendable { case landed, missed, unknown }

    /// Sites that draw their own text: a paste shows in the document but
    /// never in the hidden field Accessibility reads, so a read-back there
    /// would call every paste a miss (Google Docs, Sheets and Slides,
    /// measured 2026-12-01; Drawings shares the Slides editor). Only the editors count: Forms on the same host
    /// has plain fields. In an editor the title, find and comment boxes are
    /// readable too, but get the editor's rules (no read-back, no Return
    /// after paste, no draft).
    public static let sitesWithoutFieldText: Set<String> = ["docs.google.com"]
    static let editorPaths = ["/document", "/spreadsheets", "/presentation", "/drawings"]

    /// Whether `page` (host and path, as `BrowserPageURL` reads it) is on
    /// one of `sitesWithoutFieldText`; a subdomain counts as its site.
    public static func drawsOwnText(page: String?) -> Bool {
        guard let page, let host = DraftPlace.host(of: page),
              sitesWithoutFieldText.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return false }
        let start = page.prefix(8).lowercased()
        let scheme = start.hasPrefix("https://") ? 8 : start.hasPrefix("http://") ? 7 : 0
        let path = page.dropFirst(scheme).drop { $0 != "/" }
        return editorPaths.contains { path.hasPrefix($0) }
    }

    /// Delays after the paste for each read.
    static let readDelays: [TimeInterval] = [0.15, 0.5, 1.5]
    /// Above this the field is not read at all: comparing it costs too much.
    static let maxValueLength = 60_000

    /// `after` is nil when the field can't be read or focus moved to another one.
    public static func verdict(before: Reading, after: Reading?, text: String) -> Verdict {
        guard let after else { return .unknown }
        let added = text.utf16.count
        let grewBy = after.value.utf16.count - before.value.utf16.count
        // The length alone could be a same-length edit elsewhere ("draft" →
        // "Draft"), so the text must also sit where the paste put it, and
        // must not have been there already (a selected "hello" pasted over
        // with "hello" proves nothing).
        // Rich editors can substitute spaces and quotes on insertion. These
        // substitutions preserve UTF-16 offsets. Compare both snapshots the
        // same way so restyling an existing selection cannot confirm a paste.
        let expected = typography(text), old = typography(before.value), new = typography(after.value)
        let placed = holds(expected, at: before.caret, in: new) && !holds(expected, at: before.caret, in: old)
        if after.value != before.value, grewBy == added - before.selectionLength, placed { return .landed }
        if after.caret == before.caret + added, added > 0, placed { return .landed }
        if occurrences(of: expected, in: new) > occurrences(of: expected, in: old) { return .landed }
        return after == before ? .missed : .unknown
    }

    private static func typography(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "‘", with: "'").replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
    }

    /// Whether the field's selection offsets index a different text than
    /// its value. Chromium counts a block break (a new paragraph or div) as
    /// nothing there and a <br> as one "\n", a blank line's placeholder
    /// included, while its AXValue writes every block break as "\n" and
    /// drops a blank paragraph between two others (measured in Gmail, Quill,
    /// Tiptap and a contenteditable in Chrome, 2026-12-02). AXStringForRange
    /// shares the offsets' space and fails past its end, so at most three
    /// calls decide it. `string(n)` is AXStringForRange(0, n). Only a value
    /// with a line break can differ; a field that doesn't answer reads as
    /// not differing, and so does one that answers past any end with just
    /// its value (it clamps the range).
    static func offsetsDiffer(value: String, string: (Int) -> String?) -> Bool {
        // The first character whole: a probe of half a surrogate pair may read as no answer.
        let probe = value.unicodeScalars.first?.utf16.count ?? 1
        guard value.utf16.contains(0x0A), string(probe) != nil else { return false }
        let length = value.utf16.count
        guard let whole = string(length), whole == value else { return true }
        // A clamping field answers past its end with just its value.
        return string(length + 1).map { $0 != value } ?? false
    }

    /// Where `offset`, in the field's offsets' space, falls in its value
    /// (UTF-16), given `string`, the offsets' text from 0 up to at least
    /// `offset` (AXStringForRange). Chromium's value writes a block break as
    /// a "\n" its offsets don't count (`offsetsDiffer`), so the two are
    /// walked together, passing over each such "\n" in the value. An offset
    /// at such a "\n" is both a paragraph's end and the next paragraph's
    /// start: the range runs from the end, before the "\n", to the start,
    /// after it, and is empty elsewhere. A caret takes the end
    /// (`AXInserter.caretStartsEmptyLine` tells its line apart), a
    /// selection's first character the start (#247). Nil when the texts
    /// don't line up so.
    static func valueRange(of offset: Int, string: String, value: String) -> ClosedRange<Int>? {
        let offsets = Array(string.utf16), units = Array(value.utf16)
        guard offset >= 0, offset <= offsets.count else { return nil }
        func isBlockBreak(_ index: Int, before unit: UTF16.CodeUnit?) -> Bool {
            index < units.count && units[index] == 0x0A && units[index] != unit
        }
        var index = 0
        for unit in offsets.prefix(offset) {
            while isBlockBreak(index, before: unit) { index += 1 }
            // Two or more blank paragraphs read as one "\n" in the value and
            // one <br> "\n" each in the offsets: the extra ones are passed over.
            if unit == 0x0A, index > 0, units[index - 1] == 0x0A, index == units.count || units[index] != 0x0A {
                continue
            }
            guard index < units.count, units[index] == unit else { return nil }
            index += 1
        }
        var start = index
        let next = offset < offsets.count ? offsets[offset] : nil
        while isBlockBreak(start, before: next) { start += 1 }
        return index...start
    }

    /// A collapsed caret right before a line break, in a field that holds
    /// more than an empty body's lone "\n" (which a draft replaces whole).
    /// In Chromium that offset may also be the start of the paragraph after
    /// it, so a draft there can join the next line (`offsetsAreAmbiguous`).
    static func isBeforeALineBreak(_ reading: Reading) -> Bool {
        guard reading.selectionLength == 0, reading.caret >= 0 else { return false }
        let utf16 = reading.value.utf16
        guard reading.caret < utf16.count, !(utf16.count == 1 && utf16.first == 0x0A) else { return false }
        return utf16[utf16.index(utf16.startIndex, offsetBy: reading.caret)] == 0x0A
    }

    /// `isBeforeALineBreak` where the line break ends a line of text, so the
    /// caret may read as that line's end while it sits on the empty line
    /// below (`AXInserter.caretStartsEmptyLine` tells which).
    static func endsALineOfText(_ reading: Reading) -> Bool {
        guard reading.selectionLength == 0, reading.caret > 0 else { return false }
        let utf16 = reading.value.utf16
        guard reading.caret < utf16.count else { return false }
        let atCaret = utf16.index(utf16.startIndex, offsetBy: reading.caret)
        return utf16[atCaret] == 0x0A && utf16[utf16.index(before: atCaret)] != 0x0A
    }

    private static func holds(_ text: String, at offset: Int, in value: String) -> Bool {
        let units = Array(value.utf16), inserted = Array(text.utf16)
        guard offset >= 0, offset + inserted.count <= units.count else { return false }
        return Array(units[offset..<(offset + inserted.count)]) == inserted
    }

    private static func occurrences(of text: String, in value: String) -> Int {
        guard !text.isEmpty else { return 0 }
        return value.components(separatedBy: text).count - 1
    }
}

#if os(macOS)
import AppKit
import ApplicationServices

extension PasteCheck {
    /// The focused element and what it holds, or nil when it can't be read.
    @MainActor
    static func focusedReading(context: DictationContext, isDraft: Bool) -> (element: AXUIElement, reading: Reading)? {
        guard let element = AXInserter.focusedElement(context: context, isDraft: isDraft) else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.25)
        guard let reading = reading(of: element) else { return nil }
        return (element, reading)
    }

    static func reading(of element: AXUIElement) -> Reading? {
        var countRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &countRef) == .success,
           let count = countRef as? Int, count > maxValueLength { return nil }
        var rangeRef: CFTypeRef?
        guard let value = AXInserter.fieldText(of: element), value.utf16.count <= maxValueLength,
              AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &range) else { return nil }
        return Reading(value: value, caret: range.location, selectionLength: range.length)
    }

    /// Whether a browser page's field can't place a draft exactly: its
    /// offsets don't index its value (`offsetsDiffer`), or the caret sits on
    /// an empty line that reads as the end of the line above
    /// (`AXInserter.caretStartsEmptyLine`; a textarea's caret at a line's
    /// end is not). There, one offset names both the end of a
    /// paragraph and the start of the next, so a swap's selection can take
    /// the paragraph break with it (measured in Gmail, 2026-12-02: the swap
    /// added blank lines, or joined the draft to the next line).
    static func offsetsAreAmbiguous(_ element: AXUIElement, _ reading: Reading) -> Bool {
        if isBeforeALineBreak(reading), AXInserter.caretStartsEmptyLine(element) { return true }
        return offsetsDiffer(value: reading.value) { string(of: element, upTo: $0) }
    }

    /// AXStringForRange(0, `length`): the field's text in its offsets' space.
    static func string(of element: AXUIElement, upTo length: Int) -> String? {
        var whole = CFRange(location: 0, length: length)
        var out: CFTypeRef?
        guard let parameter = AXValueCreate(.cfRange, &whole),
              AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString,
                                                         parameter, &out) == .success else { return nil }
        return out as? String
    }

    /// Reads the field back after the paste, returning as soon as the text is
    /// seen, and returning `missed` only on a certain miss. A key press or click
    /// after the paste makes the result unknown. `delays`
    /// adds reads after `readDelays`, later than the last.
    @MainActor
    static func watch(before: (element: AXUIElement, reading: Reading), context: DictationContext,
                      isDraft: Bool, text: String, postedAt: Date, laterReads delays: [TimeInterval] = []) async -> Verdict {
        for delay in readDelays + delays {
            let wait = postedAt.addingTimeInterval(delay).timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !userActed(since: postedAt) else { return .unknown }
            guard let current = focusedReading(context: context, isDraft: isDraft),
                  CFEqual(current.element, before.element) else { return .unknown }
            let verdict = PasteCheck.verdict(before: before.reading, after: current.reading, text: text)
            guard verdict == .missed else { return verdict }
        }
        Log.insertion.warning("⌘V posted but the field never changed")
        return .missed
    }

    /// A hardware key or click since `date`.
    static func userActed(since date: Date) -> Bool {
        let elapsed = Date().timeIntervalSince(date)
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .leftMouseUp]
        return types.contains { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < elapsed }
    }
}
#endif
