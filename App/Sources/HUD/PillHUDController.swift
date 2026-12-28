import AppKit
import Combine
import SwiftUI
import VoiceIQCore

/// Owns the non-activating NSPanel that hosts the pill. Fixed-size panel; the pill
/// animates its own bounds inside (avoids NSWindow frame-animation jank).
/// The panel never becomes key except transiently for the locked-state stop button.
@MainActor
final class PillHUDController {
    let model = PillModel()
    /// Set by DictationController while a dictation records, so VoiceOver
    /// speech is never captured into it.
    var dictationMicIsOpen = false {
        didSet {
            guard !dictationMicIsOpen, !pendingAnnouncements.isEmpty else { return }
            // Let the stop key and output unmute finish. A new capture keeps the queue.
            Task { @MainActor [weak self] in
                guard let self, !self.dictationMicIsOpen, !self.pendingAnnouncements.isEmpty else { return }
                let message = pendingAnnouncements.joined(separator: ". ")
                pendingAnnouncements.removeAll()
                announce(message)
                Log.session.notice("pill: posted deferred VoiceOver announcement after capture stopped")
            }
        }
    }
    private var pendingAnnouncements: [String] = []
    private var lastState: PillState?
    private var notices: [(text: String, duration: Duration)] = []
    private let panel: NSPanel
    private var stateObservation: AnyCancellable?
    private var mouseMonitor: Any?
    private var localMouseMonitor: Any?
    private let settings = SettingsStore()
    private var dragObservers: [NSObjectProtocol] = []
    private var grabOffset: CGFloat?

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 96),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        // VoiceiQ is inactive while someone dictates into another app; Cancel's
        // tooltip is the only place the pill names ⌘Esc.
        panel.allowsToolTipsWhenApplicationIsInactive = true
        // The pill is a dark capsule in both appearances, so it reads over any
        // app (docs/design/redesign-2026-11.md); its colors resolve as dark.
        panel.appearance = NSAppearance(named: .darkAqua)
        applyScreenSharingPrivacy()
        panel.contentView = NSHostingView(
            rootView: PillRootView(model: model, pointerInPanel: { [weak self] in self?.pointerInPanel })
        )
        stateObservation = model.$state.sink { [weak self] state in
            self?.reposition()
            self?.announce(state)
        }
        dragObservers = [
            NotificationCenter.default.addObserver(forName: .pillDragMoved, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.followGrip() }
            },
            NotificationCenter.default.addObserver(forName: .pillDragEnded, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.snapToNearestAnchor() }
            },
        ]
        reposition()
    }

    func preview(_ id: UUID, _ event: DictationCoordinator.Preview) {
        switch event {
        case .draft(let text):
            model.previews.append((id, String(text.prefix(160))))
        case .final(let text):
            model.previews.removeAll { $0.id == id }
            showDraftNotice("✓ Final: " + text.prefix(160), final: true)
        case .saved(let text):
            model.previews.removeAll { $0.id == id }
            showDraftNotice("In History: " + text.prefix(160), final: true)
        case .clear:
            model.previews.removeAll { $0.id == id }
        }
    }

    func showDraftNotice(_ message: String, final: Bool = false) {
        // Don't speak dictated text into the next recording. Don't replace
        // one confirmation with another when writers finish together.
        announce(final ? "Dictation finished" : message)
        notices.append((message, final ? .milliseconds(1400) : .seconds(4)))
        guard notices.count == 1 else { return }
        Task { @MainActor [weak self] in
            while let next = self?.notices.first {
                self?.model.draftNotice = next.text
                try? await Task.sleep(for: next.duration)
                self?.notices.removeFirst()
                self?.model.draftNotice = nil
            }
        }
    }

    /// The pill never takes focus, so VoiceOver would not read what it says.
    /// FluidVoice announces its pill the same way (altic-dev/FluidVoice).
    private func announce(_ state: PillState) {
        guard state != lastState else { return }
        lastState = state
        let text: String
        switch state {
        case .notice(let message), .error(let message): text = message
        case .meetingPrompt(let name) where !dictationMicIsOpen:
            text = "Record this meeting? \(name). Nothing is recording yet."
        case .meetingEnding(nil) where !dictationMicIsOpen:
            text = "Did the meeting end? Still recording. Choose Stop now or Keep recording."
        case .meetingEnding(let until?) where !dictationMicIsOpen:
            let seconds = max(1, Int(until.timeIntervalSinceNow.rounded()))
            text = "Meeting ended. The recording stops in \(seconds) seconds unless you keep recording."
        default: return
        }
        announce(text)
    }

    private func announce(_ text: String) {
        if dictationMicIsOpen {
            pendingAnnouncements.append(text)
            Log.session.notice("pill: deferred VoiceOver announcement during capture")
            return
        }
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// Slides the panel with the pointer while the grip is held. The offset
    /// between pointer and panel origin is fixed on the first move so the pill
    /// does not jump under the cursor.
    private func followGrip() {
        let mouseX = NSEvent.mouseLocation.x
        if grabOffset == nil { grabOffset = mouseX - panel.frame.origin.x }
        var origin = panel.frame.origin
        origin.x = mouseX - (grabOffset ?? 0)
        panel.setFrameOrigin(origin)
    }

    /// Lands the panel on the nearest anchor after a drag and keeps it there.
    private func snapToNearestAnchor() {
        grabOffset = nil
        guard let screen = panel.screen ?? targetScreen() else { return }
        let visible = screen.visibleFrame
        let fraction = (panel.frame.midX - visible.minX) / max(1, visible.width)
        settings.setPillAnchor(fraction)
        model.anchor = settings.pillAnchor
        let target = NSRect(origin: origin(on: screen), size: panel.frame.size)
        panel.setFrame(target, display: true, animate: true)
    }

    func show() {
        reposition()
        panel.orderFrontRegardless()
        followMouse()
    }

    /// Called at each session start so the pill follows the display the user is
    /// actually dictating on (audit L14 — it used to stick to the launch screen).
    func repositionToActiveScreen() {
        reposition()
    }

    func hide() {
        stopFollowingMouse()
        panel.orderOut(nil)
    }

    /// `.none` leaves the panel out of other apps' screen captures (Zoom, Meet,
    /// Teams, screen recorders) while it stays visible on this Mac.
    func applyScreenSharingPrivacy() {
        panel.sharingType = settings.hidePillFromScreenSharing ? .none : .readOnly
    }

    /// While the pill is up it lives on whichever display the pointer is on.
    /// People dictate into one screen and glance at another to read from it;
    /// the pill goes with the glance so it is never behind them.
    private func followMouse() {
        guard mouseMonitor == nil else { return }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseExited]) { [weak self] event in
            self?.checkMeetingMargin()
            return event
        }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            if event.type == .mouseMoved { self?.checkMeetingMargin() }
            guard let self, let screen = Self.screenUnderMouse(),
                  screen.frame != self.panel.screen?.frame else { return }
            self.place(on: screen)
        }
    }

    private var pointerInPanel: CGPoint? {
        let mouse = NSEvent.mouseLocation
        let frame = panel.frame
        guard frame.contains(mouse) else { return nil }
        return CGPoint(x: mouse.x - frame.minX, y: frame.maxY - mouse.y)
    }

    // The transparent margin can deliver the move to the app behind the panel.
    private func checkMeetingMargin() {
        guard case .meetingRecording = model.state else { return }
        model.meetingPointerMoved.send(())
    }

    private func stopFollowingMouse() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        mouseMonitor = nil
        localMouseMonitor = nil
    }

    private func reposition() {
        guard let screen = targetScreen() else { return }
        place(on: screen)
        rehomeIfStranded()
    }

    /// The window server can tie a `.canJoinAllSpaces` panel to one Space
    /// (another app's full-screen Space, or after a display change) and keep it
    /// there while AppKit still reports the behaviour. Ordering it in once with
    /// `.moveToActiveSpace` brings it to the Space in front; the usual
    /// behaviour goes back on at once so it joins every Space again. Hex does
    /// the same (anomalyco/hex, MIT).
    private func rehomeIfStranded() {
        guard panel.isVisible, !panel.isOnActiveSpace else { return }
        let joinsAll = panel.collectionBehavior
        panel.orderOut(nil)
        panel.collectionBehavior = joinsAll.subtracting(.canJoinAllSpaces).union(.moveToActiveSpace)
        panel.orderFrontRegardless()
        panel.collectionBehavior = joinsAll
    }

    /// The bottom of `screen`, at the anchor the user chose.
    private func place(on screen: NSScreen) {
        panel.setFrameOrigin(origin(on: screen))
    }

    /// The panel is wider than the pill, and the pill hugs the panel edge the
    /// anchor points at (`PillRootView`), so at 0 and 1 the pill itself
    /// touches the screen edge rather than the panel's empty margin.
    private func origin(on screen: NSScreen) -> NSPoint {
        let frame = screen.visibleFrame
        let width = panel.frame.width
        let wanted = frame.minX + frame.width * settings.pillAnchor - width / 2
        let x = min(max(wanted, frame.minX), frame.maxX - width)
        return NSPoint(x: x, y: frame.minY + 16)
    }

    /// The display under the pointer, which is where the eyes are. The screen
    /// hosting the focused window is only a fallback for when the pointer is
    /// off every display (mid-drag between screens, headless remote session).
    private func targetScreen() -> NSScreen? {
        Self.screenUnderMouse() ?? Self.screenOfFocusedWindow() ?? NSScreen.main
    }

    private static func screenUnderMouse() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(point) })
    }

    /// Screen hosting the frontmost app's front window, via the window list —
    /// a local syscall, never an AX round-trip into the target app. The AX
    /// version could block ~100ms per attribute on a busy app, and this runs
    /// on the key-press path where the pill must appear instantly (dogfood).
    private static func screenOfFocusedWindow() -> NSScreen? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        // The list is front-to-back; the first normal-layer window owned by the
        // frontmost app is its focused/front window.
        guard let info = windows.first(where: {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid
                && (($0[kCGWindowLayer as String] as? Int) ?? 1) == 0
        }), let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else {
            return nil
        }
        let midX = (bounds["X"] ?? 0) + (bounds["Width"] ?? 0) / 2
        let midY = (bounds["Y"] ?? 0) + (bounds["Height"] ?? 0) / 2
        // Window-list coords are top-left-origin global; flip into Cocoa space.
        guard let primary = NSScreen.screens.first else { return nil }
        let cocoaPoint = NSPoint(x: midX, y: primary.frame.maxY - midY)
        return NSScreen.screens.first(where: { $0.frame.contains(cocoaPoint) })
    }
}

