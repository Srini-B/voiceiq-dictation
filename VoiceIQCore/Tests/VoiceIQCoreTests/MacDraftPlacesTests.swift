import XCTest
@testable import VoiceIQCore

@MainActor
final class MacDraftPlacesTests: XCTestCase {
    private var defaults: UserDefaults!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    private let suite = "MacDraftPlacesTests-\(UUID().uuidString)"

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func places() -> MacDraftPlaces { MacDraftPlaces(defaults: defaults, now: { [unowned self] in clock }) }

    private func web(_ page: String?, in browser: String = "com.google.Chrome", kind: String = "document") -> DraftPlace? {
        DraftPlace(bundleID: browser, isBrowser: true, page: page, kind: kind)
    }

    /// A failure on one site skips only that site's kind of field in that
    /// browser: not other sites, not another browser, not the same host's
    /// other kind of field.
    func testAFailureOnOneSiteLeavesTheRestOfTheBrowser() {
        let places = places()
        places.refused(web("mail.google.com/mail/u/0"))
        XCTAssertTrue(places.skips(web("mail.google.com/mail/u/1")))
        XCTAssertTrue(places.skips(web("https://MAIL.google.com/mail/u/0#inbox")))
        XCTAssertFalse(places.skips(web("chatgpt.com")))
        XCTAssertFalse(places.skips(web("mail.google.com/mail/u/0", in: "com.apple.Safari")))
        XCTAssertFalse(places.skips(web("mail.google.com/chat/u/0", kind: "chat")))
        XCTAssertFalse(places.skips(web("mail.google.com/mail/u/0", kind: "singleLine")))
    }

    /// A page whose address couldn't be read is skipped only until quit,
    /// and is not saved; a learned site doesn't spread to it, nor it to a
    /// site.
    func testAnUnknownPageIsSkippedOnlyThisRun() {
        let places = places()
        places.refused(web("example.com"))
        XCTAssertFalse(places.skips(web(nil)))
        places.refused(web(nil))
        XCTAssertTrue(places.skips(web("/")))
        XCTAssertFalse(places.skips(web("chatgpt.com")))
        XCTAssertEqual(defaults.dictionary(forKey: MacDraftPlaces.defaultsKey)?.count, 1)
        XCTAssertFalse(self.places().skips(web(nil)), "a new run starts over")
        XCTAssertTrue(self.places().skips(web("example.com")))
    }

    /// No visited host is written to disk, only a hash of the place.
    func testSavedPlacesHoldNoHost() throws {
        places().refused(web("mail.google.com/mail/u/0"))
        let saved = try XCTUnwrap(defaults.dictionary(forKey: MacDraftPlaces.defaultsKey))
        XCTAssertEqual(saved.count, 1)
        XCTAssertFalse(saved.keys.contains { $0.contains("google") || $0.contains("Chrome") })
    }

    #if os(macOS)
    /// A browser's other channels and web apps are browsers too, so a page
    /// in them is a site, not the whole app.
    func testBrowserChannelsAndWebAppsAreBrowsers() {
        XCTAssertTrue(BrowserPageURL.isBrowser("com.google.Chrome.beta"))
        XCTAssertTrue(BrowserPageURL.isBrowser("com.google.Chrome.app.abcdef"))
        XCTAssertTrue(BrowserPageURL.isBrowser("com.apple.Safari.WebApp.1234"))
        XCTAssertFalse(BrowserPageURL.isBrowser("com.google.Chromecast"))
        XCTAssertFalse(BrowserPageURL.isBrowser(nil))
    }
    #endif

    /// An app is a place per kind of field, whatever page it shows.
    func testAnAppIsAPlacePerFieldKind() {
        let places = places()
        let editor = DraftPlace(bundleID: "com.microsoft.VSCode", isBrowser: false, page: nil, kind: "code")
        let search = DraftPlace(bundleID: "com.microsoft.VSCode", isBrowser: false, page: nil, kind: "singleLine")
        places.refused(search)
        XCTAssertTrue(places.skips(search))
        XCTAssertFalse(places.skips(editor))
    }

