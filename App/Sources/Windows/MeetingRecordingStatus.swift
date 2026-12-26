import SwiftUI
import VoiceIQCore

/// What the notes pane shows while its meeting records: a red mark with the
/// running time, Discard, and the live waveform of both sides of the call in
/// the same capsule as the player that replaces it when the recording ends.
struct MeetingRecordingStatus: View {
    @ObservedObject var engine: MeetingEngine
    let since: Date
    let discard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.s) {
            HStack(spacing: VoiceIQUI.Spacing.s) {
                Image(systemName: engine.isPaused ? "pause.fill" : "circle.fill").foregroundStyle(VQ.Colors.record)
                TimelineView(.periodic(from: since, by: 1)) { context in
                    let elapsed = (engine.pausedAt ?? context.date).timeIntervalSince(engine.timerStart)
                    Text("\(engine.isPaused ? "Paused" : "Recording")  \(Self.clock(elapsed))")
                        .font(VoiceIQUI.TypeScale.body().monospacedDigit())
                }
                Spacer(minLength: VoiceIQUI.Spacing.s)
                Button("Discard…", role: .destructive, action: discard)
                    .help("Delete this recording without making notes")
            }
            LiveMeetingWaveform(engine: engine, style: .voiceIQ, hearsCall: true)
        }
    }

    /// "0:07", "12:40", "1:02:05".
    static func clock(_ seconds: TimeInterval) -> String { MeetingPlaybackBar.clock(seconds) }
}

extension WaveformStyle {
    /// The Mac's meeting waveform type: caption for the legend, meta with tabular figures for times.
    static let voiceIQ = WaveformStyle(label: GTFont.flex(VQ.TypeScale.caption.size, weight: VQ.TypeScale.caption.weight),
                                       time: GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight).monospacedDigit())
}
