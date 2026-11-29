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

    /// A live bar's height, 0 to 1, for a buffer's RMS: the live meeting
    /// waveform's scale. −60 dBFS and quieter is a nub and −15 fills, so
    /// steady speech stands at about two thirds and the pauses between words dip.
    public static func height(rms: Float) -> Float {
        let dB = 20 * log10(Double(max(rms, 0.000_001)))
        return Float(min(max((dB + 60) / 45, 0), 1))
    }
}

/// Dictation's live waveform, on the Mac pill and the iPhone keyboard: the
/// meeting waveform drawn one-sided. Your bars, in the accent, rise from a
/// faint baseline as loud as the voice was, on the meeting's scale; silence
/// is a nub. The newest level is at the right beside the red dot for now,
/// and older ones scroll off to the left. The caller samples the mic levels
/// (`AudioLevelCurve`, newest last) about every 100 ms, as the meeting
/// waveform does, and passes new ones to redraw. Reduce Motion stops the
/// scroll: every bar stands at the latest level.
///
/// Plain shapes, no `Canvas`: in the iPhone keyboard a `Canvas` inside a
/// `TimelineView` drew nothing on a device (0.6.22).
public struct OneSidedLiveWaveform: View {
    public var levels: [Float]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(levels: [Float]) { self.levels = levels }

    public var body: some View {
        let dot = VQWave.nowDot
        // The mic level's curve saturates near −21 dBFS and lifts quiet speech
        // to mid-height, which drew steady talk as a solid row of full bars.
        // Its inverse gives back the RMS the meeting waveform reads.
        let heights = levels.map { VQWave.height(rms: AudioLevelCurve.rms(fromLevel: $0)) }
        let shown = reduceMotion ? heights.last.map { Array(repeating: $0, count: 512) } ?? [] : heights
        ZStack(alignment: .bottomTrailing) {
            // The line ends where the bars do, as the meeting waveform's.
            Rectangle()
                .fill(VQ.Colors.faint.opacity(0.5))
                .frame(height: 0.5)
                .padding(.trailing, VQWave.nowInset)
            OneSidedBars(levels: shown)
                .fill(VQ.Colors.accent)
                .padding(.trailing, VQWave.nowInset)
                .padding(.bottom, 1)
            // On the line with the bars, where the next one will stand. Centred
            // on the line, as on the two-sided meeting waveform, half of it hung
            // below everything else.
            Circle()
                .fill(VQ.Colors.record)
                .frame(width: dot, height: dot)
                .padding(.bottom, 1)
        }
        // Time runs left to right in every language, as the bars are drawn.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

/// Bars standing on the rect's bottom edge, the last level at the right edge.
private struct OneSidedBars: Shape {
    var levels: [Float]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let width = VQWave.barWidth
        // Whole points, so a bar's edges stay crisp wherever the row ends.
        let right = rect.maxX.rounded(.down)
        for (age, level) in levels.reversed().enumerated() {
            let x = right - width - CGFloat(age) * VQWave.pitch
            guard x >= rect.minX else { break }
            let height = max(width, rect.height * CGFloat(min(max(level, 0), 1)))
            path.addRoundedRect(in: CGRect(x: x, y: rect.maxY - height, width: width, height: height),
                                cornerSize: CGSize(width: width / 2, height: width / 2))
        }
        return path
    }
}
