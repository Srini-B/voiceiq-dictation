#if os(macOS)
import Foundation

struct MeetingAlert: Sendable {
    static let prefix = "voiceiq.meeting."
    let id: String
    let meeting: CalendarMeetings.Upcoming
    let end: Date

    enum Action: String {
        case joinAndRecord = "voiceiq.join-record"
        case record = "voiceiq.record"

        init(linked: Bool) { self = linked ? .joinAndRecord : .record }

        var title: String { self == .joinAndRecord ? "Join & Record" : "Record" }
    }

    func isCurrent(at now: Date) -> Bool {
        meeting.start <= now && now < end
    }

    // Notification Center can fire just before the requested instant. Only
    // presentation gets this tolerance; recording still requires isCurrent.
    func canPresent(at now: Date, source: CallSource?) -> Bool {
        meeting.start < end && meeting.start.timeIntervalSince(now) <= 1 && now < end && source.map(matches) != true
    }

    private static func earlier(_ lhs: Self, _ rhs: Self) -> Bool {
        (lhs.meeting.start, lhs.id) < (rhs.meeting.start, rhs.id)
    }

    /// Notification Center owns dismissal. Never resurrect a cleared banner
    /// from the calendar, even after relaunch. Show one offer at a time.
    static func floating(_ alerts: [Self], delivered: [String: Date], at now: Date,
                         banners: Bool, busy: Bool) -> Self? {
        guard banners, !busy else { return nil }
        return alerts.filter { alert in
            guard let shown = delivered[alert.id], alert.isCurrent(at: now) else { return false }
            return now.timeIntervalSince(shown) >= 8
        }.min(by: earlier)
    }

    func matches(_ source: CallSource) -> Bool {
        guard let host = meeting.join?.url.host?.lowercased() else { return false }
        return CalendarMeetings.services(of: source).contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func pending(_ alerts: [Self], at now: Date, busy: Bool) -> [Self] {
        guard !busy else { return [] }
        var seen = Set<String>()
        return Array(alerts.filter { $0.meeting.start > now && $0.meeting.start < $0.end && seen.insert($0.id).inserted }
            .sorted(by: earlier).prefix(48))
    }

    /// Resolve against a fresh calendar snapshot, never against the next
    /// meeting by time. A default tap or dismissal is not a recording action.
    static func resolve(id: String, action: String, in alerts: [Self], at now: Date,
                        busy: Bool) -> CalendarMeetings.Upcoming? {
        guard !busy, let choice = Action(rawValue: action),
              let alert = alerts.first(where: { $0.id == id && $0.isCurrent(at: now) }),
              choice == Action(linked: alert.meeting.join != nil)
        else { return nil }
        return alert.meeting
    }
}
#endif
