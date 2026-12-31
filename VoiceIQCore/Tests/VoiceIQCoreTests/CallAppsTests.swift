#if os(macOS)
import AVFoundation
import os
import XCTest
@testable import VoiceIQCore

final class CallAppsTests: XCTestCase {
    @MainActor func testOldReadCannotCountTowardANewOfferOrReleaseItsPoll() throws {
        let detector = CallDetector()
        let zoom = CallSource.app(bundleID: "us.zoom.xos", name: "Zoom")
        var changes: [CallSource?] = []
        detector.onChange = { changes.append($0) }

        let old = try XCTUnwrap(detector.beginPoll())
        detector.stop()
        let first = try XCTUnwrap(detector.beginPoll())
        old((zoom, true))
        XCTAssertTrue(changes.isEmpty)
        XCTAssertNil(detector.beginPoll(), "The first fresh read is still pending")
        first((zoom, true))
        XCTAssertTrue(changes.isEmpty)
        let second = try XCTUnwrap(detector.beginPoll())
        second((zoom, true))
        XCTAssertEqual(changes, [zoom])
    }

    @MainActor func testFailedRecordingStartStillOffersTheNextCall() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // A file in place of the meetings directory fails creation before audio capture.
        try Data().write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let meetings = MeetingEngine(clients: .keyless, store: MeetingStore(root: root))
        meetings.microphoneStatus = { .authorized }
        meetings.startRecording(event: .init(title: "Planning", attendees: []))
        guard case .failed = meetings.phase else { return XCTFail("Expected a failed start") }

