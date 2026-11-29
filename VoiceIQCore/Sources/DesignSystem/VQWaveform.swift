// Also compiled into the iPhone keyboard extension (project.yml), which links
// only VoiceIQBridge: use only SwiftUI, this folder's types and
// `AudioLevelCurve`, which the keyboard compiles in as well.
import SwiftUI

/// The meeting waveform's bar geometry, shared by every VoiceiQ waveform.
public enum VQWave {
    public static let barWidth: CGFloat = 3
    public static let pitch: CGFloat = 5
    /// The red dot for now at the live end.
    public static let nowDot: CGFloat = 8
    /// Room between the newest bar and the edge, where the dot sits.
    public static let nowInset: CGFloat = 14

    /// Dictation bars under this height, 0 to 1 (about −51 dBFS on the scale
    /// below), are silence: a faint nub, not an accent bar, at every size.
    public static let silence: Float = 0.2

    /// A live bar's height, 0 to 1, for a buffer's RMS: the live meeting
    /// waveform's scale. −60 dBFS and quieter is a nub and −15 fills, so
    /// steady speech stands at about two thirds and the pauses between words dip.
    public static func height(rms: Float) -> Float {
        let dB = 20 * log10(Double(max(rms, 0.000_001)))
        return Float(min(max((dB + 60) / 45, 0), 1))
    }
}

/// Dictation's live waveform, on the Mac pill and the iPhone keyboard: the
/// meeting waveform's own side, with no line. Each bar, in the accent, grows
/// both ways from the middle as loud as the voice was, on the meeting's
/// scale (cyron, 2026-11-29: "no underline, make it center vertically so
/// that it goes both ways"). Silence is a faint nub in the middle, so the
/// waveform still shows it is listening. The newest level is at the right
/// edge, with no now-dot, and older ones scroll off to the left. The caller
/// samples the mic levels (`AudioLevelCurve`, newest last) about every
/// 100 ms, as the meeting waveform does, and passes new ones to redraw.
/// Reduce Motion stops the scroll: every bar stands at the latest level.
///
/// Plain shapes, no `Canvas`: in the iPhone keyboard a `Canvas` inside a
/// `TimelineView` drew nothing on a device (0.6.22).
public struct LiveDictationWaveform: View {
    public var levels: [Float]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(levels: [Float]) { self.levels = levels }

    public var body: some View {
        // The mic level's curve saturates near −21 dBFS and lifts quiet speech
        // to mid-height, which drew steady talk as a solid row of full bars.
        // Its inverse gives back the RMS the meeting waveform reads.
        let heights = levels.map { VQWave.height(rms: AudioLevelCurve.rms(fromLevel: $0)) }
        let shown = reduceMotion ? heights.last.map { Array(repeating: $0, count: 512) } ?? [] : heights
        ZStack {
            CentredBars(levels: shown, silent: true).fill(VQ.Colors.faint)
            CentredBars(levels: shown, silent: false).fill(VQ.Colors.accent)
        }
        // Time runs left to right in every language, as the bars are drawn.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

/// Bars centred on the rect's middle, the last level at the right edge:
/// the silent ones as nubs, or the others at their height.
private struct CentredBars: Shape {
    var levels: [Float]
    var silent: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let width = VQWave.barWidth
        // Whole points, so a bar's edges stay crisp wherever the row ends.
        let right = rect.maxX.rounded(.down)
        // Every slot to the left edge: one with no level yet is silence, so
        // the waveform spans its width from the first frame, as the meeting's line does.
        let newest = levels.reversed() as [Float]
        for age in 0... {
            let x = right - width - CGFloat(age) * VQWave.pitch
            guard x >= rect.minX else { break }
            let level = age < newest.count ? newest[age] : 0
            guard (level < VQWave.silence) == silent else { continue }
            let height = silent ? width : max(width, rect.height * CGFloat(min(level, 1)))
            path.addRoundedRect(in: CGRect(x: x, y: rect.midY - height / 2, width: width, height: height),
                                cornerSize: CGSize(width: width / 2, height: width / 2))
        }
        return path
    }
}

/// The view's name before it was centred. PR #179 renames its one call and
/// deletes this when it merges main.
public typealias OneSidedLiveWaveform = LiveDictationWaveform
