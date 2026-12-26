import ActivityKit
import AppIntents
import SwiftUI
import VoiceIQBridge
import WidgetKit

@main
struct VoiceIQWidgets: WidgetBundle {
    var body: some Widget {
        VoiceSessionLiveActivity()
        if #available(iOS 18.0, *) {
            DictationControl()
        }
    }
}

/// "VoiceiQ Dictate" in Control Center, assignable to the Action button.
/// Press once to start dictating in whatever app is open, again to stop.
/// It stays on while the dictation starts and records; the app reloads it
/// when that changes.
@available(iOS 18.0, *)
struct DictationControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: SharedStore.dictationControlKind, provider: Provider()) { dictating in
            ControlWidgetToggle("Dictate", isOn: dictating, action: SetDictationIntent()) { on in
                Label(on ? "Dictating" : "Dictate", systemImage: on ? "mic.fill" : "mic")
            }
            .tint(recordingRed)
        }
        .displayName("VoiceiQ Dictate")
        .description("Start or stop a dictation without opening VoiceiQ.")
    }

    struct Provider: ControlValueProvider {
        var previewValue: Bool { false }

        func currentValue() async throws -> Bool {
            SharedStore.shared.isDictating()
        }
    }
}

private let brandBlue = Color(UIColor { traits in
    traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.341, green: 0.525, blue: 0.941, alpha: 1)
        : UIColor(red: 0.133, green: 0.322, blue: 0.737, alpha: 1)
})
private let recordingRed = Color(red: 0.92, green: 0.26, blue: 0.21)
private let activityInk = Color(red: 0.09, green: 0.094, blue: 0.102).opacity(0.92)

struct VoiceSessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoiceSessionAttributes.self) { context in
            LockScreenView(state: context.state)
                .padding(context.state.phase == .ready ? 12 : 16)
                .activityBackgroundTint(activityInk)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image("BrandMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 36, height: 36)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(title(for: context.state))
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TrailingStatus(state: context.state)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ActionButton(state: context.state, expanded: true)
                        .padding(.top, 6)
                }
            } compactLeading: {
                CompactLeading(state: context.state)
            } compactTrailing: {
                CompactTrailing(state: context.state)
            } minimal: {
                MinimalView(state: context.state)
            }
            .keylineTint(isRecording(context.state.phase) ? recordingRed : brandBlue)
        }
    }
}

private func isRecording(_ phase: VoiceSessionAttributes.ContentState.Phase) -> Bool {
    phase == .recording || phase == .meeting
}

private func title(for state: VoiceSessionAttributes.ContentState) -> String {
    switch state.phase {
    case .ready: return "VoiceiQ ready"
    case .starting: return "Starting…"
    case .recording: return "Listening"
    case .processing: return "Writing"
    case .waiting: return "Text ready"
    case .meeting: return state.pausedAt == nil ? "Recording notes" : "Notes paused"
    }
}

private struct CompactLeading: View {
    let state: VoiceSessionAttributes.ContentState

    @ViewBuilder var body: some View {
        switch state.phase {
        case .ready:
            EmptyView()
        case .recording:
            TinyWaveform()
        case .starting, .processing, .waiting:
            Image("BrandMark").resizable().scaledToFit().frame(width: 20, height: 20)
        case .meeting:
            Image(systemName: state.pausedAt == nil ? "record.circle.fill" : "pause.fill").foregroundStyle(recordingRed)
        }
    }
}

private struct CompactTrailing: View {
    let state: VoiceSessionAttributes.ContentState

    @ViewBuilder var body: some View {
        switch state.phase {
        case .ready:
            EmptyView()
        case .recording, .meeting:
            TimerText(state: state)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(recordingRed)
                .frame(maxWidth: 46)
        case .starting, .processing:
            ProgressView().controlSize(.mini).tint(brandBlue)
        case .waiting:
            WaitingMark()
        }
    }
}

private struct MinimalView: View {
    let state: VoiceSessionAttributes.ContentState

    @ViewBuilder var body: some View {
        switch state.phase {
        case .ready:
            EmptyView()
        case .recording:
            TinyWaveform()
        case .starting, .processing:
            ProgressView().controlSize(.mini).tint(brandBlue)
        case .waiting:
            WaitingMark()
        case .meeting:
            Image(systemName: state.pausedAt == nil ? "record.circle.fill" : "pause.fill").foregroundStyle(recordingRed)
        }
    }
}

