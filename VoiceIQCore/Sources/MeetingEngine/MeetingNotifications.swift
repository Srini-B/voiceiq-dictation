#if os(macOS)
import AppKit
import Combine
import EventKit
import SwiftUI
@preconcurrency import UserNotifications

/// Local to this device. Connecting the calendar alone never asks to send alerts.
public struct MeetingNotificationToggle: View {
    @AppStorage(MeetingNotifications.key) private var enabled = false
    @State private var denied = false
    @State private var requesting = false

    public init() {}

    public var body: some View {
        Toggle("Notify me when meetings start", isOn: Binding(get: { enabled }, set: { on in
            requesting = true
            Task {
                let allowed = on ? (try? await UNUserNotificationCenter.current().requestAuthorization(options: .alert)) == true : false
                denied = on && !allowed
                SettingsStore.set(allowed, forKey: MeetingNotifications.key)
                requesting = false
            }
        }))
        .disabled(requesting)
        if denied {
            Text("Allow notifications for VoiceiQ in System Settings → Notifications.").font(.caption)
        }
    }
}

@MainActor
public final class MeetingNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let key = "meetingStartAlerts"
    private let center = UNUserNotificationCenter.current()
    private var subscriptions = Set<AnyCancellable>()
    private var updating = false
    private var dirty = false
    private let meetings: MeetingEngine
    private let record: (CalendarMeetings.Upcoming) -> Void
    private let panel = MeetingOfferPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
                                          backing: .buffered, defer: false)
    private var nextBoundary: Task<Void, Never>?

    public init(meetings: MeetingEngine, record: @escaping (CalendarMeetings.Upcoming) -> Void) {
        self.meetings = meetings
        self.record = record
        super.init()
        center.delegate = self
        center.setNotificationCategories([Self.category(linked: false), Self.category(linked: true)])
        let notifications = NotificationCenter.default
        let active = NSApplication.didBecomeActiveNotification
        notifications.publisher(for: .EKEventStoreChanged)
            .merge(with: notifications.publisher(for: .gtSettingDidChange), notifications.publisher(for: active))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self else { return }
                if note.name == .gtSettingDidChange,
                   ![Self.key, "calendarForMeetings"].contains(note.object as? String ?? "") { return }
                refresh()
            }.store(in: &subscriptions)
        // @Published sends before the property changes. Read phase on the next turn.
        meetings.$phase.receive(on: DispatchQueue.main).sink { [weak self] _ in
            if self?.meetings.isRecording == true { self?.panel.hideOffer() }
            self?.refresh()
        }.store(in: &subscriptions)
        Timer.publish(every: 60, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            if UserDefaults.standard.bool(forKey: Self.key) { self?.refresh() }
        }.store(in: &subscriptions)
    }

    private static func category(linked: Bool) -> UNNotificationCategory {
        let choice = MeetingAlert.Action(linked: linked)
        let action = UNNotificationAction(identifier: choice.rawValue, title: choice.title, options: [.foreground, .authenticationRequired])
        return UNNotificationCategory(identifier: linked ? "meeting.linked" : "meeting.room",
                                      actions: [action], intentIdentifiers: [], options: [.customDismissAction])
    }

    private var busy: Bool {
        if case .callDetected = meetings.phase { return true }
        return meetings.isRecording
    }

    /// A calendar alert that reached Notification Center first owns the offer
    /// for this service. A scheduled request alone is not proof of delivery.
    public func alreadyOffered(_ source: CallSource) async -> Bool {
        guard UserDefaults.standard.bool(forKey: Self.key) else { return false }
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        guard await allowed() else { return false }
        let now = Date()
        guard !Task.isCancelled, meetings.phase == .callDetected(source),
              let joined = CalendarMeetings.alerts(at: now, horizon: 1).first(where: {
            delivered.contains($0.id) && $0.isCurrent(at: now) && $0.matches(source)
        }) else { return false }
        withdraw(joined.id)
        return true
    }

    private func withdraw(_ id: String) {
        if panel.occurrence == id { panel.hideOffer() }
        center.removeDeliveredNotifications(withIdentifiers: [id])
        refresh()
    }

    private func updatePanel(_ alerts: [MeetingAlert], delivered: [String: Date], banners: Bool, now: Date) {
        nextBoundary?.cancel()
        // A background delivery doesn't call willPresent. Wake after the
        // banner, at event end, or on the regular calendar refresh.
        let boundaries = alerts.flatMap { alert in
            [(delivered[alert.id] ?? alert.meeting.start).addingTimeInterval(8), alert.end]
        }
        if let next = boundaries.filter({ $0 > now }).min() {
            nextBoundary = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
                if !Task.isCancelled { self?.refresh() }
            }
        }
        guard let alert = MeetingAlert.floating(alerts, delivered: delivered, at: now, banners: banners, busy: busy) else {
            panel.hideOffer()
            return
        }
        let id = alert.id
        panel.show(alert) { [weak self] choice in
            guard let self, panel.occurrence == id else { return }
            guard let choice else { withdraw(id); return }
            Task { await self.respond(id: id, action: choice.rawValue) }
        }
    }

    private func allowed() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        return status == .authorized && UserDefaults.standard.bool(forKey: Self.key)
            && SettingsStore().calendarForMeetings && CalendarMeetings.isAuthorized
    }

    // Serialize reads and adds: a change during an add must reconcile again
    // after it completes, or a cancelled invite can be put back on the queue.
    private func refresh() {
        dirty = true
        guard !updating else { return }
        updating = true
        Task {
            while dirty {
                dirty = false
                await reconcile()
            }
            updating = false
        }
    }

    private func reconcile() async {
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(MeetingAlert.prefix) }
        let notifications = await center.deliveredNotifications()
        let delivered = notifications.map(\.request.identifier).filter { $0.hasPrefix(MeetingAlert.prefix) }
        let settings = await center.notificationSettings()
        let enabled = await allowed()
        guard !dirty else { return }
        let now = Date()
        let alerts = enabled && !meetings.isRecording ? CalendarMeetings.alerts(at: now, horizon: 7 * 86400) : []
        let dates = Dictionary(notifications.map { ($0.request.identifier, $0.date) }, uniquingKeysWith: max)
        updatePanel(alerts, delivered: dates, banners: settings.alertStyle == .banner && settings.alertSetting == .enabled, now: now)
        let future = MeetingAlert.pending(alerts, at: now, busy: busy).filter { alert in
            // Dismissing a pill leaves detectedSource set until the call ends.
            // Keep unrelated meetings and later occurrences on the schedule.
            guard let source = meetings.detectedSource, alert.meeting.start.timeIntervalSince(now) <= 60 else { return true }
            return !alert.matches(source)
        }
        let wanted = Set(future.map(\.id))
        let current = Set(alerts.filter { $0.isCurrent(at: now) }.map(\.id))
        // A request due this instant may still be crossing to Notification Center.
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { !wanted.contains($0) && (busy || !current.contains($0)) })
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter { !current.contains($0) })
        for alert in future where !pending.contains(alert.id) && !delivered.contains(alert.id) {
            guard !dirty, !busy else { return }
            let delay = alert.meeting.start.timeIntervalSinceNow
            guard delay > 0 else { continue }
            let content = UNMutableNotificationContent()
            content.title = "A calendar meeting is starting"
            content.body = "Recording starts only if you choose to record."
            content.categoryIdentifier = Self.category(linked: alert.meeting.join != nil).identifier
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger))
        }
    }

    nonisolated public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await present(id: notification.request.identifier) ? [.banner, .list] : []
    }

    private func present(id: String) async -> Bool {
        guard await allowed(), !busy else { return false }
        let now = Date()
        return CalendarMeetings.alerts(at: now, horizon: 1).contains { $0.id == id && $0.isCurrent(at: now) }
    }

    nonisolated public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   didReceive response: UNNotificationResponse) async {
        await respond(id: response.notification.request.identifier, action: response.actionIdentifier)
    }

    private func respond(id: String, action: String) async {
        if action == UNNotificationDismissActionIdentifier { withdraw(id); return }
        guard MeetingAlert.Action(rawValue: action) != nil, await allowed() else { return }
        let now = Date()
        guard let meeting = MeetingAlert.resolve(id: id, action: action,
            in: CalendarMeetings.alerts(at: now, horizon: 1), at: now, busy: meetings.isRecording) else { return }
        record(meeting)
    }
}
#endif
