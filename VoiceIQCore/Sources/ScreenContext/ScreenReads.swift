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
/// A title that differs from one already known only in a few digits or
/// symbols (an unread count, a spinner) is that title, so such a window
/// settles and is held like one whose title stays. The page under it can
/// still be another ("Notes 2026-11-29", "Notes 2026-11-22"), so the window
/// is read again half a second after such a change. A read that shows
/// mostly other lines is another page, kept under its own title; one that
/// shows the same page ends this, and the title is a count or a clock.
///
/// It keeps the target's page and the most recent lookup pages. A read of a
/// page already held (the same window and title, or the same window showing
/// mostly the same lines under another title) adds its new lines to that
/// page instead of taking another place, so going back and forth between
/// two windows keeps both. The target stays the target whatever is read
/// first, and no other title is added to its page: a tab beside it can
/// share most of its lines and still be where the speaker went to read.
/// Such a tab holds only the lines the target's page does not show; its
/// own window under another title ("Untitled — Edited") shows none, and is
/// the target still.
public struct ScreenReads: Sendable {
    /// A window is read once it has been in front this long.
    public static let settle: TimeInterval = 0.5
    /// The wait before a lookup still in front is read again: long enough
    /// that reading is not constant, short enough to catch a page scrolled
    /// a few seconds before the speaker leaves it.
    static let rest: TimeInterval = 2
    static let longestRest: TimeInterval = 32
    /// A read of the same window with another title is the same page when
    /// this share of its lines is already held: a page that has finished
    /// loading is not another page.
    static let samePageShare = 0.6
    /// A page stops growing here; its oldest lines go first.
    static let pageLimit = 12_000
    /// How long after key-up a page still being read is waited for. The
    /// prompt is built when the transcript arrives, so the wait costs a
    /// dictation this minus the transcript's time at most: a tenth of a
    /// second for the 0.6 s the speech service took on the latency gates
    /// of 2026-11-30 (544 to 639 ms, once 1211 ms), where the waits logged
    /// were 21 to 105 ms. A read took 0.15 to 0.26 s on that Mac, and 0.85 s
    /// for a window of 8,900 characters.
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

    /// What a title that changed a little (`known`) has done to the reads of
    /// the window in front: nothing yet, brought the next one forward, or
    /// brought forward one that showed the same page, after which the title
    /// is a count or a clock and is not followed.
    private enum Retitled { case no, since(TimeInterval), read, same }

