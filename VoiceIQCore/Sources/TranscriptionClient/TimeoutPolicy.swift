import Foundation

/// The single source of truth for every network deadline in the app.
/// (Critic reconciliation #9 — no other file may define timeout constants.)
public enum TimeoutPolicy {
    /// When the HUD flips to the "Still working…" slow state.
    public static let slowStateUI: TimeInterval = 3

    /// Longest a transcription waits out a per-minute throttle before giving
    /// the row back to History.
    public static let rateLimitWait: TimeInterval = 65

    /// Loading and running the speaker model on a long meeting.
    public static func localMeeting(audioSeconds: Double) -> TimeInterval {
        max(600, 3 * audioSeconds)
    }

    /// Pre-recorded transcription: upload, queue and processing. AssemblyAI
    /// plans STT-3.7 at about 9 s p50 and 60 s p95 for a 5-minute file.
    public static func transcriptDeadline(audioDuration: TimeInterval) -> TimeInterval {
        90 + audioDuration / 2
    }
}
