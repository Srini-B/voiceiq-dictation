import Foundation

/// The window in front of the user: the window server's number for it and
/// its title, which is what changes when a browser tab or a chat channel does.
public struct FrontWindow: Hashable, Sendable {
    public var id: UInt32
    public var title: String

    public init(id: UInt32, title: String) {
        self.id = id
        self.title = title
    }
}

/// What one dictation reads off the screen, and when. The collector shows it
/// the window in front on every tick and reads the window it names; the
/// text comes back through `finished`. One read runs at a time.
///
/// The window in front at the first tick is the target, the one being
/// dictated into, and is read once. Any other window or title is a lookup.
/// It is read once it has stayed in front for `settle`, so switching past a
/// window reads nothing. While it stays in front it is read again, in case
/// it was scrolled, after a rest of `rest`: three times, then with a rest
/// that doubles each time the page comes back the same.
///
/// It keeps the target's page and the most recent lookup pages. A read of a
/// page already held (the same window and title, or the same window showing
/// mostly the same lines under another title) adds its new lines to that
/// page instead of taking another place, so going back and forth between
/// two windows keeps both. The target stays the target whatever is read
/// first, and no other title is added to its page: a tab beside it can
/// share most of its lines and still be where the speaker went to read.
public struct ScreenReads: Sendable {
    /// A window is read once it has been in front this long.
    public static let settle: TimeInterval = 0.5
    /// The wait before a lookup still in front is read again: long enough
    /// that reading is not constant, short enough to catch a page scrolled
    /// a few seconds before the speaker leaves it.
    static let rest: TimeInterval = 2
    static let longestRest: TimeInterval = 32
    /// A read of the same window with another title is the same page when
    /// this share of its lines is already held: a title that only counts
    /// unread messages or spins is not another page.
    static let samePageShare = 0.6
    /// A page stops growing here; its oldest lines go first.
    static let pageLimit = 12_000
    /// How long after key-up a page still being read is waited for. The
    /// transcript takes about 0.6 s to arrive (602 to 629 ms on the latency
    /// gate of 2026-11-30, once 1211 ms), and the prompt is built then, so
    /// the wait costs a dictation a tenth of a second at most, and only
    /// when a read takes that long: they took 0.15 to 0.26 s on that Mac.
    public static let lastReadWait: TimeInterval = 0.7
    /// A read still running this long after it began is not waited for at
    /// key-up, and is stopped: one that slow (in the first minute after
    /// launch they took 5 to 40 s on the test Mac, 2026-11-30) would cost
    /// its dictation the whole wait and still not arrive.
    static let longestLastRead: TimeInterval = 1.5

    private struct Page {
        var window: FrontWindow
        var lines: [String]
        /// Every line a read of it has shown. `lines` can hold fewer: a
        /// page stops at `pageLimit`.
        var seen: Set<String>
    }

    private enum Kept { case nothing, newPage, grew, same }

    private let limit: Int
    /// The target's page first, when `holdsTarget`, then the lookups.
    private var pages: [Page] = []
    private var hasStarted = false
    /// The window in front at the first tick, nil when none could be read
    /// then, and whether a read of it has been kept.
    private var target: FrontWindow?
    private var holdsTarget = false
    private var front: FrontWindow?
    /// When the window in front, whatever its title, came to the front.
    private var frontSince: TimeInterval = 0
    private var due: TimeInterval?
    /// Reads in a row that showed nothing new on the page in front.
    private var unchanged = 0
    private var reading: FrontWindow?
    private var readingSince: TimeInterval = 0
    /// Windows whose title changes over a page already held (a spinner, an
    /// unread count): how long each is left alone, and the title that last
    /// showed it. Only a title close to that one is left alone, so another
    /// tab of the window is still read.
    private var restless: [UInt32: (rest: TimeInterval, until: TimeInterval, title: String)] = [:]

    /// `limit`: the pages kept, the target among them.
    public init(limit: Int = 8) {
        self.limit = max(1, limit)
    }

    /// The pages' text, the target first, then the lookups from oldest to
    /// newest. The target's is empty when only lookups could be read.
    public var texts: [String] {
        let texts = pages.map { $0.lines.joined(separator: "\n") }
        return holdsTarget || texts.isEmpty ? texts : [""] + texts
    }

    /// Whether the read running at `time` is worth waiting for when the
    /// dictation ends: it is of a page not held yet, and it began no longer
    /// than `longestLastRead` ago.
    public func waitsForRead(at time: TimeInterval) -> Bool {
        guard let reading, time - readingSince <= Self.longestLastRead else { return false }
        return leftAlone(reading) == nil && !pages.contains { $0.window == reading }
    }

