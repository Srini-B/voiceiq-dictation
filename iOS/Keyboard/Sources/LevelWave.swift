import Combine
import SwiftUI
import VoiceIQBridge

/// The recording strip's waveform, between Cancel and Stop: the shared
/// `OneSidedLiveWaveform` (the meeting waveform, one-sided, the same as the
/// Mac pill's) fed with the app's `LevelBars`, so a keyboard that appears
/// mid-dictation shows the dictation so far.
///
/// Redrawn on a timer, not in a `TimelineView`: on an iPhone (0.6.22) a
/// `TimelineView` version drew nothing in the keyboard, though it drew in the
/// Simulator. The keyboard's other live views already update this way.
struct LevelWave: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var levels: [Float] = []

    /// Redrawn this often; the app adds a level about as often.
    private let clock = Timer.publish(every: 0.06, on: .main, in: .common).autoconnect()

    var body: some View {
        OneSidedLiveWaveform(levels: levels)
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
