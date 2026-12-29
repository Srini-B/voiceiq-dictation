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

    func testMeetingAlertRoutesOnlyExplicitCurrentActions() {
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
        let later = alert("later", linked: true, offset: 15)
        let next = alert("next", linked: false, offset: 1)
        let snapshot = [room, later, call, next, later]
        let zoom = CallSource.app(bundleID: "us.zoom.xos", name: "Zoom")
        XCTAssertTrue(call.matches(zoom))
        XCTAssertFalse(room.matches(zoom))
        XCTAssertFalse(call.matches(.browser(bundleID: "browser", host: "meet.google.com")))
        let early = now.addingTimeInterval(-0.05)
        XCTAssertTrue(call.canPresent(at: early, source: nil))
        XCTAssertFalse(call.canPresent(at: early, source: zoom))
        XCTAssertFalse(alert("empty", linked: true, duration: 0).canPresent(at: early, source: nil))
        XCTAssertTrue(next.canPresent(at: now, source: nil))
        XCTAssertFalse(next.canPresent(at: early, source: nil))
        XCTAssertNil(MeetingAlert.resolve(id: call.id, action: "voiceiq.join-record", in: snapshot, at: early, busy: false))
        XCTAssertFalse(call.isCurrent(at: early))
        XCTAssertFalse(later.canPresent(at: now, source: nil))
        XCTAssertFalse(call.canPresent(at: now, source: zoom))
        XCTAssertTrue(room.canPresent(at: now, source: zoom))
        let both = [room.id: now, call.id: now]
        for events in [[call, room], [room, call]] {
            XCTAssertEqual(MeetingAlert.floating(events, delivered: both, at: now.addingTimeInterval(8), banners: true, busy: false)?.id, call.id)
        }
        XCTAssertEqual(MeetingAlert.pending(snapshot, at: now, busy: false).map(\.id), ["next", "later"])
        XCTAssertTrue(MeetingAlert.pending(snapshot, at: now, busy: true).isEmpty)
        func route(_ id: String, _ action: String, busy: Bool = false,
                   events: [MeetingAlert]? = nil) -> CalendarMeetings.Upcoming? {
            MeetingAlert.resolve(id: id, action: action, in: events ?? snapshot, at: now, busy: busy)
        }
        XCTAssertEqual(route("call", "voiceiq.join-record"), call.meeting)
        XCTAssertEqual(route("room", "voiceiq.record"), room.meeting)
        XCTAssertNil(route("room", "voiceiq.join-record"))
        XCTAssertNil(route("call", "default"))
        XCTAssertNil(route("call", "dismiss"))
        XCTAssertNil(route("call", "voiceiq.join-record", busy: true))
        XCTAssertNil(route("call", "voiceiq.join-record", events: [room, later]))
        XCTAssertNil(route("later", "voiceiq.join-record"))
        XCTAssertNil(route("call", "voiceiq.record"))
        XCTAssertEqual(MeetingAlert.Action(linked: true).title, "Join & Record")
        XCTAssertEqual(MeetingAlert.Action(linked: false).title, "Record")
        XCTAssertFalse(alert("ended", linked: true, offset: -60, duration: 60).isCurrent(at: now))
        let late = alert("late", linked: true, offset: -1799)
        XCTAssertEqual(route("late", "voiceiq.join-record", events: [late]), late.meeting)
        let delivered = [late.id: late.meeting.start]
        XCTAssertEqual(MeetingAlert.floating([late], delivered: delivered, at: now, banners: true, busy: false)?.id, late.id)
        XCTAssertNil(MeetingAlert.floating([late], delivered: delivered, at: late.end, banners: true, busy: false))
        XCTAssertNil(MeetingAlert.floating([late], delivered: [:], at: now, banners: true, busy: false))
        XCTAssertNil(MeetingAlert.floating([], delivered: delivered, at: now, banners: true, busy: false))
        XCTAssertNil(MeetingAlert.floating([late], delivered: delivered, at: now, banners: false, busy: false))
        XCTAssertNil(MeetingAlert.floating([late], delivered: delivered, at: now, banners: true, busy: true))
        XCTAssertNil(MeetingAlert.floating([call], delivered: [call.id: now], at: now, banners: true, busy: false))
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
