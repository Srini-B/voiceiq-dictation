import SwiftUI
import VoiceIQCore

/// A dictation's or a note's audio: the playback bar, then Download, which
/// shares the `.m4a` so Save to Files keeps it. When the audio is not on this
/// device only the reason shows, not controls that do nothing.
struct RecordingAudioControls: View {
    let audio: RecordedAudio

    var body: some View {
        if audio.isAvailable {
            MeetingPlaybackBar(audio: audio, style: .theme)
            ShareLink(item: audio, preview: SharePreview(audio.name)) {
                Label("Download", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.compactSecondary)
        } else {
            Text("The audio isn't on this \(UIDevice.current.localizedModel).")
                .font(Theme.Fonts.footnote())
                .foregroundStyle(Theme.Colors.muted)
        }
    }
}
