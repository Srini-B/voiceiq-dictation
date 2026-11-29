// Also compiled into the iPhone keyboard extension (project.yml), which links
// only VoiceIQBridge: use only SwiftUI and this folder's types.
import SwiftUI

/// The meeting waveform's bar geometry, shared by every VoiceiQ waveform.
public enum VQWave {
    public static let barWidth: CGFloat = 3
    public static let pitch: CGFloat = 5

    /// Dictation bars under this height, 0 to 1 (about −51 dBFS on the scale
    /// below), are silence: a faint dot, not an accent bar, at every size.
    public static let silence: Float = 0.2
    /// Silence's dot, smaller than a bar so a quiet row reads as rest.
    public static let idleDot: CGFloat = 2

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
/// that it goes both ways"). Silence is a small faint dot in the middle,
/// the row fading toward both ends, so the
/// waveform still shows it is listening. The newest bar is at the right
/// edge, with no now-dot, and older ones scroll off to the left. The caller
/// samples the mic about every 100 ms, as the meeting waveform does, and
/// passes the bars' heights (`VQWave.height(rms:)` of each window's RMS,
/// newest last) to redraw. Reduce Motion stops the scroll: every bar stands
/// at the latest height.
///
/// Plain shapes, no `Canvas`: in the iPhone keyboard a `Canvas` inside a
/// `TimelineView` drew nothing on a device (0.6.22).
public struct LiveDictationWaveform: View {
    public var heights: [Float]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(heights: [Float]) { self.heights = heights }

    public var body: some View {
        let shown = reduceMotion ? heights.last.map { Array(repeating: $0, count: 512) } ?? [] : heights
        ZStack {
            // Silence: small soft dots that fade out toward both ends, so an
            // idle waveform reads as a calm, deliberate row rather than a
            // dotted rule (the Mac pill's weakest state).
            CentredBars(heights: shown, silent: true)
                .fill(VQ.Colors.faint)
                // The newest end fades only to 35%, so a pause straight after
                // speech still shows the waveform listening.
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.22),
                                             .init(color: .black, location: 0.78),
                                             .init(color: .black.opacity(0.35), location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
            CentredBars(heights: shown, silent: false).fill(VQ.Colors.accent)
        }
        // Time runs left to right in every language, as the bars are drawn.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

/// Bars centred on the rect's middle, the last level at the right edge:
/// the silent ones as small dots, or the others at their height.
private struct CentredBars: Shape {
    var heights: [Float]
    var silent: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let width = VQWave.barWidth
        // The slots that fit, centred in the frame on whole points, so the
        // row has the same margin at both ends and every edge stays crisp.
        let slots = ((rect.width + VQWave.pitch - width) / VQWave.pitch).rounded(.down)
        let span = slots * VQWave.pitch - (VQWave.pitch - width)
        let right = (rect.maxX - (rect.width - span) / 2).rounded(.down)
        // Every slot to the left edge: one with no level yet is silence, so
        // the waveform spans its width from the first frame, as the meeting's line does.
        let newest = heights.reversed() as [Float]
        for age in 0... {
            let x = right - width - CGFloat(age) * VQWave.pitch
            guard x >= rect.minX else { break }
            let share = age < newest.count ? newest[age] : 0
            guard (share < VQWave.silence) == silent else { continue }
            if silent {
                // A 2 pt dot centred in the 3 pt slot.
                let dot = VQWave.idleDot
                path.addEllipse(in: CGRect(x: x + (width - dot) / 2, y: (rect.midY - dot / 2).rounded(), width: dot, height: dot))
                continue
            }
            let height = max(width, rect.height * CGFloat(min(share, 1)))
            path.addRoundedRect(in: CGRect(x: x, y: rect.midY - height / 2, width: width, height: height),
                                cornerSize: CGSize(width: width / 2, height: width / 2))
        }
        return path
    }
}