        let zoom = CallSource.app(bundleID: "us.zoom.xos", name: "Zoom")
        var offers: [CallSource] = []
        meetings.onCallDetected = { offers.append($0) }
        meetings.detected(zoom)
        XCTAssertEqual(offers, [zoom])
        XCTAssertEqual(meetings.phase, .callDetected(zoom))
    }

    @MainActor func testTurningOffOffersWithdrawsThePromptAndForgetsTheManualStartSource() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let meetings = MeetingEngine(clients: .keyless, store: MeetingStore(root: root))
        let zoom = CallSource.app(bundleID: "us.zoom.xos", name: "Zoom")
        var offered: CallSource?
        meetings.onCallDetected = { offered = $0 }
        meetings.onCallEnded = { offered = nil }

        meetings.autoDetect = true
        meetings.detected(zoom)
        XCTAssertEqual(offered, zoom)
        meetings.autoDetect = false
        XCTAssertNil(offered)
        XCTAssertEqual(meetings.phase, .idle)
        XCTAssertNil(meetings.detectedSource)

        meetings.autoDetect = true
        XCTAssertNil(offered)
        meetings.detected(zoom)
        XCTAssertEqual(offered, zoom)
        meetings.dismissDetectedCall(quiet: false)
        XCTAssertEqual(meetings.detectedSource, zoom)
        meetings.autoDetect = false
        XCTAssertNil(offered)
        XCTAssertNil(meetings.detectedSource)

        meetings.autoDetect = true
        meetings.detected(zoom)
        XCTAssertEqual(offered, zoom)
        meetings.dismissDetectedCall(quiet: true)
        meetings.autoDetect = false
        XCTAssertNil(offered)
        XCTAssertNil(meetings.detectedSource)
        meetings.autoDetect = true
        meetings.detected(zoom)
        XCTAssertEqual(meetings.phase, .idle)
        XCTAssertNil(offered)
        XCTAssertEqual(meetings.detectedSource, zoom)
        meetings.autoDetect = false
    }

    func testSpeakerSamplesFollowAudioWhenWallTimeAndHostTimeDiverge() throws {
        let sampler = ScreenNameSampler(source: nil)
        let start = MeetingClock.now.rounded()
        sampler.clock = MeetingClock(start: start)
        // Advance synthetic host time independently of the machine's wall clock.
        let before = try XCTUnwrap(sampler.beginSample(at: start + 2))
        sampler.record(["Alex Smith"], at: before)
        let crossing = try XCTUnwrap(sampler.beginSample(at: start + 4))
        sampler.clock.setPaused(true, at: start + 5)
        sampler.clock.setPaused(false, at: start + 17)
        sampler.record(["Discard Me"], at: crossing)
        let after = try XCTUnwrap(sampler.beginSample(at: start + 20))
        sampler.record(["Casey Lee"], at: after)
        XCTAssertEqual(sampler.stop().map(\.time), [2, 8])
    }

    func testCancelledBrowserEnableRetriesAfterStopAlreadyFinished() async {
        let attempts = OSAllocatedUnfairLock(initialState: [pid_t]())
        let start = ContinuousClock.now
        let closed = await Task {
            // Stop finished before Chromium applied the in-flight enable.
            withUnsafeCurrentTask { $0?.cancel() }
            return await ScreenNameSampler.finishPulse(101) { pid in
                attempts.withLock { calls in
                    calls.append(pid)
                    return calls.count == 3
                }
            }
        }.value
        XCTAssertTrue(closed)
        XCTAssertEqual(attempts.withLock { $0 }, [101, 101, 101])
        XCTAssertGreaterThanOrEqual(start.duration(to: .now), .seconds(1))
    }

    func testCancelledBrowserEnableRestoresRestartCleanupAfterTimeout() async throws {
        let suite = UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        try await Task {
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            withUnsafeCurrentTask { $0?.cancel() }
            let closed = await ScreenNameSampler.finishPulse(101, defaults: defaults) { _ in false }
            XCTAssertFalse(closed)
            XCTAssertEqual(ScreenNameSampler.savedPulses(defaults), [101])
        }.value
    }

    func testActiveBrowserPulseLeavesRetriesToSamplingTicks() async {
        let attempts = OSAllocatedUnfairLock(initialState: 0)
        let closed = await ScreenNameSampler.finishPulse(101) { _ in
            attempts.withLock { $0 += 1 }
            return false
        }
        XCTAssertFalse(closed)
        XCTAssertEqual(attempts.withLock { $0 }, 1)
    }

    func testStopClosesBrowserClaimsEvenFromAnUncancelledTask() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sampler = ScreenNameSampler(source: nil)
        _ = sampler.stop()
        XCTAssertFalse(sampler.claimPulse(101, defaults: defaults))
        XCTAssertTrue(sampler.pendingPulses.isEmpty)
        XCTAssertTrue(ScreenNameSampler.savedPulses(defaults).isEmpty)
    }

    func testStopBeforeBrowserClaimLeavesNoPulse() async throws {
        let suite = UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        try await Task {
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let sampler = ScreenNameSampler(source: nil)
            // Stop arrived during the blocking web tree check.
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertFalse(sampler.claimPulse(101, defaults: defaults))
            XCTAssertTrue(sampler.pendingPulses.isEmpty)
            XCTAssertTrue(ScreenNameSampler.savedPulses(defaults).isEmpty)
        }.value
    }

    func testStopDuringBrowserReleaseSkipsRemainingAttempts() async throws {
        let suite = UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        try await Task {
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let sampler = ScreenNameSampler(source: nil)
            sampler.claimPulse(101, defaults: defaults)
            var attempts: [pid_t] = []
            await sampler.letGo { pid in
                attempts.append(pid)
                withUnsafeCurrentTask { $0?.cancel() }
                return false
            }
            XCTAssertEqual(attempts, [101])
            XCTAssertEqual(sampler.pendingPulses, [101])
            XCTAssertEqual(ScreenNameSampler.savedPulses(defaults), [101])
        }.value
    }

    func testBrowserSwitchKeepsFailedPulseForRetryAndRestart() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sampler = ScreenNameSampler(source: nil)
        sampler.claimPulse(101, defaults: defaults)
        var attempts: [pid_t] = []
        await sampler.letGo { attempts.append($0); return false }
        XCTAssertEqual(attempts, [101, 101, 101])
        sampler.claimPulse(202, defaults: defaults)
        XCTAssertEqual(ScreenNameSampler.savedPulses(defaults), [101, 202])
        XCTAssertEqual(sampler.pendingPulses, [101, 202])
        sampler.retryPulses(except: 202, defaults: defaults) { pid in
            XCTAssertEqual(pid, 101)
            return true
        }
        XCTAssertEqual(sampler.pendingPulses, [202])
        XCTAssertEqual(ScreenNameSampler.savedPulses(defaults), [202])
    }

    func testBrowserRetryLimitIsPerProcessAndPreservesLegacyCleanup() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(303, forKey: "screenNamesPulsedBrowserPID")
        let sampler = ScreenNameSampler(source: nil)
        sampler.claimPulse(101, defaults: defaults)
        for _ in 0..<2 { sampler.retryPulses(except: nil, defaults: defaults) { _ in false } }
        XCTAssertEqual(ScreenNameSampler.savedPulses(defaults), [101, 303])
        sampler.claimPulse(101, defaults: defaults)
        for _ in 0..<2 { sampler.retryPulses(except: nil, defaults: defaults) { _ in false } }
        XCTAssertEqual(sampler.pendingPulses, [101])
        sampler.claimPulse(202, defaults: defaults)
        sampler.retryPulses(except: nil, defaults: defaults) { _ in false }
        XCTAssertEqual(sampler.pendingPulses, [202])
        XCTAssertEqual(ScreenNameSampler.savedPulses(defaults), [202, 303])
    }

    func testStopDuringLastFailedRetryKeepsRestartCleanup() async throws {
        let suite = UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let remaining = try await Task {
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let sampler = ScreenNameSampler(source: nil)
            sampler.claimPulse(101, defaults: defaults)
            for _ in 0..<2 { sampler.retryPulses(except: 202, defaults: defaults) { _ in false } }
            sampler.retryPulses(except: 202, defaults: defaults) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return false
            }
            return ScreenNameSampler.savedPulses(defaults)
        }.value
        XCTAssertEqual(remaining, [101])
    }

    func testSlackClipAndHuddle() {
        let slack = "com.tinyspeck.slackmacgap"
        XCTAssertEqual(CallApps.known[slack], "Slack")
        XCTAssertFalse(CallApps.isCallOnMic(slack, playing: false))
        XCTAssertTrue(CallApps.isCallOnMic(slack, playing: true))
        XCTAssertTrue(CallApps.isCallOnMic(slack, playing: nil))
        XCTAssertTrue(CallApps.isCallOnMic("us.zoom.xos", playing: false))
        XCTAssertFalse(CallApps.isCallOnMic("com.apple.VoiceMemos", playing: false))
    }

    func testHeliumAndItsInstalledMeetingAppsAreRecognized() {
        XCTAssertTrue(CallApps.browsers.contains("net.imput.helium"))
        XCTAssertEqual(ScreenNameSampler.webAppBrowser("net.imput.helium.app.kjgfgldnnfoeklkmfkjfagphfepbbdan"), "net.imput.helium")
    }

    /// The offer shows the site, not the pattern that matched it.
    func testMeetingPageIsNamedByItsHost() {
        let meet = ["Meet - abc-defg-hij", "https://meet.google.com/abc-defg-hij"]
        XCTAssertEqual(CallApps.meetingName(match: "meet.google.com/", in: meet), "meet.google.com")
        XCTAssertEqual(CallApps.meetingName(match: "webex.com", in: ["https://www.webex.com/meet/pr123"]), "webex.com")
        XCTAssertEqual(CallApps.meetingName(match: "vc.larksuite.com", in: ["https://vc.larksuite.com/j/123456789"]), "vc.larksuite.com")
        // Window titles come first; one that names the site must not hide the address's host.
        XCTAssertEqual(CallApps.meetingName(match: "webex.com", in: ["Weekly sync - tenant.webex.com", "https://tenant.webex.com/meet/alice"]),
                       "tenant.webex.com")
    }

    /// A page found only by its window title gets the meeting's name.
    func testTitleOnlyMatchIsNamedByTheService() {
        XCTAssertEqual(CallApps.meetingName(match: "Meet - ", in: ["Meet - abc-defg-hij"]), "Google Meet")
        // A scheduled Meet call titles its tab with an en or em dash (Hex detection.rs).
        for title in ["Meet – Design sync", "Meet — Design sync"] {
            let match = CallApps.meetingPages.first { CallApps.shows(title, page: $0) }
            XCTAssertEqual(match.map { CallApps.meetingName(match: $0, in: [title]) }, "Google Meet", title)
        }
        XCTAssertEqual(CallApps.meetingName(match: "| Microsoft Teams", in: ["Weekly sync | Microsoft Teams"]), "Microsoft Teams")
    }

    /// Meet's title entries count only at the start of a title, and the
    /// added call hosts only on their call pages (Neon on #259).
    func testCallPagesMatchOnlyCalls() {
        func page(_ string: String) -> String? { CallApps.meetingPages.first { CallApps.shows(string, page: $0) } }
        for call in ["Meet - abc-defg-hij", "Meet – Design sync", "Meet — Design sync",
                     "https://app.cal.com/video/8dKfzQ", "https://talk.brave.com/x1Yz", "https://meet.livekit.io/rooms/abc",
                     "https://video.simplepractice.com/r/abc", "https://call.element.io/room/#/standup",
                     "https://facetime.apple.com/join#v=1&p=abc"] {
            XCTAssertNotNil(page(call), call)
        }
        for other in ["Google Meet – Help", "Google Meet — Help", "Making Ends Meet — Wikipedia", "Google Meet - Sign in", "Meetups - Google Chrome",
                      "https://app.cal.com/bookings/upcoming", "https://cal.com/pricing", "https://livekit.io/",
                      "https://www.daily.co/products/", "https://doxy.me/sign-in", "https://app.coderpad.io/dashboard",
                      "https://web.groupme.com/chats", "https://facetime.apple.com/", "https://www.apple.com/facetime/"] {
            XCTAssertNil(page(other), other)
        }
    }

    /// Sound alone is a call only in a joined room: not on a site's home
    /// page, nor on a chat site that plays voice messages (Codex on #138).
    func testOnlyAJoinedCallRoomCountsOnSoundAlone() {
        for room in ["https://meet.google.com/abc-defg-hij", "https://meet.google.com/ABC-DEFG-HIJ?authuser=0",
                     "https://app.zoom.us/wc/81234567890/join", "https://app.zoom.us/wc/join/81234567890",
                     "https://vdo.ninja/?room=probe42&label=Owner", "https://meet.jit.si/WeeklySync"] {
            XCTAssertTrue(CallApps.isCallRoom(addresses: [room]), room)
        }
        for page in ["https://meet.google.com/", "https://meet.google.com/landing", "https://vdo.ninja/", "https://meet.jit.si/",
                     "https://meet.jit.si/static/close3.html", "https://zoom.us/j/81234567890",
                     "https://web.whatsapp.com/", "https://web.telegram.org/k/", "https://www.messenger.com/t/123",
                     "https://teams.microsoft.com/v2/", "https://discord.com/channels/1/2",
                     "https://www.google.com/search?q=https://meet.google.com/abc-defg-hij",
                     "https://mail.google.com/mail/u/0/#inbox?link=https://vdo.ninja/?room=x"] {
            XCTAssertFalse(CallApps.isCallRoom(addresses: [page]), page)
        }
        // Titles count only when no address could be read; any video can carry one.
        XCTAssertTrue(CallApps.isCallRoom(titles: ["Meet - abc-defg-hij"]))
        XCTAssertTrue(CallApps.isCallRoom(titles: ["Meet – abc-defg-hij"]))
        XCTAssertTrue(CallApps.isCallRoom(titles: ["Meet — abc-defg-hij - Google Chrome"]))
        XCTAssertFalse(CallApps.isCallRoom(titles: ["Meet – Design sync"]))
        // A scheduled title shaped like a code is no code.
        XCTAssertFalse(CallApps.isCallRoom(titles: ["Meet – dev-team-standup"]))
        XCTAssertTrue(CallApps.isCallRoom(titles: ["Zoom Meeting"]))
        XCTAssertFalse(CallApps.isCallRoom(titles: ["Google Meet"]))
        XCTAssertFalse(CallApps.isCallRoom(addresses: ["https://www.youtube.com/watch?v=x", "Zoom Meeting recap - YouTube"]))
    }

    /// A chat site is its host or a subdomain of it, not a host that only
    /// contains its name (Neon on #239); a Meet room's address starts with
    /// its host and a whole meeting code.
    func testChatHostsAndMeetRoomsMatchOnlyTheirOwnAddresses() {
        for host in ["web.whatsapp.com", "www.messenger.com", "messenger.com", "discord.com", "WEB.TELEGRAM.ORG"] {
            XCTAssertTrue(CallApps.isChat(host: host), host)
        }
        for host in ["notmessenger.com", "messenger.com.example.org", "xweb.whatsapp.com", "support.meet.google.com", "meet.google.com"] {
            XCTAssertFalse(CallApps.isChat(host: host), host)
        }
        XCTAssertTrue(CallWindowText.isMeetRoom(address: "https://meet.google.com/abc-defg-hij?authuser=0"))
        for address in ["https://meet.google.com/", "https://meet.google.com/abc-defg-hijk",
                        "https://www.google.com/url?q=https://meet.google.com/abc-defg-hij",
                        "https://accounts.google.com/?continue=https://meet.google.com/abc-defg-hij"] {
            XCTAssertFalse(CallWindowText.isMeetRoom(address: address), address)
        }
    }

    /// Granola's helper stands for Granola, so the offer never names the helper.
    func testHelperBelongsToTheOutermostApp() {
        XCTAssertEqual(CallDetector.containingBundle("/Applications/Granola.app/Contents/Frameworks/Granola Helper (MacOSMicAppsWithDevices).app"),
                       "/Applications/Granola.app")
        XCTAssertEqual(CallDetector.containingBundle("/Applications/Zoom.app/Contents/Frameworks/cpthost.app/Contents/Helpers/x.app"),
                       "/Applications/Zoom.app")
        XCTAssertNil(CallDetector.containingBundle("/Applications/Granola.app"))
    }

    private let running: [(bundleID: String, pid: pid_t)] = [
        ("com.google.Chrome", 100), ("com.google.Chrome.helper", 101),
        ("com.microsoft.edgemac.app.kjgfgldnnfoeklkmfkjfagphfepbbdan", 102),
        ("com.brave.Browser.app.kjgfgldnnfoeklkmfkjfagphfepbbdan", 103),
        ("com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan", 104),
        ("com.google.Chrome.app.Profile-1-kjgfgldnnfoeklkmfkjfagphfepbbdan", 105),
        ("com.google.Chrome.canary.app.kjgfgldnnfoeklkmfkjfagphfepbbdan", 106),
    ]
    private let news = BrowserPages.page(of: [BrowserPages.Window(titles: ["News"], addresses: ["https://news.example.com/"],
                                                                  url: URL(string: "https://news.example.com/"))])
    private let meetApp = BrowserPages.page(of: [BrowserPages.Window(titles: ["Meet – abc-defg-hij"], addresses: [], url: nil)])

    /// A browser's installed web apps are the running apps whose bundle ID is
    /// the browser's plus ".app."; another browser's web apps are not its own.
    func testWebAppsBelongToTheirBrowser() {
        XCTAssertEqual(CallDetector.webAppPIDs(of: "com.google.Chrome", in: running), [104, 105])
        XCTAssertEqual(CallDetector.webAppPIDs(of: "com.microsoft.edgemac", in: running), [102])
        XCTAssertEqual(CallDetector.webAppPIDs(of: "com.brave.Browser", in: running), [103])
        XCTAssertEqual(CallDetector.webAppPIDs(of: "com.microsoft.edgemac.Beta", in: running), [])
        // The speaker-name sampler reads a web app's window as its browser's.
        XCTAssertEqual(ScreenNameSampler.webAppBrowser("com.google.Chrome.app.boghcakoofjmnhbofmfhjggkpfgcgjod"), "com.google.Chrome")
        XCTAssertEqual(ScreenNameSampler.webAppBrowser("com.microsoft.edgemac.Beta.app.x"), "com.microsoft.edgemac.Beta")
        XCTAssertNil(ScreenNameSampler.webAppBrowser("com.google.Chrome"))
        XCTAssertNil(ScreenNameSampler.webAppBrowser("us.zoom.xos"))
    }

    /// Google Meet installed as a Chrome app shows its call from its own
    /// process. With a news site in Chrome's front tab, the call is still
    /// Google Meet, confirmed, read from the web app's window.
    func testACallInAnInstalledWebAppIsTheBrowsersCall() {
        XCTAssertNil(news.meeting)
        XCTAssertEqual(news.host, "news.example.com")
        var reads: [pid_t] = []
        let read = { (pid: pid_t) -> BrowserPages.Page in reads.append(pid); return pid == 104 ? self.meetApp : BrowserPages.Page() }
        let webApps = CallDetector.webAppPIDs(of: "com.google.Chrome", in: running)
        XCTAssertEqual(CallDetector.browserMeeting(id: "com.google.Chrome", browser: 100, page: news, capturing: true, held: nil, order: { [100] + webApps }, read: read),
                       .browser(bundleID: "com.google.Chrome", host: "Google Meet"))
        // The first web app that names the call ends the search.
        XCTAssertEqual(reads, [104])
        // A muted owner: no mic, but the web app's window, in front, is a
        // joined room (a Meet code in its title).
        XCTAssertEqual(CallDetector.browserMeeting(id: "com.google.Chrome", browser: 100, page: news, capturing: false, held: nil, order: { [100] + webApps }, read: read),
                       .browser(bundleID: "com.google.Chrome", host: "Google Meet"))
        // As measured on Chrome 158: the shim's window has only its title-bar
        // text, with a plain hyphen and a speaker while sound plays, and no
        // address. It is still Google Meet and a joined room, so a muted owner
        // still gets the call.
        let shim = BrowserPages.page(of: [BrowserPages.Window(titles: ["Meet - abc-defg-hij 🔊"], addresses: [], url: nil)])
        XCTAssertEqual(shim.meeting, "Google Meet")
        XCTAssertTrue(shim.room)
        XCTAssertNil(shim.host)
        // Once offered, the held call stays while that window shows its room.
        XCTAssertEqual(BrowserPages.page(of: [BrowserPages.Window(titles: ["Meet - abc-defg-hij 🔊"], addresses: [], url: nil)],
                                         seeking: "Google Meet").meeting, "Google Meet")
        XCTAssertEqual(CallDetector.browserMeeting(id: "com.google.Chrome", browser: 100, page: news, capturing: false, held: nil, order: { [100, 104] },
                                                   read: { _ in shim }),
                       .browser(bundleID: "com.google.Chrome", host: "Google Meet"))
        // No web app shows a call: nothing is confirmed.
        XCTAssertNil(CallDetector.browserMeeting(id: "com.google.Chrome", browser: 100, page: news, capturing: true, held: nil, order: { [100, 105] },
                                                 read: { _ in BrowserPages.Page() }))
    }

    /// A browser page that already names the call is the call; no web app is read.
    func testABrowserPageThatNamesTheCallReadsNoWebApp() {
        let meet = BrowserPages.page(of: [BrowserPages.Window(titles: ["Meet – abc-defg-hij"],
                                                              addresses: ["https://meet.google.com/abc-defg-hij"],
                                                              url: URL(string: "https://meet.google.com/abc-defg-hij"))])
        let source = CallDetector.browserMeeting(id: "com.google.Chrome", browser: 100, page: meet, capturing: true, held: nil,
                                                 order: { [100, 104] }) { _ in
            XCTFail("a web app was read")
            return BrowserPages.Page()
        }
        XCTAssertEqual(source, .browser(bundleID: "com.google.Chrome", host: "meet.google.com"))
    }

    /// Chrome is pid 100; its web apps are a Teams app (104), launched first,
    /// a Meet app (105) and one more (106). Another app (900) and a menu-bar
    /// item (layer 25) hold windows too.
    private let chromePID: pid_t = 100, teamsPID: pid_t = 104, meetPID: pid_t = 105, otherPID: pid_t = 106

    /// A browser that only plays has only its front window read (#138):
    /// the browser's own or a web app's, whichever is in front.
    func testOnlyTheFrontWindowIsReadWhileTheBrowserOnlyPlays() {
        let apps = [teamsPID, meetPID]
        // (a) Chrome's window is in front of the Meet app's: only Chrome's.
        XCTAssertEqual(CallDetector.pageReadOrder(apps, browser: chromePID, windows: [(900, 0), (chromePID, 0), (meetPID, 0), (teamsPID, 0)],
                                                  frontOnly: true), [chromePID])
        // (b) The Meet app's window is in front of Chrome's, behind another
        // app's and below a menu-bar item of Teams': only the Meet app.
        XCTAssertEqual(CallDetector.pageReadOrder(apps, browser: chromePID,
                                                  windows: [(teamsPID, 25), (900, 0), (meetPID, 0), (chromePID, 0), (teamsPID, 0)],
                                                  frontOnly: true), [meetPID])
        // Nothing of Chrome's on screen (minimized, another Space): none.
        XCTAssertEqual(CallDetector.pageReadOrder(apps, browser: chromePID, windows: [(900, 0)], frontOnly: true), [])
    }

    /// Chrome only plays: a YouTube web app (104) is in front, and Chrome's
    /// own window behind it has an idle joined Meet tab. The Meet tab is not
    /// a call, nor is it when Chrome's window is minimized; it is when
    /// Chrome's window is in front (Neon on 0.12.0).
    func testABrowserRoomBehindAWebAppIsNoCallWhileTheBrowserOnlyPlays() {
        let room = BrowserPages.page(of: [BrowserPages.Window(titles: ["Meet – abc-defg-hij"],
                                                              addresses: ["https://meet.google.com/abc-defg-hij"],
                                                              url: URL(string: "https://meet.google.com/abc-defg-hij"))])
        XCTAssertTrue(room.room)
        let youTube = BrowserPages.page(of: [BrowserPages.Window(titles: ["YouTube"], addresses: [], url: nil)])
        let webApps = CallDetector.webAppPIDs(of: "com.google.Chrome", in: running)
        func call(_ windows: [(pid: pid_t, layer: Int)]) -> CallSource? {
            let order = CallDetector.pageReadOrder(webApps, browser: chromePID, windows: windows, frontOnly: true)
            return CallDetector.browserMeeting(id: "com.google.Chrome", browser: chromePID, page: room, capturing: false, held: nil,
                                               order: { order }, read: { $0 == self.teamsPID ? youTube : BrowserPages.Page() })
        }
        XCTAssertNil(call([(teamsPID, 0), (chromePID, 0)]))
        XCTAssertNil(call([(900, 0), (teamsPID, 0)]))
        XCTAssertEqual(call([(chromePID, 0), (teamsPID, 0)]), .browser(bundleID: "com.google.Chrome", host: "meet.google.com"))
    }

    /// Captured or held, the browser and then every web app are read, front to back, so an idle
    /// Teams app launched earlier does not take the call a Meet app in front shows.
    func testWebAppsAreReadFrontToBack() {
        // (c) Launch order Teams, Meet; the Meet app's window is in front.
        let order = CallDetector.pageReadOrder([teamsPID, meetPID], browser: chromePID,
                                               windows: [(meetPID, 0), (chromePID, 0), (teamsPID, 0), (meetPID, 0)], frontOnly: false)
        XCTAssertEqual(order, [chromePID, meetPID, teamsPID])
        let teams = BrowserPages.page(of: [BrowserPages.Window(titles: ["Chat | Microsoft Teams"], addresses: ["https://teams.microsoft.com/v2/"],
                                                               url: URL(string: "https://teams.microsoft.com/v2/"))])
        let read = { (pid: pid_t) -> BrowserPages.Page in pid == self.teamsPID ? teams : pid == self.meetPID ? self.meetApp : BrowserPages.Page() }
        XCTAssertEqual(CallDetector.browserMeeting(id: "com.google.Chrome", browser: 100, page: news, capturing: true, held: nil, order: { order }, read: read),
                       .browser(bundleID: "com.google.Chrome", host: "Google Meet"))
        // In launch order, the idle Teams app would have named the call.
        XCTAssertEqual(CallDetector.browserMeeting(id: "com.google.Chrome", browser: 100, page: news, capturing: true, held: nil,
                                                   order: { [self.chromePID, self.teamsPID, self.meetPID] }, read: read),
                       .browser(bundleID: "com.google.Chrome", host: "teams.microsoft.com"))
        // (d) Web apps with no window on screen come last, in the order given.
        XCTAssertEqual(CallDetector.pageReadOrder([teamsPID, meetPID, otherPID], browser: chromePID,
                                                  windows: [(900, 0), (otherPID, 0), (chromePID, 0)], frontOnly: false),
                       [chromePID, otherPID, teamsPID, meetPID])
    }

    /// A call in Edge's installed Meet app is not Chrome's call.
    func testAnotherBrowsersWebAppIsIgnored() {
        let webApps = CallDetector.webAppPIDs(of: "com.google.Chrome", in: running)
        XCTAssertNil(CallDetector.browserMeeting(id: "com.google.Chrome", browser: 100, page: news, capturing: true, held: nil, order: { [100] + webApps },
                                                 read: { $0 == 102 ? self.meetApp : BrowserPages.Page() }))
    }

    /// A voice-note entry or title name for something the lists do not match would never apply.
    func testListsAgree() {
        XCTAssertTrue(CallApps.voiceNoteApps.isSubset(of: Set(CallApps.known.keys)))
        XCTAssertTrue(Set(CallApps.meetingTitles.keys).isSubset(of: Set(CallApps.meetingPages)))
        XCTAssertTrue(CallApps.meetTitles.isSubset(of: Set(CallApps.meetingPages)))
        XCTAssertTrue(Set(CallApps.chatPages).isSubset(of: Set(CallApps.meetingPages)))
    }
}
#endif
