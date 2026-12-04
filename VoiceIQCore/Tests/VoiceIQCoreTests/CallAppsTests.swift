#if os(macOS)
import XCTest
@testable import VoiceIQCore

final class CallAppsTests: XCTestCase {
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

    /// A voice-note entry or title name for something the lists do not match would never apply.
    func testListsAgree() {
        XCTAssertTrue(CallApps.voiceNoteApps.isSubset(of: Set(CallApps.known.keys)))
        XCTAssertTrue(Set(CallApps.meetingTitles.keys).isSubset(of: Set(CallApps.meetingPages)))
        XCTAssertTrue(CallApps.meetTitles.isSubset(of: Set(CallApps.meetingPages)))
        XCTAssertTrue(Set(CallApps.chatPages).isSubset(of: Set(CallApps.meetingPages)))
    }
}
#endif
