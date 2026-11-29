import SwiftUI
import VoiceIQCore

/// The pill's 5-bar working animation, for processing and "Making notes…":
/// the bars run a gentle chase. Writing state (the transcript is in the field
/// as a draft and the writing model rewrites it): one crest sweeps left to
/// right in the shimmer's colors, like a pen passing over the line. The live
/// level is `DictationWave` and `LiveWaveBars`.
struct WaveformView: View {
    var writing = false
    /// One colour for every bar; nil keeps the brand colour.
    var tint: Color? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let barWidth: CGFloat = 6
    private static let gap: CGFloat = 4
    private static let maxHeight: CGFloat = 38
    private static let weights: [CGFloat] = [0.6, 0.88, 1.0, 0.8, 0.55]
    private static let phases: [Double] = [0.0, 0.9, 1.7, 2.6, 3.4]

    var body: some View {
        if reduceMotion {
            staticBars
        } else {
            // The chase runs at ~0.7 Hz, so 12 redraws a second is plenty.
            TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { timeline in
                Canvas { context, size in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    drawBars(context: &context, size: size, time: t)
                }
            }
            .frame(width: totalWidth, height: Self.maxHeight)
        }
    }

    private var totalWidth: CGFloat {
        Self.barWidth * 5 + Self.gap * 4
    }

    private func drawBars(context: inout GraphicsContext, size: CGSize, time: Double) {
        let sweep = (time.truncatingRemainder(dividingBy: 1.2)) / 1.2
        for index in 0..<5 {
            let height = barHeight(index: index, time: time)
            let x = CGFloat(index) * (Self.barWidth + Self.gap)
            let rect = CGRect(x: x, y: (size.height - height) / 2, width: Self.barWidth, height: height)
            let path = Path(roundedRect: rect, cornerRadius: Self.barWidth / 2)
            let hue = (Double(index) / 5.0 + sweep).truncatingRemainder(dividingBy: 1.0)
            context.fill(path, with: .color(tint ?? (writing ? shimmerColor(at: hue) : VQ.Colors.accent)))
        }
    }

    private func barHeight(index: Int, time: Double) -> CGFloat {
        if writing {
            // One crest travels across the bars every 0.9 s, with a beat of
            // rest before the next.
            let crest = (time / 0.9).truncatingRemainder(dividingBy: 1.0) * 7 - 1
            let distance = Double(index) - crest
            return 8 + 26 * CGFloat(exp(-distance * distance / 0.9))
        }
        // Gentle 4-phase chase between 10 and 22pt, staggered — "thinking".
        let phase = sin(time * 2 * .pi / 1.4 + Self.phases[index])
        return 16 + phase * 6
    }

    private func shimmerColor(at position: Double) -> Color {
        // A light sweep along the brand blue while the text is written.
        let wave = 0.55 + 0.45 * sin(position * 2 * .pi)
        return VQ.Colors.accent.opacity(wave)
    }

    /// Reduce Motion: five still bars.
    private var staticBars: some View {
        HStack(spacing: Self.gap) {
            ForEach(0..<5, id: \.self) { index in
                RoundedRectangle(cornerRadius: Self.barWidth / 2)
                    .fill(tint ?? VQ.Colors.accent)
                    .frame(width: Self.barWidth, height: 6 + Self.weights[index] * 14)
                    .opacity(0.8)
            }
        }
        .frame(height: Self.maxHeight)
    }
}

/// Dictation's live waveform on the pill: the mic level every 100 ms, as the
/// meeting waveform samples, drawn one-sided (`OneSidedLiveWaveform`).
struct DictationWave: View {
    let level: LevelSource
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var history: [Float] = []

    var body: some View {
        OneSidedLiveWaveform(levels: history)
            // Restarted when Reduce Motion changes: the loop keeps the value it began with.
            .task(id: reduceMotion) {
                while !Task.isCancelled {
                    let latest = level.value
                    // Reduce Motion stops the scroll: every bar stands at the latest level,
                    // updated twice a second rather than ten times.
                    if reduceMotion {
                        history = Array(repeating: latest, count: 30)
                    } else {
                        history.append(latest)
                        if history.count > 30 { history.removeFirst(history.count - 30) }
                    }
                    try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 100))
                }
            }
            .accessibilityHidden(true)
    }
}
