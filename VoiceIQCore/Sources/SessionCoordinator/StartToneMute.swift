import Foundation

/// When the Mac start tone plays, and when "mute other audio while
/// dictating" mutes. The tone waits for the microphone's first audio, which
/// comes after `.recording`; the mute silences the earcons too, so while a
/// tone waits or sounds the mute waits for it to finish. `DictationController`
/// plays the tone and mutes.
public struct StartToneMute: Sendable, Equatable {
    private enum Tone: Sendable, Equatable {
        case none
        /// Waits for the first audio; the key went down at this uptime.
        case waiting(pressedAt: TimeInterval)
        /// Scheduled or sounding.
        case playing
    }

    private var tone = Tone.none
    private var muteAfterTone = false
    /// Counts sessions, so a late callback from an earlier tone does nothing.
    public private(set) var session = 0

    public init() {}

    /// `.warming`: with sounds on, a tone waits for the first audio.
    public mutating func warming(pressedAt: TimeInterval, soundsOn: Bool) {
        session += 1
        tone = soundsOn ? .waiting(pressedAt: pressedAt) : .none
        muteAfterTone = false
    }

    /// Each `.recording`. `muteDue` is the setting with no meeting recording.
    /// True means mute now; with a tone to come or sounding, it mutes later.
    public mutating func recording(muteDue: Bool) -> Bool {
        guard tone == .none else {
            muteAfterTone = muteDue
            return false
        }
        return muteDue
    }

    /// The microphone's first audio. Returns when the key went down if the
    /// tone should play now.
    public mutating func firstAudio() -> TimeInterval? {
        guard case .waiting(let pressedAt) = tone else { return nil }
        tone = .playing
        return pressedAt
    }

    /// The tone of `session` has finished, or will not play. True means mute now.
    public mutating func toneEnded(session: Int) -> Bool {
        guard session == self.session, tone == .playing else { return false }
        tone = .none
        defer { muteAfterTone = false }
        return muteAfterTone
    }

    /// Any state but `.recording`: no tone waits and nothing mutes later.
    public mutating func leftRecording() {
        tone = .none
        muteAfterTone = false
    }
}
