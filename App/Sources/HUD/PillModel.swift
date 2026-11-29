import VoiceIQCore
import SwiftUI

/// The pill's semantic state — a pure projection of coordinator state
/// (experience spec owns all timing/lifecycle; critic reconciliation #7).
enum PillState: Equatable {
    case hidden
    case idleDot
    case listening(locked: Bool)
    case processing
    case success(words: Int?)
    /// Neutral informational chip (coaching hint, copied-to-clipboard, offline…).
    case notice(String)
    /// Error styling: errorContainer surface + "saved to History" framing.
    case error(String)
    /// A call was noticed; the pill offers to record it. The string names the app or site.
    case meetingPrompt(String)
    /// A meeting is recording: timer, waveform, stop. `micMuted`: only the far side is recorded.
    case meetingRecording(since: Date, micMuted: Bool)
    /// The recorded call ended; the meeting stops at `until` unless kept.
    case meetingEnding(until: Date)
    /// A stopped meeting's notes are being made; ends in the success check.
    case meetingNotes
}

/// Microphone level for the waveform. A plain reference, not published: the
/// level arrives ~30 times a second, and publishing it rebuilt the whole pill
/// view and re-laid out its hosting view on every tick. The waveform's Canvas
/// reads the latest value on its own timeline instead.
@MainActor
final class LevelSource {
    var value: Float = 0

    static let silent = LevelSource()
}

@MainActor
final class PillModel: ObservableObject {
    @Published var state: PillState = .idleDot
    @Published var elapsed: TimeInterval = 0
    /// Still-working slow state (>3s in processing — TimeoutPolicy.slowStateUI).
    @Published var slow = false
    /// The transcript is in the field as a draft and the writing model is
    /// rewriting it (`DictationCoordinator.writingDraft`).
    @Published var writing = false
    /// `SettingsStore.pillAnchor`, mirrored so the pill hugs the panel edge
    /// the anchor points at instead of floating in the panel's middle.
    @Published var anchor: Double = SettingsStore().pillAnchor
    let level = LevelSource()
    /// The recording meeting's mic and call levels (`MeetingEngine.liveLevels`),
    /// mic nil while muted, read by the meeting pill's waveform; set by `MeetingHUDController`.
    var meetingLevels: @MainActor () -> (mic: Float?, call: Float)? = { nil }
}
