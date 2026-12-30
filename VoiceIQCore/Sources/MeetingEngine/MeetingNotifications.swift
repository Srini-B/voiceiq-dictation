#if os(macOS)
import AppKit
import Combine
import EventKit
import SwiftUI

public struct MeetingNotificationToggle: View {
    @AppStorage(MeetingNotifications.key) private var enabled = false

    public init() {}

    public var body: some View {
        Toggle("Notify me when meetings start", isOn: Binding(get: { enabled }, set: {
            SettingsStore.set($0, forKey: MeetingNotifications.key)
        }))
        .help("Show the invite title in a floating panel while VoiceiQ is running.")
    }
}

@MainActor
public final class MeetingNotifications {
    static let key = "meetingStartAlerts"
    public let panel = MeetingOfferPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
                                        backing: .buffered, defer: false)
    private let meetings: MeetingEngine
    private let record: (CalendarMeetings.Upcoming, CallSource?) -> Void
    private var subscriptions = Set<AnyCancellable>()
    private var nextBoundary: Task<Void, Never>?
    private var offers = MeetingAlert.Offers(lastCheck: Date())
    private var displayed: (id: String, title: String, source: CallSource?)?

    public init(meetings: MeetingEngine, record: @escaping (CalendarMeetings.Upcoming, CallSource?) -> Void) {
        self.meetings = meetings
        self.record = record
        let notifications = NotificationCenter.default
        notifications.publisher(for: .EKEventStoreChanged)
            .merge(with: notifications.publisher(for: .gtSettingDidChange),
                   notifications.publisher(for: NSApplication.didBecomeActiveNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self else { return }
                if note.name == .gtSettingDidChange,
                   ![Self.key, "calendarForMeetings"].contains(note.object as? String ?? "") { return }
                refresh()
            }.store(in: &subscriptions)
        meetings.$phase.combineLatest(meetings.$detectedSource.removeDuplicates())
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        Timer.publish(every: 60, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.refresh()
        }.store(in: &subscriptions)
    }

    private var enabled: Bool {
        UserDefaults.standard.bool(forKey: Self.key) && SettingsStore().calendarForMeetings && CalendarMeetings.isAuthorized
    }

    public func alreadyOffered(_ source: CallSource) -> Bool {
        guard enabled, !offers.shown.isEmpty || offers.joined != nil else { return false }
        let now = Date()
        return offers.cover(source, in: CalendarMeetings.alerts(at: now), at: now) != nil
    }

    private func refresh() {
        nextBoundary?.cancel()
        let now = Date()
        guard enabled else {
            // Reconnecting must not surface starts from before opt-in.
            offers = .init(lastCheck: .distantFuture)
            if let displayed { panel.hideOffer(id: displayed.id) }
            displayed = nil
            return
        }
        let alerts = CalendarMeetings.alerts(at: now)
        let next = alerts.flatMap { [$0.meeting.start, $0.end] }.filter { $0 > now }.min()
        if let next {
            nextBoundary = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
                if !Task.isCancelled { self?.refresh() }
            }
        }
        let offer = offers.update(alerts, at: now, recording: meetings.isRecording, source: meetings.detectedSource)
        let showingCall: Bool
        if case .callDetected = meetings.phase { showingCall = true } else { showingCall = false }
        guard let alert = offer, !showingCall else {
            if let displayed { panel.hideOffer(id: displayed.id) }
            displayed = nil
            return
        }
        let id = alert.id
        guard panel.occurrence != id || displayed?.title != alert.meeting.title ||
              displayed?.source != alert.joinedSource else { return }
        let time = Text(alert.meeting.start, style: .time)
        let message = alert.meeting.join.map { Text("\($0.app) · \(time)") } ?? time
        panel.show(id: id, title: alert.meeting.title, message: message, primary: alert.actionTitle,
                   secondary: "Dismiss", onPrimary: { [weak self] in self?.respond(id, record: true) },
                   onSecondary: { [weak self] in self?.respond(id, record: false) })
        if panel.occurrence == id {
            displayed = (id, alert.meeting.title, alert.joinedSource)
            offers.presented(id)
        }
    }

    private func respond(_ id: String, record shouldRecord: Bool) {
        let joinedSource = offers.joined?.id == id ? offers.joined?.source : displayed?.source
        guard panel.occurrence == id, offers.consume(id) else { return }
        panel.hideOffer(id: id)
        displayed = nil
        defer { refresh() }
        guard shouldRecord, enabled, !meetings.isRecording else { return }
        let now = Date()
        guard let alert = CalendarMeetings.alerts(at: now).first(where: { $0.id == id && $0.isCurrent(at: now) }) else { return }
        // Detection can change before its queued refresh redraws the button.
        let source = meetings.detectedSource.flatMap { alert.matches($0) ? $0 : nil }
        guard joinedSource == nil || joinedSource == source else { return }
        record(alert.meeting, source)
    }
}
#endif
