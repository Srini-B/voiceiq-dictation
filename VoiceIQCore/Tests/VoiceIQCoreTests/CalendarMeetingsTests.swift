#if os(macOS)
import Combine
import XCTest
@testable import VoiceIQCore

final class CalendarMeetingsTests: XCTestCase {
    @MainActor func testDismissedCallPublishesItsEndWhileIdle() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = MeetingEngine(clients: .keyless, store: MeetingStore(root: root))
        let zoom = CallSource.app(bundleID: "us.zoom.xos", name: "Zoom")
        engine.detected(zoom)
        engine.dismissDetectedCall(quiet: false)
        XCTAssertEqual(engine.phase, .idle)
        var sources = [CallSource?]()
        let observation = engine.$detectedSource.sink { sources.append($0) }
        withExtendedLifetime(observation) { engine.detected(nil) }
        XCTAssertEqual(engine.phase, .idle)
        XCTAssertEqual(sources, [zoom, nil])
    }

    func testSinglePanelTracksStartsWithoutRepeatingDismissedMeetings() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let link = CalendarMeetings.Upcoming.Join(app: "Zoom", url: URL(string: "https://zoom.us/j/123")!)
        func alert(_ id: String, linked: Bool, offset: TimeInterval = 0, duration: TimeInterval = 1800) -> MeetingAlert {
            let start = now.addingTimeInterval(offset)
            let meeting = CalendarMeetings.Upcoming(title: id, start: start, join: linked ? link : nil,
                                                   event: .init(title: id, attendees: ["Alex"]))
            return MeetingAlert(id: id, meeting: meeting, end: start.addingTimeInterval(duration))
        }
        let room = alert("room", linked: false)
        let call = alert("call", linked: true)
        let next = alert("next", linked: false, offset: 1)
        let snapshot = [room, call, next, call]
        let zoom = CallSource.app(bundleID: "us.zoom.xos", name: "Zoom")
        XCTAssertTrue(call.matches(zoom))
        XCTAssertFalse(room.matches(zoom))
        XCTAssertFalse(call.matches(.browser(bundleID: "browser", host: "meet.google.com")))
        let early = now.addingTimeInterval(-0.05)
        var offers = MeetingAlert.Offers(lastCheck: early)
        XCTAssertNil(offers.update(snapshot, at: early, recording: false, source: nil))
        XCTAssertEqual(offers.update(snapshot, at: now, recording: false, source: nil)?.actionTitle, "Join & Record")
        offers.presented(call.id)
        var renamed = call.meeting
        renamed.title = "Weekly product sync"
        let edited = MeetingAlert(id: call.id, meeting: renamed, end: call.end)
        let later = now.addingTimeInterval(120)
        XCTAssertEqual(offers.update([edited, room], at: later, recording: false, source: nil)?.meeting.title, renamed.title)
        XCTAssertTrue(offers.consume(call.id))
        XCTAssertFalse(offers.consume(call.id))
        XCTAssertEqual(offers.update(snapshot, at: later, recording: false, source: nil)?.actionTitle, "Record")
        XCTAssertEqual(offers.cover(zoom, in: snapshot, at: later), call.id)
        XCTAssertNil(offers.cover(zoom, in: snapshot, at: later))
        XCTAssertNil(offers.update([call], at: later, recording: false, source: nil))
        XCTAssertNil(offers.update(snapshot, at: call.end, recording: false, source: nil))
        XCTAssertTrue(offers.shown.isEmpty)

        offers = .init(lastCheck: early)
        XCTAssertNil(offers.update([call], at: now, recording: false, source: zoom))
        XCTAssertNil(offers.update([call], at: now, recording: false, source: nil))
        XCTAssertNil(offers.update([next], at: next.meeting.start, recording: true, source: nil))
        XCTAssertNil(offers.update([next], at: later, recording: false, source: nil))

        // Joining from the panel starts capture before the detector sees Zoom.
        offers = .init(lastCheck: early)
        XCTAssertEqual(offers.update([call], at: now, recording: false, source: nil)?.id, call.id)
        offers.presented(call.id)
        XCTAssertTrue(offers.consume(call.id))
        XCTAssertNil(offers.update([call], at: now, recording: true, source: zoom))
        XCTAssertNil(offers.update([call], at: later, recording: false, source: nil))
        XCTAssertNil(offers.cover(zoom, in: [call], at: later))

        offers = .init(lastCheck: early)
        XCTAssertNil(offers.update([call], at: now.addingTimeInterval(61), recording: false, source: nil))
        offers = .init(lastCheck: early)
        XCTAssertEqual(offers.update([call], at: now.addingTimeInterval(60), recording: false, source: nil)?.id, call.id)
        offers.presented(call.id)
        let showPill = offers.cover(zoom, in: [call], at: later) == nil
        let panel = offers.update([call], at: later, recording: false, source: zoom)
        XCTAssertFalse(showPill)
        XCTAssertEqual(panel?.id, call.id)
        XCTAssertEqual(panel?.actionTitle, "Record")
        XCTAssertEqual(panel?.joinedSource, zoom)
        offers.presented(call.id)
        XCTAssertEqual(offers.update([edited], at: later, recording: false, source: zoom)?.meeting.title, renamed.title)
        let kept = offers
        XCTAssertTrue(offers.consume(call.id))
        XCTAssertNil(offers.update([call], at: later, recording: false, source: zoom))
        offers = kept
        XCTAssertNil(offers.update([call], at: later, recording: false, source: nil))
        XCTAssertNil(offers.cover(zoom, in: [call], at: later))
        XCTAssertNil(offers.update([call], at: later, recording: false, source: zoom))
        offers = kept
        XCTAssertNil(offers.update([call], at: later, recording: true, source: zoom))
        offers = kept
        XCTAssertNil(offers.update([call], at: call.end, recording: false, source: zoom))

        // Browser → app in one detector poll, before refresh sees the gap.
        let browser = CallSource.browser(bundleID: "com.google.Chrome", host: "zoom.us")
        offers = .init(lastCheck: early)
        XCTAssertEqual(offers.update([call], at: now, recording: false, source: nil)?.id, call.id)
        offers.presented(call.id)
        XCTAssertEqual(offers.cover(browser, in: [call], at: now), call.id)
        XCTAssertEqual(offers.joined?.source, browser) // Available before the first redraw.
        XCTAssertEqual(offers.update([call], at: now, recording: false, source: browser)?.joinedSource, browser)
        XCTAssertEqual(offers.cover(zoom, in: [call], at: now), call.id)
        XCTAssertEqual(offers.update([call], at: now, recording: false, source: zoom)?.joinedSource, zoom)
        XCTAssertTrue(offers.consume(call.id))
        XCTAssertNil(offers.update([call], at: later, recording: false, source: zoom))
        XCTAssertEqual(offers.cover(browser, in: [call], at: later), call.id)
        XCTAssertNil(offers.update([call], at: later, recording: false, source: browser))

        // A quiet call publishes a source without calling the offer handler.
        offers = .init(lastCheck: early)
        XCTAssertEqual(offers.update([call], at: now, recording: false, source: nil)?.id, call.id)
        offers.presented(call.id)
        XCTAssertNil(offers.update([call], at: now, recording: false, source: zoom))
        XCTAssertNil(offers.update([call], at: later, recording: false, source: nil))
        XCTAssertNil(offers.cover(zoom, in: [call], at: later))

        // A backwards clock correction must not undo Dismiss or block new IDs.
        offers = .init(lastCheck: early)
        XCTAssertEqual(offers.update([call], at: now, recording: false, source: nil)?.id, call.id)
        offers.presented(call.id)
        XCTAssertTrue(offers.consume(call.id))
        XCTAssertNil(offers.update([call], at: early, recording: false, source: nil))
        XCTAssertEqual(offers.update([call, room], at: now, recording: false, source: nil)?.id, room.id)
    }

    /// Join goes to the call, not to the first link in the invite.
    func testJoinLinkIsTheCallServiceLink() {
        let notes = """
        Agenda: https://docs.google.com/document/d/abc
        Chat: https://acme.slack.com/archives/C123
        Join: https://acme.zoom.us/j/123456789?pwd=xyz
        Backup: https://meet.google.com/abc-defg-hij
        """
        XCTAssertEqual(CalendarMeetings.joinLink(in: notes),
                       .init(app: "Zoom", url: URL(string: "https://acme.zoom.us/j/123456789?pwd=xyz")!, bundleIDs: ["us.zoom.xos"]))
        XCTAssertEqual(CalendarMeetings.joinLink(in: "Room 4 https://teams.microsoft.com/l/meetup-join/19%3a")?.app, "Teams")
        XCTAssertNil(CalendarMeetings.joinLink(in: "https://acme.slack.com/huddle https://notzoom.us/j/1"))
    }

    /// Two overlapping meetings: the call's own service decides, else the one
    /// under way, else none rather than the later one.
    func testOverlappingMeetingsMatchByCallServiceOrNotAtAll() {
        typealias E = (name: String, start: Date, text: String)
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let standup: E = ("standup", now.addingTimeInterval(-1800), "https://meet.google.com/abc-defg-hij")
        let vendor: E = ("vendor", now.addingTimeInterval(-120), "Join https://acme.zoom.us/j/1")
        let soon: E = ("soon", now.addingTimeInterval(300), "Room 4")
        func pick(_ events: [E], _ source: CallSource?) -> String? {
            CalendarMeetings.pick(events, at: now, services: source.map(CalendarMeetings.services(of:)) ?? [], start: \.start, text: \.text)?.name
        }
        let meet = CallSource.browser(bundleID: "com.google.Chrome", host: "meet.google.com")
        let zoom = CallSource.app(bundleID: "us.zoom.xos", name: "Zoom")
        XCTAssertNil(pick([standup], zoom))
        XCTAssertNil(pick([vendor], meet))
        XCTAssertNil(pick([vendor], .browser(bundleID: "net.imput.helium", host: "Google Meet")))
        XCTAssertEqual(pick([standup], nil), "standup")
        XCTAssertEqual(pick([("agenda", now, "https://docs.google.com/document/d/abc")], zoom), "agenda")
        XCTAssertEqual(pick([("both", now, standup.text + " " + vendor.text)], zoom), "both")
        XCTAssertEqual(pick([standup, vendor], meet), "standup")
        XCTAssertEqual(pick([standup, vendor], zoom), "vendor")
        XCTAssertNil(pick([standup, vendor], nil))
        XCTAssertNil(pick([standup, vendor], .app(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")))
        XCTAssertEqual(pick([standup, soon], nil), "standup")
        XCTAssertEqual(pick([soon], zoom), "soon")
        let teamsLive: E = ("teams", now.addingTimeInterval(-600), "https://teams.live.com/meet/123")
        XCTAssertEqual(pick([teamsLive], .browser(bundleID: "com.google.Chrome", host: "teams.microsoft.com")), "teams")
        XCTAssertEqual(pick([vendor, teamsLive], .app(bundleID: "com.microsoft.teams2", name: "Microsoft Teams")), "teams")
        // Two under way and one about to start: none, not the one about to start (Neon).
        XCTAssertNil(pick([standup, vendor, soon], nil))
        XCTAssertNil(pick([(name: "fake", start: now, text: "https://notzoom.us/j/1"), standup], zoom))
    }

    func testWhenCountsMinutesForTheFirstHour() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertEqual(CalendarMeetings.when(now.addingTimeInterval(-120), now: now), "Now")
        XCTAssertEqual(CalendarMeetings.when(now.addingTimeInterval(30), now: now), "in 1 min")
        XCTAssertEqual(CalendarMeetings.when(now.addingTimeInterval(59 * 60), now: now), "in 59 min")
        XCTAssertFalse(CalendarMeetings.when(now.addingTimeInterval(61 * 60), now: now).hasPrefix("in "))
    }

    /// A Keychain save posts a settings change from a background task; the
    /// model built on the main actor must take it there, not trap (a fresh
    /// Mac crashed opening Settings › Advanced, 2026-11-28).
    @MainActor
    func testNextMeetingModelTakesSettingChangesFromBackgroundThreads() async {
        let model = NextMeetingModel()
        let before = model.now
        try? await Task.sleep(for: .milliseconds(10))
        await Task.detached {
            NotificationCenter.default.post(name: .gtSettingDidChange, object: "calendarForMeetings")
            NotificationCenter.default.post(name: .gtSettingDidChange, object: "apiKey")
            NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        }.value
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertGreaterThan(model.now, before, "the calendar setting change should refresh the model")
    }
}
#endif
