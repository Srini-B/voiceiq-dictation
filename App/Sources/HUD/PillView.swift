import AppKit
import Combine
import SwiftUI
import VoiceIQCore

/// See docs/design/experience.md §1 for the Beacon interaction rules.
struct PillView: View {
    @ObservedObject var model: PillModel
    let pointerInPanel: () -> CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// Observed, not read in `body`: a collapsed meeting pill may not redraw for a long time.
    @State private var switchControl = NSWorkspace.shared.isSwitchControlEnabled
    @State private var hovering = false
    @State private var collapsedFrame = CGRect.zero
    @State private var capsule = CapsulePresentation()
    @State private var meetingFrame = CGRect.zero
    /// The revealed buttons take clicks only once the pill has settled open:
    /// at the right anchor the pill grows leftwards and puts Stop where the
    /// waveform was, so a click aimed at the waveform would stop.
    @State private var armed = false
    @State private var hoverDelay: Task<Void, Never>?

    /// The waveform states show only their waveform until the pointer rests
    /// on the pill, then the grip, time and buttons. VoiceOver and Switch
    /// Control can't hover, so they always get them.
    private var expanded: Bool { hovering || assistive }
    private var assistive: Bool { voiceOver || switchControl }
    /// One KVO subscription for the app, not one per redraw.
    @MainActor private static let switchControlChanges = NSWorkspace.shared.publisher(for: \.isSwitchControlEnabled)
        .receive(on: RunLoop.main)

    var body: some View {
        content
            .animation(spatial, value: model.state)
            .animation(spatial, value: expanded)
            .animation(spatial, value: model.slow)
            .animation(spatial, value: model.writing)
            .onReceive(Self.switchControlChanges) { switchControl = $0 }
            // A replaced pill never reports the pointer leaving, so a new kind
            // of pill starts collapsed; the pointer opens it again.
            .onChange(of: model.state) { old, new in
                switch (old, new) {
                case (.listening, .listening), (.meetingRecording, .meetingRecording): break
                default: hover(false)
                }
            }
            // States with real controls (Dictate dot, Stop button) must expose
            // their children or VoiceOver users can't stop a locked recording.
            .accessibilityElement(children: hasInteractiveControls ? .contain : .ignore)
            .accessibilityLabel(accessibilityDescription)
    }

    private var hasInteractiveControls: Bool {
        switch model.state {
        case .idleDot, .listening(locked: true), .meetingPrompt, .meetingRecording, .meetingEnding: return true
        default: return false
        }
    }

    private var pointerOnCollapsedPill: Bool {
        guard let point = pointerInPanel(), !collapsedFrame.isEmpty else { return false }
        return Capsule().path(in: collapsedFrame).contains(point)
    }

    private func checkMeetingHover(in frame: CGRect) {
        guard armed, !frame.isEmpty else { return }
        if !MeetingPillHover.contains(pointerInPanel(), in: frame) { hover(false) }
    }

