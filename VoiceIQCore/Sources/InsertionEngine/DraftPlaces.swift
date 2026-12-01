import Foundation

/// One place a Mac draft goes: a kind of field on one website in one
/// browser, or a kind of field in one app. A swap that fails there for a
/// reason of the field's own says nothing about the rest of the browser:
/// Gmail's compose body and ChatGPT's prompt box in the same Chrome are
/// different places, and so are Gmail's mail and its chat.
public struct DraftPlace: Hashable, Sendable {
    public let key: String
    let bundleID: String
    /// The page's host in a browser, else empty.
    let site: String

    /// Nil for a browser page whose address couldn't be read: it can't be
    /// told from any other page in that browser, so nothing is learned there.
    /// `page` is the host and path as `BrowserPageURL` reads them; `kind` is
    /// the field's kind (`FieldKind`), else its Accessibility role.
    public init?(bundleID: String?, isBrowser: Bool, page: String?, kind: String?) {
        guard let bundleID else { return nil }
        var site = ""
        if isBrowser {
            guard let host = page.flatMap(Self.host(of:)) else { return nil }
            site = host
        }
        self.bundleID = bundleID
        self.site = site
        key = [bundleID, site, kind ?? "?"].joined(separator: "|")
    }

    /// The host of "host/path" (or of a URL with an http(s) scheme),
    /// lowercased, without a leading "www.". A "://" later in the path is
    /// not a scheme: "example.com/open/https://docs.google.com" is on
    /// example.com.
    static func host(of page: String) -> String? {
        let start = page.prefix(8).lowercased()
        let scheme = start.hasPrefix("https://") ? 8 : start.hasPrefix("http://") ? 7 : 0
        var host = page.dropFirst(scheme).prefix { $0 != "/" && $0 != "?" && $0 != "#" }.lowercased()
        if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
        return host.isEmpty ? nil : host
    }
}

/// The places where the draft is skipped and the written text goes in
/// alone, with no "kept as heard" note: learned from the swaps that failed
/// there for the field's own reasons (never the user's typing or a change
/// of focus) and kept across restarts. A field that never showed the draft
/// is skipped from its first failure; one that took it but couldn't be
/// followed (a misread) from its second in a row, since a single misread
/// can come from one odd edit (Gmail after Return). A swap that lands
/// clears the count. A learned place is retried after `relearnAfter`, so
/// a site or app that fixed its field gets drafts again.
@MainActor
public final class DraftPlaces {
    public static let shared = DraftPlaces(defaults: .standard)

    static let defaultsKey = "draftSkippedPlaces"
    static let relearnAfter: TimeInterval = 30 * 24 * 3600
    static let misreadsToSkip = 2

    private let defaults: UserDefaults
    private let now: () -> Date
    private var misreads: [DraftPlace: Int] = [:]

    init(defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    /// Sites and apps whose field changes the draft, or never shows it, on
    /// the first dictation, measured on the Mac mini (2026-12-01): Google
    /// Docs, Sheets and Slides draw their own text, so a paste shows in the
    /// document but never in the field; Slack's composer turns the draft's
    /// ' into ’, which reads as the user's edit. Slack's desktop app runs
    /// the same composer. A subdomain counts as its site.
    static let knownSites = PasteCheck.sitesWithoutFieldText.union(["app.slack.com"])
    static let knownApps: Set<String> = ["com.tinyspeck.slackmacgap"]

    /// Whether `place` gets no draft.
    public func skips(_ place: DraftPlace?) -> Bool {
        guard let place else { return false }
        if Self.knownApps.contains(place.bundleID)
            || Self.knownSites.contains(where: { place.site == $0 || place.site.hasSuffix("." + $0) }) {
            return true
        }
        guard let learned = learned[place.key] else { return false }
        return now().timeIntervalSince(learned) < Self.relearnAfter
    }

    /// The field never showed the draft, refused the swap's selection, or
    /// took the written text and never showed it.
    public func refused(_ place: DraftPlace?) {
        guard let place else { return }
        misreads[place] = nil
        var all = learned
        all[place.key] = now()
        // Expired entries go when the list is written.
        all = all.filter { now().timeIntervalSince($0.value) < Self.relearnAfter }
        defaults.set(all, forKey: Self.defaultsKey)
        Log.insertion.info("draft: no more drafts in \(place.key)")
    }

    /// The draft went in but didn't read back as one exact insert.
    public func misread(_ place: DraftPlace?) {
        guard let place else { return }
        let count = (misreads[place] ?? 0) + 1
        misreads[place] = count
        if count >= Self.misreadsToSkip { refused(place) }
    }

    /// The written text replaced the draft.
    public func swapped(_ place: DraftPlace?) {
        guard let place else { return }
        misreads[place] = nil
    }

    private var learned: [String: Date] {
        defaults.dictionary(forKey: Self.defaultsKey)?.compactMapValues { $0 as? Date } ?? [:]
    }
}
