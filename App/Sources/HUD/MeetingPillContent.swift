import SwiftUI
import VoiceIQCore

/// "Meeting detected" offer. Nothing records until Start is pressed.
struct MeetingPromptContent: View {
    let name: String

    var body: some View {
        HStack(spacing: VoiceIQUI.Spacing.s) {
            Image(systemName: "person.2.wave.2.fill")
                .font(.system(size: 13))
                .foregroundStyle(VoiceIQUI.Colors.primary)
            Text("Meeting in \(name) — record it?")
                .font(VoiceIQUI.TypeScale.label())
                .foregroundStyle(VoiceIQUI.Colors.onSurface)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            PillChip(title: "Start", role: .primary) {
                NotificationCenter.default.post(name: .pillMeetingAccepted, object: nil)
            }
            .accessibilityLabel("Start recording the meeting")
            Button {
                NotificationCenter.default.post(name: .pillMeetingDismissed, object: nil)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Not this time")
        }
    }
}

/// The recorded call ended: a countdown to stopping, with Stop now and Keep
/// recording. FluidVoice asks the same way (altic-dev/FluidVoice).
struct MeetingEndingContent: View {
    let until: Date

    var body: some View {
        HStack(spacing: VoiceIQUI.Spacing.s) {
            Image(systemName: "phone.down.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(VoiceIQUI.Colors.error)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text("Meeting ended · Stopping in \(max(0, Int(until.timeIntervalSince(context.date).rounded(.up))))s")
                    .font(VoiceIQUI.TypeScale.label())
                    .foregroundStyle(VoiceIQUI.Colors.onSurface)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            PillChip(title: "Stop now", role: .destructive) {
                NotificationCenter.default.post(name: .pillMeetingStopTapped, object: nil)
            }
            .layoutPriority(1)
            .accessibilityLabel("Stop recording now and make meeting notes")
            // Never squeezed or cut beside Stop now.
            PillChip(title: "Keep recording", role: .neutral) {
                NotificationCenter.default.post(name: .pillMeetingKeepTapped, object: nil)
            }
            .layoutPriority(1)
        }
    }
}

/// A stopped meeting's notes are being made in the background. The success
/// check replaces it when they are saved; before this nothing showed between
/// Stop and the check with the Meetings window closed (Fable, M6).
struct MeetingNotesContent: View {
    var body: some View {
        HStack(spacing: 5) {
            WaveformView()
            Text("Making notes…")
                .font(VoiceIQUI.TypeScale.label())
                .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}

/// A button the pill draws itself. The pill's panel never becomes key, so
/// macOS draws system bordered buttons in their inactive grey there, and a
/// red Discard looked the same as Keep (Fable, M6).
struct PillChip: View {
    enum Role { case primary, destructive, neutral }
    let title: String
    let role: Role
    var minWidth: CGFloat = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(VoiceIQUI.TypeScale.label())
                .foregroundStyle(role == .neutral ? VoiceIQUI.Colors.onSurface : Color.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, VoiceIQUI.Spacing.s)
                .frame(minWidth: minWidth)
                .frame(height: 26)
                .background(Capsule().fill(fill))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var fill: Color {
        switch role {
        case .primary: return VoiceIQUI.Colors.primaryFill
        case .destructive: return VoiceIQUI.Colors.errorFill
        case .neutral: return VoiceIQUI.Colors.onSurfaceVariant.opacity(0.16)
        }
    }
}

extension MeetingMicMute {
    var needsWarning: Bool { isMuted && self != .device }

    var statusText: String? {
        switch self {
        case .live: nil
        case .device: "Mic muted across apps"
        case .voiceIQOnly: "Muted in VoiceiQ only"
        case .differentInput: "Muted in VoiceiQ only · Different mic"
        case .externallyMuted: "Mic muted elsewhere"
        case .unmuteFailed: "Mic still muted · Try again"
        }
    }

    var actionTitle: String {
        switch self {
        case .live: "Mute my mic"
        case .device: "Unmute my mic"
        case .voiceIQOnly, .differentInput, .externallyMuted: "Unmute in VoiceiQ"
        case .unmuteFailed: "Retry unmute"
        }
    }

    var actionHelp: String {
        switch self {
        case .live: "Mute this mic for all apps using it if possible, or just in VoiceiQ. The other side keeps recording."
        case .device: "Unmute this mic for all apps using it and record your voice again."
        case .voiceIQOnly: "VoiceiQ couldn’t confirm the mic is muted. Other apps may still hear you. Resume recording your voice in VoiceiQ."
        case .differentInput: "The mic inputs don’t match. Other apps may still hear you. Resume recording your voice in VoiceiQ."
        case .externallyMuted: "Resume mic capture in VoiceiQ only. The mic stays muted until you unmute it where it was muted."
        case .unmuteFailed: "VoiceiQ couldn’t unmute this mic. Try again to unmute it for all apps using it."
        }
    }
}

/// Recording: the meeting window's live waveform, you above the line and the
/// call below, and on hover the elapsed time, mute,
/// Discard and Stop. A muted mic draws as dots on your side and, collapsed, a red slashed mic.
/// The timer is a `TimelineView` over the start date, so no published tick is needed.
/// Discard asks first, in the pill; moving the pointer off the pill answers Keep.
/// The question is laid over the recording row, which keeps its width: the
/// pill hugs its content, and a narrower question shrank it out from under
/// the pointer, which read as leaving and answered Keep (Neon on #143).
struct MeetingRecordingContent: View {
    let since: Date
    let micMute: MeetingMicMute
    let lowDiskSpace: Bool
    /// The pointer is on the pill: show the time and the buttons.
    let expanded: Bool
    /// Read live, not captured: the waveform keeps the closure it started with.
    let levels: @MainActor () -> (mic: Float?, call: Float)?
    @State private var confirmingDiscard = false

    var body: some View {
        HStack(spacing: 5) {
            let status = expanded || micMute.needsWarning ? micMute.statusText : nil
            if lowDiskSpace || status != nil {
                // Stack both messages so the controls still fit the 600 pt panel.
                VStack(spacing: 0) {
                    if lowDiskSpace { Text("Low disk space · Recording may stop") }
                    if let status { Text(status) }
                }
                .font(lowDiskSpace && status != nil ? VoiceIQUI.TypeScale.labelSmall() : VoiceIQUI.TypeScale.label())
                .foregroundStyle(VoiceIQUI.Colors.error)
                .fixedSize()
                .accessibilityHidden(true) // Included in the pill's description.
            }
            ZStack(alignment: .trailing) {
                HStack(spacing: 5) { recording }
                    .opacity(confirmingDiscard ? 0 : 1)
                    .allowsHitTesting(!confirmingDiscard)
                    .accessibilityHidden(confirmingDiscard)
                if confirmingDiscard && expanded {
                    HStack(spacing: 5) { discardQuestion }
                }
            }
        }
        .onHover { inside in if !inside { confirmingDiscard = false } }
        // Collapsing answers Keep too, whichever hover callback SwiftUI delivers first.
        .onChange(of: expanded) { _, open in if !open { confirmingDiscard = false } }
    }

    @ViewBuilder
    private var recording: some View {
        if expanded {
            TimelineView(.periodic(from: since, by: 1)) { context in
                Text(Self.clock(context.date.timeIntervalSince(since)))
                    .font(VoiceIQUI.TypeScale.numeric())
                    .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
                    .frame(minWidth: 28)
            }
        }
        if micMute.isMuted && !expanded {
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(VQ.Colors.record)
                .accessibilityLabel("Mic muted")
        } else {
            LiveWaveBars { [levels] in
                let level = levels() ?? (0, 0)
                return (you: level.mic.map { VQWave.height(rms: $0) }, call: VQWave.height(rms: level.call))
            }
            // LiveWaveBars leaves a 2pt trailing gap. Centre three 3pt bars at x = 1, 6, 11.
            .frame(width: 15, height: 15)
            .offset(x: 1)
            .clipped()
        }
        if expanded { controls }
    }

    @ViewBuilder
    private var controls: some View {
        Button {
            NotificationCenter.default.post(name: .pillMeetingMuteTapped, object: micMute)
        } label: {
            Image(systemName: micMute.isMuted ? "mic.slash.fill" : "mic.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(micMute.isMuted ? VoiceIQUI.Colors.error : VoiceIQUI.Colors.onSurfaceVariant)
                .frame(width: 25, height: 25)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(micMute.actionHelp)
        .accessibilityLabel(micMute.actionTitle)
        .accessibilityValue(micMute.statusText ?? "")
        // A trash can, not ×: × reads as closing the pill (Fable, M6).
        Button {
            confirmingDiscard = true
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
                .frame(width: 25, height: 25)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Discard this recording")
        .accessibilityLabel("Discard this recording")
        Button {
            NotificationCenter.default.post(name: .pillMeetingStopTapped, object: nil)
        } label: {
            ZStack {
                // Red, as the Meetings window's Stop recording (Fable, M6).
                Circle().fill(VQ.Colors.record)
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(Color.white)
                    .frame(width: 9, height: 9)
            }
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help("Stop recording and make notes")
        .accessibilityLabel("Stop recording and make meeting notes")
    }

    @ViewBuilder
    private var discardQuestion: some View {
        // Put the question on the button so both choices fit over the normal row
        // even at the left anchor, where a wider question would move Keep away.
        PillChip(title: "Discard?", role: .destructive) {
            confirmingDiscard = false
            NotificationCenter.default.post(name: .pillMeetingDiscardTapped, object: nil)
        }
        .accessibilityLabel("Discard the recording without notes")
        .accessibilityHint("Its audio is deleted and no notes are made.")
        // Keep last and as wide as trash, Stop and their gaps, so it covers the
        // whole trash can: a double click on the trash keeps (Neon on #143).
        PillChip(title: "Keep", role: .neutral, minWidth: 25 + 5 + 28) { confirmingDiscard = false }
            .accessibilityLabel("Keep recording")
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
