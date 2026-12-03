import CryptoKit
import Foundation

/// One place a Mac draft goes: a kind of field on one website in one
/// browser, or a kind of field in one app. A swap that fails there for a
/// reason of the field's own says nothing about the rest of the browser:
/// Gmail's compose body and ChatGPT's prompt box in the same Chrome are
/// different places, and so are Gmail's mail and its chat.
public struct DraftPlace: Hashable, Sendable {
    public let key: String
    let bundleID: String?
    /// The page's host in a browser, else empty.
    let site: String
    /// The field's kind, "?" when unknown.
    let kind: String
    /// False for a browser page whose address couldn't be read, or an app
    /// with no bundle ID: it can't be told from the browser's other pages,
    /// or from the app's next launch, so what is learned there lasts only
    /// until VoiceiQ quits, as it did for every app before places.
    let persists: Bool

    /// Nil only without an app to name. `page` is the host and path as
    /// `BrowserPageURL` reads them; `kind` is the field's kind
    /// (`FieldKind`), else its Accessibility role.
    public init?(bundleID: String?, pid: pid_t? = nil, isBrowser: Bool, page: String?, kind: String?) {
        guard let app = bundleID ?? pid.map({ "pid \($0)" }) else { return nil }
        let host = isBrowser ? page.flatMap(Self.host(of:)) : nil
        self.bundleID = bundleID
        site = host ?? ""
        self.kind = kind ?? "?"
        persists = bundleID != nil && (!isBrowser || host != nil)
        key = [app, isBrowser ? host ?? "?" : "", kind ?? "?"].joined(separator: "|")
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
/// there for the field's own reasons (never the user's typing, an Esc or a
/// change of focus) and kept across restarts. A field that never showed
/// the draft is skipped from its first failure; one that took it but
/// couldn't be followed (a misread) from its second since VoiceiQ started,
/// since a single misread can come from one odd edit. A learned place is
/// retried after `relearnAfter`, so a site or app that fixed its field
/// gets drafts again. Only a hash of each place is saved, so no visited
/// host is written to disk.
@MainActor
public final class MacDraftPlaces {
    public static let shared = MacDraftPlaces(defaults: .standard)

    static let defaultsKey = "draftSkippedPlaces"
    static let relearnAfter: TimeInterval = 30 * 24 * 3600
    static let misreadsToSkip = 2

    private let defaults: UserDefaults
    private let now: () -> Date
    private var misreads: [DraftPlace: Int] = [:]
    /// Places that can't be saved (`DraftPlace.persists`), skipped until quit.
    private var skippedThisRun: Set<DraftPlace> = []

    init(defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        // Expired entries go at launch.
        save(learned)
    }

    /// Sites and apps whose field changes, misreads or never shows the draft
    /// on the first dictation, so learning them would cost two toasts.
    /// Slack's composer turns the draft's ' into ’, which reads as the
    /// user's edit, and its desktop app runs the same composer (measured on
    /// the Mac mini, 2026-12-01). Spark Desktop (Electron) grew by exactly
    /// each draft but never read it back at the caret, on both of the
    /// owner's first two dictations there (0.9.0, 2026-12-02; not reproduced,
    /// since Spark needs a mail account). A subdomain counts as its site, and
    /// an app's other channels (".appstore", "-setapp") as the app. Google's
    /// editors, which never show a paste in the field, are
    /// `PasteCheck.drawsOwnText`, skipped by `FieldDraft.begin`.
    static let knownSites: Set<String> = ["app.slack.com"]
    static let knownApps: Set<String> = ["com.tinyspeck.slackmacgap", "com.readdle.SparkDesktop"]

    /// Whether `place` gets no draft.
    public func skips(_ place: DraftPlace?) -> Bool {
        guard let place else { return false }
        if let app = place.bundleID,
           Self.knownApps.contains(where: { app == $0 || app.hasPrefix($0 + ".") || app.hasPrefix($0 + "-") })
            || Self.knownSites.contains(where: { place.site == $0 || place.site.hasSuffix("." + $0) }) {
            return true
        }
        return skippedThisRun.contains(place) || learned[Self.hash(place)] != nil
    }

    /// The field never showed the draft, refused the swap's selection, or
    /// took the written text and never showed it.
    public func refused(_ place: DraftPlace?) {
        guard let place else { return }
        misreads[place] = nil
        if place.persists {
            var all = learned
            all[Self.hash(place)] = now()
            save(all)
        } else {
            skippedThisRun.insert(place)
        }
        let what = place.bundleID == nil ? "an app" : place.site.isEmpty ? (place.persists ? "an app" : "a page") : "a site"
        Log.insertion.info("draft: no more drafts in \(what, privacy: .public)'s \(place.kind, privacy: .public) fields, \(place.persists ? "for 30 days" : "until quit", privacy: .public): \(place.key, privacy: .private)")
    }

    /// The draft went in but didn't read back as one exact insert. Counted
    /// per run, not reset by a swap that lands: a field that misreads one
    /// kind of dictation (Gmail after Return) between good ones still gets
    /// no more drafts after the second.
    public func misread(_ place: DraftPlace?) {
        guard let place else { return }
        let count = (misreads[place] ?? 0) + 1
        misreads[place] = count
        if count >= Self.misreadsToSkip { refused(place) }
    }

    /// Learned places still within `relearnAfter`, by hash.
    private var learned: [String: Date] {
        (defaults.dictionary(forKey: Self.defaultsKey)?.compactMapValues { $0 as? Date } ?? [:])
            .filter { now().timeIntervalSince($0.value) < Self.relearnAfter }
    }

    private func save(_ all: [String: Date]) {
        if all.isEmpty { defaults.removeObject(forKey: Self.defaultsKey) } else { defaults.set(all, forKey: Self.defaultsKey) }
    }

    static func hash(_ place: DraftPlace) -> String {
        SHA256.hash(data: Data(place.key.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
