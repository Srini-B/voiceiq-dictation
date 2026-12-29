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
        Toggle("Notify me when meetings start", isOn: Binding(get: { enabled && !denied }, set: { on in
            requesting = true
            Task {
                let allowed = on ? (try? await UNUserNotificationCenter.current().requestAuthorization(options: .alert)) == true : false
                denied = on && !allowed
                SettingsStore.set(allowed, forKey: MeetingNotifications.key)
                requesting = false
            }
        }))
        .disabled(requesting)
        .task { await checkPermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await checkPermission() }
        }
        if denied {
            Text("Allow notifications for VoiceiQ in System Settings → Notifications.").font(.caption)
        }
    }

    private func checkPermission() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if !requesting { denied = status == .denied || (enabled && status != .authorized) }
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
    private var consumed = Set<String>()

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
        // A dismissed call can end while phase stays idle. Restore the next
        // meeting's alert immediately, reading both values after willSet.
        meetings.$phase.combineLatest(meetings.$detectedSource.removeDuplicates())
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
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
              let joined = CalendarMeetings.alerts(at: now, horizon: 2).first(where: {
            delivered.contains($0.id) && $0.canPresent(at: now, source: nil) && $0.matches(source)
        }) else { return false }
        return consume(joined.id)
    }

    // Claim before any suspension, including the hop out of a panel click.
    // A stale delivery snapshot must not reopen the panel during validation.
    private func consume(_ id: String) -> Bool {
        guard id.hasPrefix(MeetingAlert.prefix), consumed.insert(id).inserted else { return false }
        if panel.occurrence == id { panel.hideOffer() }
        center.removeDeliveredNotifications(withIdentifiers: [id])
        refresh()
        return true
    }

    private func updatePanel(_ alerts: [MeetingAlert], delivered: [String: Date], banners: Bool, now: Date) {
        nextBoundary?.cancel()
        // Background deliveries skip willPresent. Recheck live calls when
        // suppression begins, then refresh after the banner and at event end.
        let boundaries = alerts.flatMap { alert in
            [alert.meeting.start.addingTimeInterval(-60),
             (delivered[alert.id] ?? alert.meeting.start).addingTimeInterval(8), alert.end]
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
            guard let self, panel.occurrence == id, consume(id), let choice else { return }
            Task { await self.perform(id: id, action: choice.rawValue) }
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
        let snapshot = enabled && !meetings.isRecording ? CalendarMeetings.alerts(at: now, horizon: 7 * 86400) : []
        if enabled && !meetings.isRecording {
            consumed.formIntersection(Set(snapshot.map(\.id)).union(delivered))
        }
        // Keep delivered evidence for the HUD while it checks a new call.
        // After dismissal a live source can remain even in the idle phase.
        let alerts = snapshot.filter { alert in
            guard !consumed.contains(alert.id) else { return false }
            guard !busy, let source = meetings.detectedSource,
                  alert.meeting.start.timeIntervalSince(now) <= 60 else { return true }
            return !alert.matches(source)
        }
        let dates = Dictionary(notifications.map { ($0.request.identifier, $0.date) }, uniquingKeysWith: max)
        updatePanel(alerts, delivered: dates, banners: settings.alertStyle == .banner && settings.alertSetting == .enabled, now: now)
        let future = MeetingAlert.pending(alerts, at: now, busy: busy)
        let wanted = Set(future.map(\.id))
        let current = Set(alerts.filter { $0.canPresent(at: now, source: nil) }.map(\.id))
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
        guard await allowed(), !busy, !consumed.contains(id) else { return false }
        let now = Date()
        return CalendarMeetings.alerts(at: now, horizon: 2).contains {
            $0.id == id && $0.canPresent(at: now, source: meetings.detectedSource)
        }
    }

    nonisolated public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   didReceive response: UNNotificationResponse) async {
        await respond(id: response.notification.request.identifier, action: response.actionIdentifier)
    }

    private func respond(id: String, action: String) async {
        guard consume(id), MeetingAlert.Action(rawValue: action) != nil else { return }
        await perform(id: id, action: action)
    }

    private func perform(id: String, action: String) async {
        guard await allowed(), !meetings.isRecording else { return }
        var now = Date()
        var alerts = CalendarMeetings.alerts(at: now, horizon: 2)
        if let early = alerts.first(where: { $0.id == id && $0.meeting.start > now && $0.canPresent(at: now, source: nil) }) {
            do { try await Task.sleep(for: .seconds(early.meeting.start.timeIntervalSince(now))) }
            catch { return }
            guard await allowed() else { return }
            now = Date()
            alerts = CalendarMeetings.alerts(at: now, horizon: 2)
        }
        guard let meeting = MeetingAlert.resolve(id: id, action: action, in: alerts, at: now,
                                                 busy: meetings.isRecording) else { return }
        record(meeting)
    }
}
#endif
