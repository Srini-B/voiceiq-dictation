import AVFoundation
import Combine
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
            await PlaybackTracks.load(folder: folder) { playback = $0 }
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
                SpeakerNamePicker(row: speaker, name: meeting.displayName(speaker, notes: notes),
                                  typed: !(meeting.speakerNames[speaker] ?? "").isEmpty,
                                  known: meeting.knownNames(notes), color: color,
                                  naming: $naming) { rename(speaker, $0) }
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

struct VoiceReviewView: View {
    let store: MeetingStore
    @ObservedObject var engine: MeetingEngine
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = TurnPlayer()
    @State private var review: VoiceReview?
    @State private var revision = 0
    @State private var failed = false
    @State private var naming: String?
    @State private var requested: VoiceReview.Source?
    @State private var unavailable: String?
    @State private var saveFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.s) {
            HStack {
                Text("Review voices").font(VoiceIQUI.TypeScale.title())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Choose a name to change it in that meeting. VoiceiQ uses your corrections when naming speakers in later meetings.")
                .font(VoiceIQUI.TypeScale.body()).foregroundStyle(VQ.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if failed {
                ContentUnavailableView {
                    Label("Couldn’t load voices", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Check that you can open the meetings folder.")
                } actions: { Button("Try again") { revision += 1 } }
            } else if let review {
                if review.known.isEmpty && review.other.isEmpty && review.unnamed.isEmpty {
                    ContentUnavailableView("No voices yet", systemImage: "waveform",
                                           description: Text("Other speakers appear here after VoiceiQ hears them in a meeting."))
                } else {
                    List {
                        section("Known voices", review.known, names: review.names)
                        section("Other names", review.other, names: review.names)
                        section("Unnamed voices", review.unnamed, names: review.names)
                    }
                    .listStyle(.inset)
                }
            } else {
                ProgressView("Loading voices…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(VQ.Spacing.page)
        .frame(width: 560, height: 500)
        .task(id: revision) {
            failed = false
            let result = await Task.detached(priority: .userInitiated) { [store] in try? VoiceReview(store: store) }.value
            guard !Task.isCancelled else { return }
            review = result
            failed = result == nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .gtMeetingsDidChange).receive(on: RunLoop.main)) { _ in
            naming = nil
            requested = nil
            player.stop()
            revision += 1
        }
        .onChange(of: engine.isRecording) { _, recording in if recording { dismiss() } }
        .onDisappear(perform: player.stop)
        .task(id: requested?.id) {
            guard let source = requested else { return }
            let clip = await Task.detached(priority: .userInitiated) { [store] in store.voiceSample(source) }.value
            guard !Task.isCancelled, !engine.isRecording else { return }
            requested = nil
            if let clip { player.toggle(source.id, url: clip.url, from: clip.start, to: clip.end, padding: 0) }
            if player.playing == nil { unavailable = source.id }
        }
        .alert("Couldn’t save the name", isPresented: $saveFailed) {
            Button("OK") {}
        } message: { Text("Check the meeting and try again. It may have changed since you opened the list.") }
    }

    @ViewBuilder private func section(_ title: String, _ sources: [VoiceReview.Source], names: [String]) -> some View {
        if !sources.isEmpty {
            Section(title) {
                ForEach(sources) { source in
                    let active = player.playing == source.id || requested?.id == source.id
                    HStack(spacing: VoiceIQUI.Spacing.s) {
                        Button {
                            player.stop()
                            unavailable = nil
                            requested = active ? nil : source
                        } label: {
                            Image(systemName: active ? "stop.fill" : "play.fill").frame(width: 24, height: 24)
                        }
                        .accessibilityLabel(active ? "Stop sample" : "Play sample")
                        .help(active ? "Stop" : "Play a short sample")
                        VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.xxs) {
                            HStack {
                                SpeakerNamePicker(row: source.id, name: source.name.isEmpty ? "Name speaker" : source.name,
                                                  typed: source.typed, known: names, color: VQ.Colors.accent,
                                                  naming: $naming) { name in
                                    do {
                                        guard !engine.isBusy(source.meeting.id) else { throw MeetingStore.VoiceReviewError.sourceChanged }
                                        try store.renameVoice(source, to: name)
                                    } catch { saveFailed = true; revision += 1 }
                                }
                                if !source.typed && !source.name.isEmpty { Text("Suggested") }
                                if source.short { Text("Too short to learn") }
                                if unavailable == source.id { Text("Sample unavailable") }
                            }
                            Text("\(source.meeting.displayTitle() ?? "Meeting") · \(MeetingSpeaker.defaultName(source.speaker))")
                                .font(VoiceIQUI.TypeScale.body()).foregroundStyle(VQ.Colors.ink).lineLimit(1)
                            Text(source.meeting.whenText)
                        }
                        .font(VoiceIQUI.TypeScale.labelSmall()).foregroundStyle(VQ.Colors.ink2)
                    }
                    .buttonStyle(.borderless)
                    .disabled(engine.isBusy(source.meeting.id))
                    .padding(.vertical, VoiceIQUI.Spacing.xxs)
                }
            }
        }
    }
}

/// The speaker's name; clicking it offers the names this meeting knows and a field for another.
private struct SpeakerNamePicker: View {
    let row: String, name: String
    /// The user typed this name, so it can be reset to the suggestion.
    let typed: Bool
    let known: [String]
    let color: Color
    @Binding var naming: String?
    let save: (String) -> Void

    private var open: Binding<Bool> {
        Binding(get: { naming == row }, set: { visible in
            if visible { naming = row }
            else if naming == row { naming = nil }
        })
    }

    var body: some View {
        Button { naming = row } label: {
            HStack(spacing: 3) {
                Text(name).font(GTFont.flex(12, weight: 600)).foregroundStyle(color)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(VQ.Colors.muted)
            }
        }
        .popover(isPresented: open, arrowEdge: .bottom) {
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

    private func choose(_ value: String) { save(value); open.wrappedValue = false }
}

/// Plays one turn of a recording.
@MainActor private final class TurnPlayer: ObservableObject {
    @Published private(set) var playing: String?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var configurationChange: AnyCancellable?
    private var playbackID: UUID?

    func toggle(_ key: String, url: URL, from start: Double, to end: Double, padding: Double = 0.2) {
        let again = playing == key
        stop()
        guard !again, let file = try? AVAudioFile(forReading: url) else { return }
        let rate = file.processingFormat.sampleRate
        guard rate.isFinite, rate > 0, file.length > 0 else { return }
        let duration = Double(file.length) / rate
        guard start < duration, end > start, end > 0 else { return }
        let first = AVAudioFramePosition((max(0, start - padding) * rate).rounded())
        let last = AVAudioFramePosition((min(duration, end + padding) * rate).rounded())
        guard last > first, let count = AVAudioFrameCount(exactly: last - first) else { return }

        // Limit the audio itself: a timer on the main actor can fire late.
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: file.processingFormat)
        do { try engine.start() } catch { return }
        let id = UUID()
        self.engine = engine; self.player = player; playbackID = id; playing = key
        let finished: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                if self?.playbackID == id { self?.stop() }
            }
        }
        // A route change can interrupt the engine without finishing the segment.
        configurationChange = NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange, object: engine)
            .sink { @Sendable _ in finished() }
        player.scheduleSegment(file, startingFrame: first, frameCount: count, at: nil,
                               completionCallbackType: .dataPlayedBack) { @Sendable _ in finished() }
        player.play()
    }

    func stop() {
        playbackID = nil
        configurationChange = nil
        player?.stop(); player = nil
        engine?.stop(); engine = nil
        playing = nil
    }
}
