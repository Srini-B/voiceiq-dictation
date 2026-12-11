import AVFoundation
import VoiceIQCore
import SwiftUI

/// One card per speaker with a line they said, to hear and name them.
struct AssignSpeakersView: View {
    let meeting: MeetingMeta
    let notes: MeetingNotes?
    let transcript: [TranscriptSegment]
    let folder: URL?
    /// Speaker id and the name to give it; an empty name clears the typed one.
    let rename: (String, String) -> Void
    let back: () -> Void
    @StateObject private var player = TurnPlayer()
    @State private var sample: [String: Int] = [:]
    /// The speaker whose name list is open.
    @State private var naming: String?
    /// The meeting's tracks, read off the main thread; nil until read.
    @State private var playback: PlaybackTracks?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: VoiceIQUI.Spacing.xs) {
                Button(action: back) { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
                    .help("Back to transcript")
                Text("Assign speakers").font(VoiceIQUI.TypeScale.title())
                Spacer()
            }
            .frame(height: 28)
            .padding(.horizontal, VoiceIQUI.Spacing.s)
            .padding(.top, VoiceIQUI.Spacing.s)
            ScrollView {
                VStack(spacing: VoiceIQUI.Spacing.xs) {
                    let tracks = tracks
                    ForEach(speakers, id: \.self) { card($0, tracks: tracks) }
                }
                .padding(VoiceIQUI.Spacing.s)
            }
        }
        .onDisappear(perform: player.stop)
        .task(id: folder) {
            guard let folder else { return }
            playback = await Task.detached(priority: .userInitiated) { PlaybackTracks(folder: folder) }.value
        }
    }

    /// Each speaker's track to play from, for the transcript and meeting
    /// shown now; empty until their tracks are read.
    private var tracks: [String: URL] {
        guard let folder, let playback else { return [:] }
        return playback.tracks(for: transcript, in: folder)
    }

    /// The note owner first, then everyone else in order of first turn.
    private var speakers: [String] {
        let others = MeetingSpeaker.others(in: transcript)
        return transcript.contains { $0.speaker == MeetingSpeaker.you } ? [MeetingSpeaker.you] + others : others
    }

    private func card(_ speaker: String, tracks: [String: URL]) -> some View {
        let color = Color(nsColor: SpeakerPalette.color(speaker, order: MeetingSpeaker.others(in: transcript)))
        let turns = samples(speaker)
        let turn = turns[(sample[speaker] ?? 0) % turns.count]
        let key = "\(speaker)-\(turn.start ?? 0)"
        return VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.xxs) {
            HStack(spacing: VoiceIQUI.Spacing.xs) {
                SpeakerNamePicker(speaker: speaker, name: meeting.displayName(speaker, notes: notes),
                                  typed: !(meeting.speakerNames[speaker] ?? "").isEmpty,
                                  known: meeting.knownNames(notes), color: color,
                                  open: Binding(get: { naming == speaker }, set: { if $0 { naming = speaker } else if naming == speaker { naming = nil } })) { rename(speaker, $0) }
                Spacer()
                Button { sample[speaker] = (sample[speaker] ?? 0) + 1; player.stop() } label: {
                    Label("Another line", systemImage: "shuffle")
                }
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .fixedSize()
                .font(VoiceIQUI.TypeScale.labelSmall())
                // ink2, not muted: the card is tinted with the speaker's colour.
                .foregroundStyle(VQ.Colors.ink2)
                .disabled(turns.count < 2)
                .help("Hear another line from this speaker")
                Button {
                    if let audio = tracks[speaker], let start = turn.start, let end = turn.end {
                        player.toggle(key, url: audio, from: start, to: end)
                    }
                } label: {
                    Image(systemName: player.playing == key ? "stop.fill" : "play.fill")
                }
                .foregroundStyle(color)
                .disabled(tracks[speaker] == nil || turn.start == nil || turn.end == nil)
                .help(player.playing == key ? "Stop" : "Play this line")
            }
            .buttonStyle(.borderless)
            if let suggested = meeting.unconfirmed(speaker, notes: notes), let name = suggested.name {
                // A guess (screen, calendar, voice or the notes), shown until confirmed or changed.
                // The reason gets its own lines, in full, above its buttons.
                Text("Suggested" + (suggested.evidence.map { ": \($0)" } ?? ""))
                    .font(VoiceIQUI.TypeScale.labelSmall())
                    .foregroundStyle(VQ.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: VoiceIQUI.Spacing.xs) {
                    Spacer()
                    // None of the names is right: the same list, with its field to type any name.
                    Button { naming = speaker } label: { Label("Other name…", systemImage: "pencil") }
                        .labelStyle(.titleAndIcon)
                        .font(VoiceIQUI.TypeScale.labelSmall())
                        .buttonStyle(.borderless)
                        .foregroundStyle(VQ.Colors.ink2)
                        .fixedSize()
                        .help("Pick or type another name for this speaker")
                    Button { rename(speaker, name) } label: { Label("Confirm", systemImage: "checkmark") }
                        .labelStyle(.titleAndIcon)
                        .font(VoiceIQUI.TypeScale.labelSmall())
                        .buttonStyle(.borderless)
                        .foregroundStyle(color)
                        .fixedSize()
                        .help("Keep \(name) for this speaker; their voice is then known in later meetings")
                }
            }
            Text(turn.text)
                .font(VoiceIQUI.TypeScale.body())
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(VoiceIQUI.Spacing.s)
        .background(RoundedRectangle(cornerRadius: VoiceIQUI.Radius.medium).fill(color.opacity(0.12)))
    }

    /// The speaker's longer lines first: a few words are rarely enough to know a voice.
    private func samples(_ speaker: String) -> [TranscriptSegment] {
        let turns = transcript.filter { $0.speaker == speaker }
        let words = { (turn: TranscriptSegment) in turn.text.split(whereSeparator: \.isWhitespace).count }
        let long = turns.filter { words($0) >= 6 }.sorted { words($0) > words($1) }
        return Array((long.isEmpty ? turns : long).prefix(12))
    }
}