private struct PillRootView: View {
    @ObservedObject var model: PillModel
    let pointerInPanel: () -> CGPoint?
    @State private var warning: (source: Source, text: String)?

    private enum Source: Equatable {
        case dictation, ending(Date?)
    }

    private var source: Source? {
        switch model.state {
        case .listening: .dictation
        case .meetingEnding(let until): .ending(until)
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: alignment.horizontal, spacing: 4) {
            Spacer(minLength: 0)
            if let warning, warning.source == source {
                HStack(spacing: 8) {
                    Text(verbatim: warning.text).truncationMode(.middle)
                    Link("Open Sound settings", destination: URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input")!)
                        .fixedSize()
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.black.opacity(0.88), in: Capsule())
            } else if model.draftNotice != nil || !model.previews.isEmpty {
                HStack(spacing: 10) {
                    if let notice = model.draftNotice { Text(verbatim: notice) }
                    ForEach(model.previews.suffix(2), id: \.id) { preview in
                        Text(verbatim: preview.text).underline(true, color: VQ.Colors.accent)
                    }
                }
                    .privacySensitive()
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.88), in: Capsule())
                    .allowsHitTesting(false)
            }
            PillView(model: model, pointerInPanel: pointerInPanel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .padding(.bottom, 8)
        .padding(.horizontal, 8)
        .task(id: source) { [source] in
            warning = nil
            guard let source else { return }
            let show: @MainActor @Sendable (String?) -> Void = { text in
                guard !Task.isCancelled, warning?.text != text else { return }
                warning = text.map { (source, $0) }
            }
            switch source {
            case .dictation: await InputMuteWarning.monitor(show: show)
            case .ending: await model.meetings?.monitorInputMute(show)
            }
        }
    }

    private var alignment: Alignment {
        if model.anchor <= 0 { return .bottomLeading }
        if model.anchor >= 1 { return .bottomTrailing }
        return .bottom
    }
}
