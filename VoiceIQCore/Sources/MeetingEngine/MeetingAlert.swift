#if os(macOS)
import Foundation

struct MeetingAlert: Sendable {
    let id: String
    let meeting: CalendarMeetings.Upcoming
    let end: Date

    var actionTitle: String { meeting.join == nil ? "Record" : "Join & Record" }

    func isCurrent(at now: Date) -> Bool {
        meeting.start <= now && now < end
    }

    func matches(_ source: CallSource) -> Bool {
        guard let host = meeting.join?.url.host?.lowercased() else { return false }
        return CalendarMeetings.services(of: source).contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Admit only starts observed while running. Re-read the title on each
    /// refresh, but never add a dismissed or already-recorded occurrence back.
    struct Offers {
        var lastCheck: Date
        private var pending = Set<String>()
        private(set) var shown = Set<String>()

        init(lastCheck: Date) { self.lastCheck = lastCheck }

        mutating func update(_ alerts: [MeetingAlert], at now: Date, recording: Bool,
                             source: CallSource?) -> MeetingAlert? {
            defer { lastCheck = now }
            // Detection doesn't offer calls during recording. Retire the
            // evidence here so a later call can get its own offer.
            let current = recording ? [] : alerts.filter { $0.isCurrent(at: now) }
            shown.formIntersection(current.map(\.id))
            let eligible = current.filter { alert in
                source.map(alert.matches) != true &&
                (pending.contains(alert.id) || (alert.meeting.start > lastCheck && now.timeIntervalSince(alert.meeting.start) <= 60))
            }
            pending = Set(eligible.map(\.id))
            return eligible.min { ($0.meeting.start, $0.id) < ($1.meeting.start, $1.id) }
        }

        mutating func presented(_ id: String) { shown.insert(id) }

        // A second call on the same service need not be the same meeting.
        mutating func cover(_ source: CallSource, in alerts: [MeetingAlert], at now: Date) -> String? {
            guard let match = alerts.first(where: { shown.contains($0.id) && $0.isCurrent(at: now) && $0.matches(source) })
            else { return nil }
            shown.remove(match.id)
            pending.remove(match.id)
            return match.id
        }

        mutating func consume(_ id: String) -> Bool { pending.remove(id) != nil }
    }
}
#endif