/// The speaker's name; clicking it offers the names this meeting knows and a field for another.
private struct SpeakerNamePicker: View {
    let speaker: String, name: String
    /// The user typed this name, so it can be reset to the suggestion.
    let typed: Bool
    let known: [String]
    let color: Color
    @Binding var open: Bool
    let save: (String) -> Void

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 3) {
                Text(name).font(GTFont.flex(12, weight: 600)).foregroundStyle(color)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(VQ.Colors.muted)
            }
        }
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                SearchableList(options: known.map { SearchOption(value: $0, name: $0) }, isSelected: { $0 == name },
                               prompt: "Search or type a name", other: choose, choose: choose)
                if typed {
                    Button("Reset") { choose("") }
                        .buttonStyle(.link)
                        .foregroundStyle(VQ.Colors.accent)
                        .tint(VQ.Colors.accent)
                        .padding([.horizontal, .bottom], VoiceIQUI.Spacing.s)
                }
            }
        }
    }

    private func choose(_ value: String) { save(value); open = false }
}

/// Plays one turn of a recording.
@MainActor private final class TurnPlayer: ObservableObject {
    @Published private(set) var playing: String?
    private var player: AVAudioPlayer?
    private var stopper: Task<Void, Never>?

    func toggle(_ key: String, url: URL, from start: Double, to end: Double) {
        let again = playing == key
        stop()
        guard !again, let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.currentTime = max(0, start - 0.2)
        player.play()
        self.player = player; playing = key
        stopper = Task { [weak self] in
            try? await Task.sleep(for: .seconds(end - start + 0.4))
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        stopper?.cancel(); stopper = nil
        player?.stop(); player = nil
        playing = nil
    }
}