    private func isTarget(_ window: FrontWindow) -> Bool {
        holdsTarget && window == pages[0].window
    }

    /// Until when `window` is left alone as a restless title, if it is one.
    private func leftAlone(_ window: FrontWindow) -> TimeInterval? {
        restless[window.id].flatMap { Self.differsLittle($0.title, window.title) ? $0.until : nil }
    }

    /// Whether two titles are the same but for a few characters: "(3) Inbox"
    /// and "(12) Inbox", or two frames of a spinner.
    static func differsLittle(_ a: String, _ b: String) -> Bool {
        let a = Array(a), b = Array(b)
        var start = 0, end = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        while end < min(a.count, b.count) - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        return max(a.count, b.count) - start - end <= 4
    }

    /// `front` is the window in front, nil when none may be read. Returns
    /// the window to read now, if any.
    public mutating func tick(front now: FrontWindow?, at time: TimeInterval) -> FrontWindow? {
        if !hasStarted {
            hasStarted = true
            target = now
            front = now
            frontSince = time
            due = now == nil ? nil : time
        } else if now != front {
            if now?.id != front?.id { frontSince = time }
            front = now
            unchanged = 0
            due = now.flatMap { window in
                if isTarget(window) { return nil }
                // A title that never rests (a spinner) restarts the wait
                // each time, so a window nothing is held of is read once it
                // has been in front long enough under any title.
                let known = pages.contains { $0.window.id == window.id }
                return known ? time + Self.settle : max(time, frontSince + Self.settle)
            }
        }
        guard let window = front, let due, reading == nil,
              time >= max(due, leftAlone(window) ?? due) else { return nil }
        reading = window
        readingSince = time
        self.due = nil
        return window
    }

    /// The read `tick` asked for ended; `text` is empty when it failed.
    public mutating func finished(_ window: FrontWindow, text: String, at time: TimeInterval) {
        reading = nil
        let (kept, retitled) = keep(text, from: window)
        if retitled {
            let rest = min((restless[window.id]?.rest ?? Self.rest / 2) * 2, Self.longestRest)
            restless[window.id] = (rest, time + rest, window.title)
        } else if kept != .nothing {
            restless[window.id] = nil
        }
        guard window == front, !isTarget(window) else { return }
        unchanged = kept == .newPage || kept == .grew ? 0 : unchanged + 1
        due = time + min(Self.rest * pow(2, Double(max(0, unchanged - 2))), Self.longestRest)
    }

    /// Keeps what a read showed. `retitled`: it went to a page held under
    /// another title.
    private mutating func keep(_ text: String, from window: FrontWindow) -> (Kept, retitled: Bool) {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return (.nothing, false) }

        var index = pages.firstIndex { $0.window == window }
        let retitled = index == nil
        // The target's own page is never another's, read first or late.
        if index == nil, window != target {
            let held = pages.map { page in
                page.window.id == window.id && !isTarget(page.window) ? lines.filter(page.seen.contains).count : 0
            }
            if let closest = held.indices.max(by: { held[$0] < held[$1] }),
               Double(held[closest]) >= Self.samePageShare * Double(lines.count) {
                index = closest
            }
        }
        guard let index else {
            var page = Page(window: window, lines: [], seen: Set(lines))
            var size = 0
            page.lines = Array(lines.prefix { size += $0.count + 1; return size <= Self.pageLimit })
            if window == target, !holdsTarget {
                pages.insert(page, at: 0)
                holdsTarget = true
            } else {
                pages.append(page)
            }
            // The oldest lookup makes room; the target stays.
            if pages.count > limit { pages.remove(at: holdsTarget ? 1 : 0) }
            return (.newPage, false)
        }

        var page = pages[index]
        let fresh = lines.filter { !page.seen.contains($0) }
        // A line the limit dropped comes back when it is shown again, but
        // is not new: a page too long to hold would otherwise look new at
        // every read and be read without rest.
        let held = Set(page.lines)
        page.lines += lines.filter { !held.contains($0) }
        page.seen.formUnion(fresh)
        var size = page.lines.reduce(0) { $0 + $1.count + 1 }
        while size > Self.pageLimit, page.lines.count > 1 {
            size -= page.lines.removeFirst().count + 1
        }
        if isTarget(page.window) {
            pages[0] = page
        } else {
            pages.remove(at: index)
            pages.append(page)
        }
        // A clock, a cursor or a spinner changes a line or two, and a
        // scroll changes more. The few lines are kept too (a contact's
        // name in a pane that was empty), but only a scroll brings the
        // next read sooner.
        return (fresh.count * 10 > lines.count ? .grew : .same, retitled)
    }
}
