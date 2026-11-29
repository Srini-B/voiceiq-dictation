// Also compiled into the iPhone keyboard extension (project.yml), which links
// only VoiceIQBridge: import only SwiftUI here and use only this folder's types.
import SwiftUI

/// The meeting waveform's bar geometry, shared by every VoiceiQ waveform.
public enum VQWave {
    public static let barWidth: CGFloat = 3
    public static let pitch: CGFloat = 5
    /// The red dot for now at the live end.
    public static let nowDot: CGFloat = 8
    /// Room between the newest bar and the edge, where the dot sits.
    public static let nowInset: CGFloat = 14
}

/// Dictation's live waveform, on the Mac pill and the iPhone keyboard: the
/// meeting waveform drawn one-sided. Your bars, in the accent, rise from a
/// faint baseline as loud as the voice was; silence is a nub. The newest
/// level is at the right beside the red dot for now, and older ones scroll
/// off to the left. The caller samples the levels (0 to 1, newest last) and
/// passes new ones to redraw. Reduce Motion stops the scroll: every bar
/// stands at the latest level.
///
/// Plain shapes, no `Canvas`: in the iPhone keyboard a `Canvas` inside a
/// `TimelineView` drew nothing on a device (0.6.22).
public struct OneSidedLiveWaveform: View {
    public var levels: [Float]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(levels: [Float]) { self.levels = levels }

    public var body: some View {
        let dot = VQWave.nowDot
        let shown = reduceMotion ? levels.last.map { Array(repeating: $0, count: 512) } ?? [] : levels
        ZStack(alignment: .bottomTrailing) {
            // The line ends where the bars do, as the meeting waveform's.
            Rectangle()
                .fill(VQ.Colors.faint.opacity(0.5))
                .frame(height: 0.5)
                .padding(.trailing, VQWave.nowInset)
                .padding(.bottom, dot / 2 - 0.25)
            OneSidedBars(levels: shown)
                .fill(VQ.Colors.accent)
                .padding(.trailing, VQWave.nowInset)
                .padding(.bottom, dot / 2 + 1)
            Circle()
                .fill(VQ.Colors.record)
                .frame(width: dot, height: dot)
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
        for (age, level) in levels.reversed().enumerated() {
            let x = rect.maxX - width - CGFloat(age) * VQWave.pitch
            guard x >= rect.minX else { break }
            let height = max(width, rect.height * CGFloat(min(max(level, 0), 1)))
            path.addRoundedRect(in: CGRect(x: x, y: rect.maxY - height, width: width, height: height),
                                cornerSize: CGSize(width: width / 2, height: width / 2))
        }
        return path
    }
}
