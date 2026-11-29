import Combine
import SwiftUI
import VoiceIQBridge

/// The recording strip's waveform, between Cancel and Stop: the shared
/// `LiveDictationWaveform` (the meeting waveform's own side, the same as the
/// Mac pill's) fed with the app's `LevelBars`, so a keyboard that appears
/// mid-dictation shows the dictation so far.
///
/// Redrawn on a timer, not in a `TimelineView`: on an iPhone (0.6.22) a
/// `TimelineView` version drew nothing in the keyboard, though it drew in the
/// Simulator. The keyboard's other live views already update this way.
struct LevelWave: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var heights: [Float] = []
    @State private var shownAt = Date.distantPast

    /// Checked this often, so each level the app adds every 100 ms shows within
    /// a frame or two and the bars step left as evenly as the meeting waveform's.
    /// Redrawn only when a level was added.
    private let clock = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    var body: some View {
        LiveDictationWaveform(heights: heights)
            .onAppear(perform: advance)
            .onReceive(clock) { _ in advance() }
    }

    private func advance() {
        // Under Reduce Motion every bar stands at the latest height, so take a
        // new one only twice a second, as the Mac pill does.
        let now = Date()
        guard !reduceMotion || now.timeIntervalSince(shownAt) >= 0.5 else { return }
        let latest = SharedStore.shared.levelBars
        if latest != heights { heights = latest; shownAt = now }
    }
}