/// A result is written and waits for the keyboard.
private struct WaitingMark: View {
    var body: some View {
        Image(systemName: "text.insert").font(.system(size: 13, weight: .semibold)).foregroundStyle(brandBlue)
    }
}

private struct TinyWaveform: View {
    var body: some View {
        HStack(spacing: 2) {
            ForEach([8.0, 15.0, 11.0], id: \.self) { height in
                Capsule().fill(recordingRed).frame(width: 3, height: height)
            }
        }
        .frame(width: 18, height: 18)
    }
}

private struct TimerText: View {
    let state: VoiceSessionAttributes.ContentState
    /// A timer text is as wide as it is offered; this is the side its digits sit on.
    var alignment: TextAlignment = .trailing

    @ViewBuilder var body: some View {
        if let since = state.since, isRecording(state.phase) {
            // A date timer, not `timerInterval`: on the locked or Always-On
            // screen iOS draws that one as minutes with dashed seconds ("8:––"),
            // which read as a broken placeholder; this one says "8 minutes".
            if let pausedAt = state.pausedAt {
                let seconds = max(0, Int(pausedAt.timeIntervalSince(since)))
                Text(Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                    .multilineTextAlignment(alignment)
            } else {
                Text(since, style: .timer)
                    .multilineTextAlignment(alignment)
            }
        }
    }
}

private struct TrailingStatus: View {
    let state: VoiceSessionAttributes.ContentState

    @ViewBuilder var body: some View {
        if isRecording(state.phase) {
            TimerText(state: state)
                .font(.title3.monospacedDigit())
                .foregroundStyle(recordingRed)
        } else if state.phase == .starting || state.phase == .processing {
            ProgressView().tint(brandBlue)
        } else if state.phase == .waiting {
            WaitingMark()
        } else {
            Text("Ready").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ActionButton: View {
    let state: VoiceSessionAttributes.ContentState
    var expanded = false

    var body: some View {
        HStack(spacing: 8) {
            switch state.phase {
            case .starting, .recording:
                Button(intent: CancelDictationIntent()) {
                    if expanded {
                        Label("Cancel", systemImage: "xmark")
                    } else {
                        Image(systemName: "xmark").accessibilityLabel("Cancel")
                    }
                }
                .tint(.white.opacity(0.18))
                Button(intent: StopDictationIntent()) {
                    Label("Stop", systemImage: "stop.fill")
                }
                .tint(recordingRed)
            case .waiting:
                Button(intent: CopyResultIntent()) {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .tint(.white.opacity(0.18))
            case .meeting:
                if let revision = state.meetingRevision {
                    let pause = state.pausedAt == nil
                    Button(intent: SetMeetingPauseIntent(paused: pause, revision: revision)) {
                        Label(pause ? "Pause" : "Resume", systemImage: pause ? "pause.fill" : "play.fill")
                    }
                    .tint(pause ? Color.white.opacity(0.18) : brandBlue)
                }
                Button(intent: StopMeetingIntent()) {
                    Label("Stop", systemImage: "stop.fill")
                }
                .tint(recordingRed)
                .labelStyle(.iconOnly)
            case .ready, .processing:
                Button(intent: EndVoiceSessionIntent()) {
                    Label(expanded ? "End session" : "End", systemImage: "xmark")
                }
                .tint(.white.opacity(0.18))
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .foregroundStyle(.white)
    }
}

private struct LockScreenView: View {
    let state: VoiceSessionAttributes.ContentState

    var body: some View {
        HStack(spacing: 12) {
            Image("BrandMark")
                .resizable()
                .scaledToFit()
                .frame(width: 36, height: 36)
            if state.phase == .ready {
                Text("VoiceiQ ready")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(for: state))
                        .font(.headline)
                        .foregroundStyle(.white)
                    if isRecording(state.phase) {
                        TimerText(state: state, alignment: .leading)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.72))
                    } else {
                        Text(state.phase == .waiting ? "Waits for the keyboard" : "In progress")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
            Spacer(minLength: 8)
            ActionButton(state: state)
        }
    }
}