    /// Opens after a short rest, so a pointer crossing on its way to the Dock
    /// doesn't spring it open, and arms the buttons once it has grown.
    private func hover(_ inside: Bool) {
        guard inside else {
            hoverDelay?.cancel()
            hoverDelay = nil
            hovering = false
            armed = false
            return
        }
        guard hoverDelay == nil else { return }
        hoverDelay = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            guard pointerOnCollapsedPill else { hover(false); return }
            hovering = true
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            guard capsule.containsPointer else { hover(false); return }
            armed = true
        }
    }

    private var spatial: Animation {
        reduceMotion ? .linear(duration: 0.15) : VoiceIQMotion.expressiveDefaultSpatial
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .hidden:
            EmptyView()

        case .idleDot:
            IdleDotView()
                .padding(.vertical, 20) // stable panel hit area

        case .listening(let locked):
            beacon(ring: VQ.Colors.accent) {
                HStack(spacing: 5) {
                    if expanded {
                        if locked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
                        }
                        Text(timerText)
                            .font(VoiceIQUI.TypeScale.numeric())
                            .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
                    }
                    DictationWave(level: model.level)
                        .frame(width: 15, height: 15)
                        .opacity(model.micReady ? 1 : 0.35)
                        .animation(.easeOut(duration: 0.15), value: model.micReady)
                    if expanded && locked {
                        cancelButton
                        stopButton
                    }
                }
            }

        case .processing:
            beacon(ring: VQ.Colors.accent, warning: model.slow || model.writing) {
                HStack(spacing: 5) {
                    WaveformView(writing: model.writing)
                    if model.slow || expanded || model.writing {
                        Text(processingLabel)
                            .font(VoiceIQUI.TypeScale.label())
                            .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
                            .transition(.opacity)
                    }
                }
            }

        case .success(let words):
            successBadge(words: words)

        case .notice(let message):
            pillSurface {
                Text(message)
                    .font(VoiceIQUI.TypeScale.label())
                    .foregroundStyle(VoiceIQUI.Colors.onSurface)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false) // never truncate — the pill hugs the text
                    .padding(.horizontal, VoiceIQUI.Spacing.xxs)
            }

        case .error(let message):
            errorChip(message: message)

        case .meetingPrompt(let name):
            pillSurface {
                MeetingPromptContent(name: name)
            }

        case let .meetingRecording(since, pausedAt, micMute, lowDiskSpace):
            beacon(ring: VQ.Colors.record, warning: pausedAt != nil || lowDiskSpace || micMute.statusText != nil) {
                MeetingRecordingContent(since: since, pausedAt: pausedAt, micMute: micMute, lowDiskSpace: lowDiskSpace,
                                        expanded: expanded, levels: model.meetingLevels,
                                        togglePause: { model.meetings?.setPaused(pausedAt == nil) })
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                meetingFrame = frame
                checkMeetingHover(in: frame)
            }
            .onReceive(model.meetingPointerMoved) { _ in
                // Returning from the transparent margin can skip SwiftUI's hover entry.
                if expanded {
                    checkMeetingHover(in: meetingFrame)
                } else if pointerOnCollapsedPill {
                    hover(true)
                } else if hoverDelay != nil {
                    hover(false)
                }
            }
            .animation(nil, value: micMute)
            .animation(nil, value: micMute.isMuted && expanded)
            .animation(nil, value: lowDiskSpace)
            .animation(nil, value: pausedAt)

        case .meetingEnding(let until):
            pillSurface {
                MeetingEndingContent(until: until)
            }

        case .meetingNotes:
            beacon(ring: nil) {
                MeetingNotesContent()
            }
        }
    }

    // MARK: - Pieces

    private var processingLabel: String {
        if model.slow { return "Still working…" }
        return model.writing ? "Writing" : "Processing"
    }

    /// Warnings keep their text without exposing recording controls until hover.
    private func beacon<Content: View>(ring: Color?, warning: Bool = false,
                                       @ViewBuilder content: () -> Content) -> some View {
        let open = ring != nil && expanded
        let compact = ring != nil && !open && !warning
        let showGrip = open || ring == nil
        return HStack(spacing: 5) {
            if showGrip { PillDragHandle() }
            content()
        }
        .allowsHitTesting(ring == nil || armed || assistive)
        .padding(.leading, compact ? 0 : (showGrip ? 8 : 12))
        .padding(.trailing, compact ? 0 : (open && hasInteractiveControls ? 5 : 12))
        .frame(minWidth: 32)
        .frame(height: open ? 36 : 32)
        .fixedSize(horizontal: true, vertical: false)
        .clipShape(Capsule())
        .background(Capsule().fill(VQ.Colors.pill).shadow(color: .black.opacity(0.25), radius: 5, y: 3))
        .overlay(Capsule().strokeBorder(pillRim, lineWidth: 1))
        .overlay {
            if compact, let ring {
                Circle().strokeBorder(ring, lineWidth: 1).padding(3)
            }
        }
        .contentShape(Capsule())
        .background { CapsuleProbe(presentation: capsule).allowsHitTesting(false) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if ring != nil && !open { collapsedFrame = frame }
        }
        .onChange(of: open) { _, isOpen in
            if !isOpen && ring != nil && pointerOnCollapsedPill { hover(true) }
        }
        .onHover { inside in if ring != nil { hover(inside) } }
    }

    /// Liquid Glass on macOS 26+ (the pill is transient functional UI — exactly
    /// where the HIG wants glass); a plain Material-surface capsule earlier.
    /// No edge glows; a light rim keeps the edge visible over a dark window.
    private func pillSurface<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: VoiceIQUI.Spacing.xs) {
            PillDragHandle()
            content()
        }
            .padding(.leading, VoiceIQUI.Spacing.s)
            .padding(.trailing, VoiceIQUI.Spacing.m)
            .frame(height: 48)
            .frame(maxWidth: 560)
            // The pill hugs its content: without this, the cap above
            // took the panel's full proposal and centred the content in a
            // 560 pt pill (live-call probe, 2026-11-28).
            .fixedSize(horizontal: true, vertical: false)
            // Content is clipped to the capsule, not merely framed by it. A frame
            // constrains layout but does not stop a child drawing outside it, so
            // a line of text wider than the pill painted straight across the
            // surface and past its edge. Every state gets this, not just the one
            // that happened to overflow first.
            .clipShape(Capsule())
            .gtGlassCapsule()
            .contentShape(Capsule())
    }

    private var stopButton: some View {
        Button {
            NotificationCenter.default.post(name: .pillStopTapped, object: nil)
        } label: {
            ZStack {
                Circle().fill(VoiceIQUI.Colors.primary)
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(VoiceIQUI.Colors.onPrimary)
                    .frame(width: 9, height: 9)
            }
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help("Stop and insert")
        .accessibilityLabel("Stop dictation and insert text")
    }

    /// Next to Stop, not at the left edge: the left is the drag handle, and a
    /// missed drag must not throw a recording away. Tonal, not `primary`, so it
    /// never reads as the main action.
    private var cancelButton: some View {
        Button {
            NotificationCenter.default.post(name: .pillCancelTapped, object: nil)
        } label: {
            ZStack {
                Circle().fill(VoiceIQUI.Colors.onSurfaceVariant.opacity(0.14))
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
            }
            .frame(width: 25, height: 25)
        }
        .buttonStyle(.plain)
        .help("Cancel without inserting (⌘Esc)")
        .accessibilityLabel("Cancel dictation without inserting text")
    }

    private func successBadge(words: Int?) -> some View {
        VStack(spacing: VoiceIQUI.Spacing.xxs) {
            CheckmarkShape()
                .trim(from: 0, to: 1)
                .stroke(VoiceIQUI.Colors.success, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .frame(width: 20, height: 20)
                .frame(width: 48, height: 48)
                .gtGlassCircle()
            if let words, words > 20 {
                Text("\(words) words")
                    .font(VoiceIQUI.TypeScale.labelSmall())
                    .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
            }
        }
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private func errorChip(message: String) -> some View {
        HStack(spacing: VoiceIQUI.Spacing.xs) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(VoiceIQUI.Colors.onErrorContainer)
            Text(message)
                .font(VoiceIQUI.TypeScale.label())
                .foregroundStyle(VoiceIQUI.Colors.onErrorContainer)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, VoiceIQUI.Spacing.m)
        .frame(height: 48)
        .frame(maxWidth: 560)
        // Hugs a short error, as pillSurface does (Neon on #143).
        .fixedSize(horizontal: true, vertical: false)
        .gtGlassCapsule(tint: VoiceIQUI.Colors.errorContainer)
        .modifier(ShakeEffect(shakes: reduceMotion ? 0 : 3))
    }

    private var timerText: String {
        let seconds = Int(model.elapsed)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var accessibilityDescription: String {
        switch model.state {
        case .hidden, .idleDot: return "VoiceiQ — ready"
        case .listening(true): return model.micReady ? "Listening — hands-free locked" : "Starting the microphone — hands-free locked"
        case .listening(false): return model.micReady ? "Listening" : "Starting the microphone"
        case .processing: return processingLabel
        case .success(let words): return "Inserted\(words.map { " \($0) words" } ?? "")"
        case .notice(let message): return message
        case .error(let message): return "Error — \(message)"
        case .meetingPrompt(let name): return "Meeting detected in \(name)"
        case let .meetingRecording(_, pausedAt, micMute, low):
            return (pausedAt == nil ? "Recording meeting" : "Meeting paused") + (micMute.statusText.map { ", \($0)" } ?? "") + (low ? ", low disk space, recording may stop" : "")
        case .meetingEnding(nil): return "Did the meeting end? Still recording."
        case .meetingEnding: return "Meeting ended — stopping the recording soon"
        case .meetingNotes: return "Making meeting notes"
        }
    }
}

// MARK: - Idle dot (the invitation)

/// At rest: a whisper of a capsule. On hover: the SAME capsule inflates into a
/// mini pill offering dictation — one view identity, one glass surface, so the
/// shape morphs continuously instead of cutting between two views. The content
/// blooms in a beat after the surface starts stretching (scale + blur-in), and
/// the springs are asymmetric: wobbly bloom out, calm settle back. Click starts
/// hands-free.
private struct IdleDotView: View {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The goo: low damping + longer response = visible squish and overshoot.
    private static let bloom = Animation.spring(response: 0.45, dampingFraction: 0.55)
    /// The retreat: goo relaxing, no wobble.
    private static let settle = Animation.spring(response: 0.30, dampingFraction: 0.85)
    /// Content arrives after the surface is already stretching.
    private static let contentBloom = Animation.spring(response: 0.34, dampingFraction: 0.7).delay(0.05)

    var body: some View {
        Button {
            NotificationCenter.default.post(name: .pillDotTapped, object: nil)
        } label: {
            HStack(spacing: VoiceIQUI.Spacing.xs) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(VQ.Colors.accent)
                Text("Dictate")
                    .font(VoiceIQUI.TypeScale.label())
                    .foregroundStyle(VoiceIQUI.Colors.onSurface)
                    .fixedSize()
            }
            .opacity(hovering ? 1 : 0)
            .scaleEffect(hovering ? 1 : 0.4)
            .blur(radius: hovering || reduceMotion ? 0 : 4)
            .animation(reduceMotion ? .linear(duration: 0.15) : (hovering ? Self.contentBloom : Self.settle), value: hovering)
            // One frame, continuously morphed — never two views.
            .frame(width: hovering ? 116 : 40, height: hovering ? 34 : 8)
            .background(
                Capsule()
                    .fill(VoiceIQUI.Colors.onSurfaceVariant.opacity(hovering ? 0.04 : 0.18))
            )
            .gtGlassCapsule()
            .contentShape(Capsule().scale(hovering ? 1.2 : 2.4)) // generous hit + hover target
            .animation(reduceMotion ? .linear(duration: 0.15) : (hovering ? Self.bloom : Self.settle), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Start hands-free dictation")
        .accessibilityLabel("Start hands-free dictation")
    }
}

// MARK: - Glass surface (macOS 26+) with Material fallback

/// A light rim on every pill surface keeps its edge visible over a dark
/// window: 22% white over the pill reads about 2:1 there, against 1.03:1 without it.
private let pillRim = Color.white.opacity(0.22)

extension View {
    /// Capsule surface with a light rim: Liquid Glass on macOS 26+, surface+shadow before.
    @ViewBuilder
    func gtGlassCapsule(tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            Group {
                if let tint {
                    self.glassEffect(.regular.tint(tint.opacity(0.85)), in: .capsule)
                } else {
                    // Glass takes the brightness of what is behind it, but the text
                    // colors follow the system appearance: in dark mode over a white
                    // page the pill turned light grey under light text. A surface
                    // fill keeps the pill dark in dark mode and light in light mode.
                    self.background(Capsule().fill(VQ.Colors.pill.opacity(0.88)))
                        .glassEffect(.regular, in: .capsule)
                }
            }
            .overlay(Capsule().strokeBorder(pillRim, lineWidth: 1))
        } else {
            self.background(
                Capsule()
                    .fill(tint ?? VQ.Colors.pill)
                    .overlay(Capsule().strokeBorder(pillRim, lineWidth: 1))
                    .shadow(color: .black.opacity(0.28), radius: 14, y: 4)
            )
        }
    }

    @ViewBuilder
    func gtGlassCircle() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: .circle)
                .overlay(Circle().strokeBorder(pillRim, lineWidth: 1))
        } else {
            self.background(
                Circle()
                    .fill(VQ.Colors.pill)
                    .overlay(Circle().strokeBorder(pillRim, lineWidth: 1))
                    .shadow(color: .black.opacity(0.28), radius: 14, y: 4)
            )
        }
    }
}

