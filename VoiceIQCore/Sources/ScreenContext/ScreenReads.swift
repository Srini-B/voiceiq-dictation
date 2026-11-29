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
/// The first window read is the target, the one being dictated into, and is
/// read once. Any other window or title is a lookup. It is read once it has
/// stayed in front for `settle`, so switching past a window reads nothing.
/// While it stays in front it is read again, in case it was scrolled, after
/// a rest of `rest`: three times, then with a rest that doubles each time
/// the page comes back the same.
///
/// It keeps the target's page and the most recent lookup pages. A read of a
/// page already held (the same window and title, or the same window showing
/// mostly the same lines under another title) adds its new lines to that
/// page instead of taking another place, so going back and forth between
/// two windows keeps both.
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
    /// How long the writing model's call waits, once the transcript is
    /// ready, for a page still being read when the dictation ended.
    public static let lastReadWait: TimeInterval = 0.3

    private struct Page {
        var window: FrontWindow
        var lines: [String]
        var seen: Set<String>
    }

    private enum Kept { case nothing, newPage, grew, same, retitled }

    private let limit: Int
    private var pages: [Page] = []
    private var front: FrontWindow?
    private var due: TimeInterval?
    /// Reads in a row that showed nothing new on the page in front.
    private var unchanged = 0
    private var reading: FrontWindow?
    private var hasAsked = false
    /// Windows whose title changes while their text does not (a spinner, an
    /// unread count), and how long each is left alone.
    private var restless: [UInt32: (rest: TimeInterval, until: TimeInterval)] = [:]

    /// `limit`: the pages kept, the target among them.
    public init(limit: Int = 8) {
        self.limit = max(1, limit)
    }

    /// The pages' text, the target first, then the lookups from oldest to newest.
    public var texts: [String] { pages.map { $0.lines.joined(separator: "\n") } }

    /// Whether the read now running is of a page not held yet, so worth
    /// waiting for when the dictation ends.
    public var isReadingNewPage: Bool {
        guard let reading else { return false }
        return restless[reading.id] == nil && !pages.contains { $0.window == reading }
    }

    /// `front` is the window in front, nil when none may be read. Returns
    /// the window to read now, if any.
    public mutating func tick(front now: FrontWindow?, at time: TimeInterval) -> FrontWindow? {
        if now != front {
            front = now
            unchanged = 0
            due = now.flatMap { window in
                if window == pages.first?.window { return nil }
                return hasAsked ? time + Self.settle : time
            }
        }
        guard let window = front, let due, reading == nil,
              time >= max(due, restless[window.id]?.until ?? due) else { return nil }
        reading = window
        hasAsked = true
        self.due = nil
        return window
    }

    /// The read `tick` asked for ended; `text` is empty when it failed.
    public mutating func finished(_ window: FrontWindow, text: String, at time: TimeInterval) {
        reading = nil
        let kept = keep(text, from: window)
        if kept == .retitled {
            let rest = min((restless[window.id]?.rest ?? Self.rest / 2) * 2, Self.longestRest)
            restless[window.id] = (rest, time + rest)
        } else if kept != .nothing {
            restless[window.id] = nil
        }
        guard window == front, window != pages.first?.window else { return }
        unchanged = kept == .newPage || kept == .grew ? 0 : unchanged + 1
        due = time + min(Self.rest * pow(2, Double(max(0, unchanged - 2))), Self.longestRest)
    }

    private mutating func keep(_ text: String, from window: FrontWindow) -> Kept {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return .nothing }

        var index = pages.firstIndex { $0.window == window }
        var retitled = false
        if index == nil {
            let held = pages.map { page in
                page.window.id == window.id ? lines.filter(page.seen.contains).count : 0
            }
            if let closest = held.indices.max(by: { held[$0] < held[$1] }),
               Double(held[closest]) >= Self.samePageShare * Double(lines.count) {
                index = closest
                retitled = true
            }
        }
        guard let index else {
            pages.append(Page(window: window, lines: lines, seen: Set(lines)))
            // The oldest lookup makes room; the target stays.
            if pages.count > limit { pages.remove(at: pages.count == 1 ? 0 : 1) }
            return .newPage
        }

        var page = pages[index]
        let fresh = lines.filter { !page.seen.contains($0) }
        // A clock, a cursor or a spinner changes a line or two; a scroll changes more.
        let grew = fresh.count * 10 > lines.count
        if grew {
            page.lines += fresh
            page.seen.formUnion(fresh)
            var size = page.lines.reduce(0) { $0 + $1.count + 1 }
            while size > Self.pageLimit, page.lines.count > 1 {
                let dropped = page.lines.removeFirst()
                page.seen.remove(dropped)
                size -= dropped.count + 1
            }
        }
        if index == 0 {
            pages[0] = page
        } else {
            pages.remove(at: index)
            pages.append(page)
        }
        return grew ? .grew : retitled ? .retitled : .same
    }
}
