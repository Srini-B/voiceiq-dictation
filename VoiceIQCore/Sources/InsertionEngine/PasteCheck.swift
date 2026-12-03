import Foundation

public extension Notification.Name {
    /// A ⌘V was posted but the field it aimed at never changed; `object` is
    /// the text, now on the clipboard.
    static let voiceIQPasteMissed = Notification.Name("io.blue.voiceiq.paste-missed")
}

/// Whether a posted ⌘V actually put the text in the field. A synthetic paste
/// has no delivery receipt, so the field is read before the paste and again
/// at about 0.15, 0.5 and 1.5 s. Only a field that is still readable and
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
        let placed = holds(text, at: before.caret, in: after.value) && !holds(text, at: before.caret, in: before.value)
        if after.value != before.value, grewBy == added - before.selectionLength, placed { return .landed }
        if after.caret == before.caret + added, added > 0, placed { return .landed }
        if occurrences(of: text, in: after.value) > occurrences(of: text, in: before.value) { return .landed }
        return after == before ? .missed : .unknown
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
    static func focusedReading() -> (element: AXUIElement, reading: Reading)? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focused = focusedRef, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeDowncast(focused as AnyObject, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, 0.25)
        guard !PasswordField.contains(element), let reading = reading(of: element) else { return nil }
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

    /// Reads the field back after the paste, returning as soon as the text is
    /// seen, and calls `missed` only on a certain miss. A key press or click
    /// after the paste makes the result unknown, so nothing is said.
    @MainActor
    static func watch(element: AXUIElement, before: Reading, text: String, postedAt: Date,
                      missed: @MainActor () -> Void) async -> Verdict {
        for delay in readDelays {
            let wait = postedAt.addingTimeInterval(delay).timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !userActed(since: postedAt) else { return .unknown }
            let current = focusedReading()
            let sameField = current.map { CFEqual($0.element, element) } ?? false
            let verdict = PasteCheck.verdict(before: before, after: sameField ? current?.reading : nil, text: text)
            guard verdict == .missed else { return verdict }
        }
        Log.insertion.warning("⌘V posted but the field never changed")
        missed()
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