// MARK: - Effects

/// The one deliberately non-M3 gesture: a subtle ±4pt horizontal shake on error.
private struct ShakeEffect: ViewModifier {
    var shakes: Int
    @State private var animating = false

    func body(content: Content) -> some View {
        content
            .offset(x: animating ? 0 : 0)
            .modifier(ShakeGeometry(travel: 4, shakes: CGFloat(shakes), progress: animating ? 1 : 0))
            .onAppear {
                withAnimation(.timingCurve(0.36, 0.07, 0.19, 0.97, duration: 0.25)) {
                    animating = true
                }
            }
    }
}

private struct ShakeGeometry: GeometryEffect {
    var travel: CGFloat
    var shakes: CGFloat
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(
            translationX: travel * sin(progress * .pi * shakes * 2), y: 0
        ))
    }
}

private struct CheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.05, y: rect.midY + rect.height * 0.1))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY - rect.height * 0.12))
        path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.02, y: rect.minY + rect.height * 0.15))
        return path
    }
}

/// Layout can already report the final width while the capsule is still growing.
@MainActor
private final class CapsulePresentation {
    weak var view: NSView?

    var containsPointer: Bool {
        guard let view, let window = view.window, let root = window.contentView,
              let rootLayer = root.layer?.presentation(),
              let layer = view.layer?.presentation() else { return false }
        let mouse = root.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return Capsule().path(in: layer.bounds).contains(layer.convert(mouse, from: rootLayer))
    }
}

private struct CapsuleProbe: NSViewRepresentable {
    let presentation: CapsulePresentation

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        presentation.view = view
    }
}

extension Notification.Name {
    static let pillStopTapped = Notification.Name("io.blue.voiceiq.pill.stop")
    static let pillCancelTapped = Notification.Name("io.blue.voiceiq.pill.cancel")
    static let pillDotTapped = Notification.Name("io.blue.voiceiq.pill.dot")
    static let pillMeetingAccepted = Notification.Name("io.blue.voiceiq.pill.meeting.accept")
    static let pillMeetingDismissed = Notification.Name("io.blue.voiceiq.pill.meeting.dismiss")
    static let pillMeetingStopTapped = Notification.Name("io.blue.voiceiq.pill.meeting.stop")
    static let pillMeetingKeepTapped = Notification.Name("io.blue.voiceiq.pill.meeting.keep")
    static let pillMeetingDiscardTapped = Notification.Name("io.blue.voiceiq.pill.meeting.discard")
    static let pillMeetingMuteTapped = Notification.Name("io.blue.voiceiq.pill.meeting.mute")
}
