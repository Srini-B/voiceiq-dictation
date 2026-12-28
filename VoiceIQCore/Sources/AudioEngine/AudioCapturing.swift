import Foundation

/// Result of a completed (or stopped) capture.
public struct AudioCaptureResult: Equatable, Sendable {
    public var framesWritten: Int64
    public var durationSeconds: Double
    /// Seconds-from-start positions where a device change may have left a seam.
    public var gapMarkers: [Double]
    /// Peak metered level (`AudioLevelCurve` of `onRMS`). Distinguishes "held the
    /// key in silence" from "spoke but transcription came back empty" (F9a vs F9b).
    public var peakLevel: Float
    /// The same peak, computed from the bytes actually written to disk rather
    /// than from the tap. Logged alongside `peakLevel` so the two can be compared
    /// on real sessions before anything is gated on the written one.
    public var writtenPeakLevel: Float
    /// False when NOTHING measured this session's loudness — no metered buffer,
    /// no written buffer. Callers must then assume speech and upload: a wasted
    /// round-trip costs a fraction of a cent, a discarded session costs the words.
    public var peakIsTrustworthy: Bool

    public init(
        framesWritten: Int64,
        durationSeconds: Double,
        gapMarkers: [Double] = [],
        peakLevel: Float = 1.0,
        writtenPeakLevel: Float = 1.0,
        peakIsTrustworthy: Bool = true
    ) {
        self.framesWritten = framesWritten
        self.durationSeconds = durationSeconds
        self.gapMarkers = gapMarkers
        self.peakLevel = peakLevel
        self.writtenPeakLevel = writtenPeakLevel
        self.peakIsTrustworthy = peakIsTrustworthy
    }
}

/// Seam for the coordinator so it can be tested headless with a fake recorder.
public protocol AudioCapturing: AnyObject, Sendable {
    /// Each metering window's RMS (about 100 ms), linear 0…1 and unsaturated,
    /// delivered on an arbitrary queue. Listeners apply `AudioLevelCurve` for
    /// the 0…1 level; the dictation waveform draws the RMS on the meeting scale.
    var onRMS: (@Sendable (Float) -> Void)? { get set }
    /// Fired once per start, when the first buffer of audio arrives. `start`
    /// returning is not that moment: on a Bluetooth route it can be seconds earlier.
    var onFirstAudio: (@Sendable () -> Void)? { get set }
    /// May follow the first buffer while a Bluetooth input switches profiles.
    var onToneReady: (@Sendable () -> Void)? { get set }
    /// Fired when the input device changed mid-recording (informational).
    var onDeviceChange: (@Sendable (String) -> Void)? { get set }
    /// Fired once when disk writes fail persistently (F22) — captured audio up to
    /// that point is preserved; the coordinator should finalize early.
    var onWriteFailure: (@Sendable () -> Void)? { get set }
    /// Fired once when the engine dies mid-recording and cannot be revived
    /// (rebuild failed, or the reconnect circuit breaker tripped). Captured
    /// audio up to the seam is preserved; the coordinator should finalize with
    /// what exists — a pill that keeps "listening" while nothing records is the
    /// worst kind of word loss. The message describes the cause for the user.
    var onEngineDied: (@Sendable (String) -> Void)? { get set }
    /// The 16 kHz mono samples of each buffer as it is written, in order, on
    /// the write queue. The realtime transcription streams them.
    var onSamples: (@Sendable ([Int16]) -> Void)? { get set }
    /// Starts the engine and begins writing CAF to `url` immediately.
    func start(writingTo url: URL) throws
    /// Synchronously mark the end of input in host uptime nanoseconds, even
    /// during startup. A later drain must not extend either audio output.
    func endInput(at time: UInt64)
    /// Stops and finalizes the file, first draining the HAL's in-flight buffer
    /// so the tail of the last word is not discarded. Safe to call once.
    func stop() async -> AudioCaptureResult
}
