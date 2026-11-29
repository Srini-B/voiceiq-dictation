import Combine
import SwiftUI
import VoiceIQBridge

/// The recording strip's waveform, between Cancel and Stop: VoiceiQ's live
/// bars (the meeting waveform's 3 pt bars on a 5 pt pitch, in the accent),
/// mirrored about the centre line and as tall as the voice was. The newest
/// level sits at the right edge and older ones scroll off to the left. Slots
/// with no level yet stay faint dots, so the line reads as the waveform's
/// place from the first frame. The levels are the app's `LevelBars`, so a
/// keyboard that appears mid-dictation shows the dictation so far.
///
/// Plain shapes on a timer, not a `Canvas` in a `TimelineView`: on an iPhone
/// (0.6.22) that version drew nothing in the keyboard, though it drew in the
/// Simulator. The keyboard's other live views already update this way.
struct LevelWave: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var levels: [Float] = []

    /// Redrawn this often; the app adds a level about as often.
    private let clock = Timer.publish(every: 0.06, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geometry in
            let slots = WaveBarsShape.slots(in: geometry.size.width)
            let shown = Array(levels.suffix(slots))
            ZStack {
                WaveBarsShape(levels: Array(repeating: 0, count: slots - shown.count), slots: slots, first: 0)
                    .fill(VQ.Colors.faint)
                WaveBarsShape(levels: shown, slots: slots, first: slots - shown.count)
                    .fill(VQ.Colors.accent)
            }
        }
        .onAppear(perform: advance)
        .onReceive(clock) { _ in advance() }
        .accessibilityHidden(true)
    }

    private func advance() {
        let latest = SharedStore.shared.levelBars
        // Reduce Motion stops the scroll: every bar stands at the latest level.
        let shown = reduceMotion ? Array(repeating: latest.last ?? 0, count: LevelBars.capacity) : latest
        if shown != levels { levels = shown }
    }
}

/// Bars in right-aligned slots across the rect, `levels` filling the slots
/// from `first` on. Silence is a dot; the loudest speech fills the height.
private struct WaveBarsShape: Shape {
    var levels: [Float]
    var slots: Int
    var first: Int

    static let width: CGFloat = 3
    static let pitch: CGFloat = 5

    static func slots(in width: CGFloat) -> Int {
        max(1, Int((width - Self.width) / pitch) + 1)
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (offset, level) in levels.enumerated() {
            let fromRight = slots - 1 - (first + offset)
            let height = max(Self.width, rect.height * CGFloat(min(max(level, 0), 1)))
            let bar = CGRect(x: rect.maxX - Self.width - CGFloat(fromRight) * Self.pitch,
                             y: rect.midY - height / 2, width: Self.width, height: height)
            path.addRoundedRect(in: bar, cornerSize: CGSize(width: Self.width / 2, height: Self.width / 2))
        }
        return path
    }
}