    private let limit: Int
    /// The target's page first, when `holdsTarget`, then the lookups.
    private var pages: [Page] = []
    private var hasStarted = false
    /// The window in front at the first tick, nil when none could be read
    /// then, and whether a read of it has been kept.
    private var target: FrontWindow?
    private var holdsTarget = false
    private var front: FrontWindow?
    /// The title in front as the window server gives it; `front` has the
    /// one the window is known by.
    private var title: String?
    private var retitled = Retitled.no
    private var due: TimeInterval?
    /// Reads in a row that showed nothing new on the page in front.
    private var unchanged = 0
    private var reading: FrontWindow?
    private var readingSince: TimeInterval = 0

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
        return !pages.contains { $0.window == reading }
    }

    /// Whether `shown`, the window in front once the picture for the read
    /// `tick` asked for is taken, is the window that read is of. The
    /// picture is of what is in front by then, so one of another window or
    /// tab is not read.
    public func isReading(_ shown: FrontWindow?) -> Bool {
        reading != nil && shown.map(known) == reading
    }

    private func isTarget(_ window: FrontWindow) -> Bool {
        holdsTarget && window == pages[0].window
    }

    /// `window` under the title it is already known by, when its own
    /// differs from that one only as a count or a spinner does.
    private func known(_ window: FrontWindow) -> FrontWindow {
        let windows = pages.map(\.window) + [target, front].compactMap { $0 }
        return windows.first { $0 == window }
            ?? windows.first { $0.id == window.id && Self.differsLittle($0.title, window.title) } ?? window
    }

    /// Whether two titles are the same but for a few digits or symbols:
    /// "(3) Inbox" and "(12) Inbox", or two frames of a spinner. A letter
    /// that differs makes another page: another chat, another document.
    static func differsLittle(_ a: String, _ b: String) -> Bool {
        let a = Array(a), b = Array(b)
        var start = 0, end = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        while end < min(a.count, b.count) - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        let changed = a[start..<(a.count - end)] + b[start..<(b.count - end)]
        return max(a.count, b.count) - start - end <= 4 && !changed.contains(where: \.isLetter)
    }

    /// `front` is the window in front, nil when none may be read. Returns
    /// the window to read now, if any.
    public mutating func tick(front shown: FrontWindow?, at time: TimeInterval) -> FrontWindow? {
        let now = shown.map(known)
        if !hasStarted {
            hasStarted = true
            target = now
            front = now
            due = now == nil ? nil : time
        } else if now != front {
            front = now
            unchanged = 0
            retitled = .no
            due = now.flatMap { isTarget($0) ? nil : time + Self.settle }
        } else if shown?.title != title {
            // Each change restarts the half second, as another tab would.
            switch retitled {
            case .no, .since: retitled = .since(time)
            case .read, .same: break
            }
        }
        title = shown?.title
        guard let window = front, reading == nil else { return nil }
        var due = due
        if case .since(let changed) = retitled { due = min(due ?? .infinity, changed + Self.settle) }
        guard let due, time >= due else { return nil }
        if case .since = retitled { retitled = .read }
        reading = window
        readingSince = time
        self.due = nil
        return window
    }

    /// The read `tick` asked for ended; `text` is empty when it failed.
    public mutating func finished(_ window: FrontWindow, text: String, at time: TimeInterval) {
        reading = nil
        // The title the window has now, when it is known by another (`known`).
        let shown = window == front ? FrontWindow(id: window.id, title: title ?? window.title) : window
        let (kept, window) = keep(text, from: window, shown: shown)
        if window == shown { front = shown }
        if case .read = retitled, window == front { retitled = window == shown && kept == .newPage ? .no : .same }
        guard window == front, !isTarget(window) else { return }
        let showedMore = kept == .newPage || kept == .grew
        unchanged = showedMore ? 0 : unchanged + 1
        due = time + min(Self.rest * pow(2, Double(max(0, unchanged - 2))), Self.longestRest)
    }

    /// Keeps what a read showed, and says under which window: `shown`, the
    /// window by its title of the moment, when the page held under the
    /// title it is known by shows mostly other lines.
    private mutating func keep(_ text: String, from window: FrontWindow, shown: FrontWindow) -> (Kept, FrontWindow) {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return (.nothing, window) }
        var window = window
        if shown != window, let page = pages.first(where: { $0.window == window }),
           Double(lines.filter(page.seen.contains).count) < Self.samePageShare * Double(lines.count) {
            window = shown
        }

        // Another title of the target's window holds what the target's page
        // does not show: the rest is the target's, and is sent with it. When
        // that is nothing, it is the target under a new title.
        let besideTarget = holdsTarget && window.id == pages[0].window.id && window != pages[0].window
        let own = besideTarget ? lines.filter { !pages[0].seen.contains($0) } : lines
        guard !own.isEmpty else {
            pages[0].window = window
            target = window
            return (.same, window)
        }

        var index = pages.firstIndex { $0.window == window }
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
            page.lines = Array(own.prefix { size += $0.count + 1; return size <= Self.pageLimit })
            if window == target, !holdsTarget {
                pages.insert(page, at: 0)
                holdsTarget = true
            } else {
                pages.append(page)
            }
            // The oldest lookup makes room; the target stays.
            if pages.count > limit { pages.remove(at: holdsTarget ? 1 : 0) }
            return (.newPage, window)
        }

        var page = pages[index]
        if !isTarget(page.window) { page.window = window }
        let fresh = lines.filter { !page.seen.contains($0) }
        // A line the limit dropped comes back when it is shown again, but
        // is not new: a page too long to hold would otherwise look new at
        // every read and be read without rest.
        let held = Set(page.lines)
        page.lines += own.filter { !held.contains($0) }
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
        return (fresh.count * 10 > lines.count ? .grew : .same, window)
    }
}