    /// One misread is one odd edit; a second in the same run skips the
    /// place, however many swaps landed between them.
    func testTwoMisreadsInARunSkipThePlace() {
        let places = places()
        let gmail = web("mail.google.com/mail/u/0")
        places.misread(gmail)
        XCTAssertFalse(places.skips(gmail))
        places.misread(web("chatgpt.com"))
        XCTAssertFalse(places.skips(gmail))
        places.misread(gmail)
        XCTAssertTrue(places.skips(gmail))
    }

    /// Slack and Spark Desktop are skipped before any failure: Slack in
    /// every browser and in its app, Spark in each of its channels. A site
    /// or app that only starts or ends like them isn't.
    func testKnownSitesAreSkippedFromTheStart() {
        let places = places()
        XCTAssertTrue(places.skips(web("app.slack.com/client/T0", in: "com.apple.Safari", kind: "chat")))
        XCTAssertTrue(places.skips(DraftPlace(bundleID: nil, pid: 1, isBrowser: true, page: "app.slack.com/client/T0", kind: "chat")),
                      "a site without the browser's bundle ID")
        XCTAssertTrue(places.skips(DraftPlace(bundleID: "com.tinyspeck.slackmacgap", isBrowser: false, page: nil, kind: "chat")))
        for spark in ["com.readdle.SparkDesktop", "com.readdle.SparkDesktop.appstore", "com.readdle.SparkDesktop-setapp"] {
            XCTAssertTrue(places.skips(DraftPlace(bundleID: spark, isBrowser: false, page: nil, kind: "?")), spark)
        }
        XCTAssertFalse(places.skips(DraftPlace(bundleID: "com.readdle.SparkDesktopHelper", isBrowser: false, page: nil, kind: "?")))
        XCTAssertFalse(places.skips(DraftPlace(bundleID: "com.apple.mail", isBrowser: false, page: nil, kind: "document")))
        XCTAssertFalse(places.skips(web("notslack.com/x")))
        XCTAssertFalse(places.skips(web("mail.google.com/mail/u/0")))
    }

    /// A site is its host, without "www." and a scheme; a "://" in the path
    /// is not a scheme, so a link to Docs on another site isn't Docs.
    func testASiteIsThePagesOwnHost() {
        XCTAssertEqual(DraftPlace.host(of: "www.Example.com/a"), "example.com")
        XCTAssertEqual(DraftPlace.host(of: "HTTPS://www.example.com/a"), "example.com")
        XCTAssertEqual(DraftPlace.host(of: "example.com/open/https://docs.google.com/d"), "example.com")
        XCTAssertNil(DraftPlace.host(of: "www."))
        XCTAssertFalse(places().skips(web("web.archive.org/web/2026/https://docs.google.com/document/d/x")))
        XCTAssertFalse(PasteCheck.drawsOwnText(page: "example.com/open/https://docs.google.com/d"))
        XCTAssertTrue(PasteCheck.drawsOwnText(page: "docs.google.com/spreadsheets/d/x"))
        XCTAssertTrue(PasteCheck.drawsOwnText(page: "https://docs.google.com/document/d/abc/edit"))
        XCTAssertFalse(PasteCheck.drawsOwnText(page: "docs.google.com/forms/d/x/viewform"), "Forms has plain fields")
        XCTAssertFalse(PasteCheck.drawsOwnText(page: nil))
    }

    /// What was learned holds across restarts, and is retried after 30 days.
    func testALearnedPlaceOutlivesARestartAndIsRetriedLater() {
        let gmail = web("mail.google.com/mail/u/0")
        places().refused(gmail)
        clock += 29 * 24 * 3600
        XCTAssertTrue(places().skips(gmail))
        clock += 2 * 24 * 3600
        XCTAssertFalse(places().skips(gmail))
        XCTAssertNil(defaults.dictionary(forKey: MacDraftPlaces.defaultsKey), "dropped when the app starts")
    }
}
