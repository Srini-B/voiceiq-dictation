import SwiftUI

#if os(macOS)
public enum MeetingPillHover {
    public static func contains(_ pointer: CGPoint?, in frame: CGRect) -> Bool {
        guard let pointer else { return false }
        return Capsule().path(in: frame).contains(pointer)
    }
}
#endif

/// Type for the meeting waveforms; each app passes its own scale. Colours
/// come from the shared design tokens (`VQ.Colors`), the same on both.
public struct WaveformStyle: Sendable {
    public var label: Font
    /// Meta size, tabular figures.
    public var time: Font

    public init(label: Font, time: Font) {
        self.label = label; self.time = time
    }
}

/// How loud each side of a recording is, one value per 100 ms, 0 to 1.
public struct MeetingLoudness: Sendable, Equatable {
    public var you: [Float]
    /// Nil when the recording has no call side: a dictation, or an iPhone note,
    /// which records the room on the mic track alone.
    public var call: [Float]?
    public var duration: TimeInterval

    /// Reads both tracks; seconds for a long meeting, so call it off the main actor.
    public static func read(folder: URL) throws -> MeetingLoudness {
        let mic = try TrackAudio(url: folder.appendingPathComponent("mic.caf"), detectQuietSpeech: false)
        let system = try TrackAudio(url: folder.appendingPathComponent("system.caf"), detectQuietSpeech: false)
        return MeetingLoudness(you: heights(mic), call: system.frames > 0 ? heights(system) : nil,
                               duration: max(mic.duration, system.duration))
    }

    /// A meeting's two tracks, or a dictation's `audio.caf` read like a mic track.
    static func read(_ source: RecordedAudio.Source) throws -> MeetingLoudness {
        switch source {
        case .meeting(let folder): return try read(folder: folder)
        case .dictation(let caf):
            let track = try TrackAudio(url: caf, detectQuietSpeech: false)
            return MeetingLoudness(you: heights(track), call: nil, duration: track.duration)
        }
    }

    /// Each track levelled the way the transcriber hears it (`TrackAudio.gain`),
    /// so a quiet call side draws as tall as a loud mic.
    private static func heights(_ track: TrackAudio) -> [Float] {
        let boost = 20 * log10(track.gain)
        return track.levels.map { height(dB: $0 + boost, floor: -50, full: -10) }
    }

    /// `count` bars across the meeting, each the root mean square of its
    /// stretch. The loudest moment would draw steady talk as a solid block, and
    /// the mean would hide someone who speaks a tenth of a long call. The RMS
    /// keeps steady talk below full height and still shows a short turn. With
    /// fewer levels than bars, as in a short dictation, each bar blends its two
    /// nearest levels, so the shape doesn't draw as flat runs of equal bars.
    func bars(_ count: Int) -> [WaveBar] {
        let length = max(you.count, call?.count ?? 0)
        guard length > 0 else { return Array(repeating: WaveBar(you: 0, call: call == nil ? nil : 0), count: count) }
        func level(_ values: [Float], _ index: Int) -> Float {
            if length < count {
                let at = max(0, (Double(index) + 0.5) * Double(length) / Double(count) - 0.5)
                let low = Int(at), high = min(low + 1, length - 1)
                func value(_ i: Int) -> Float { i < values.count ? values[i] : 0 }
                let blend = Float(at - Double(low))
                return value(low) * (1 - blend) + value(high) * blend
            }
            let start = index * length / count, end = max(start + 1, (index + 1) * length / count)
            guard start < values.count else { return 0 }
            let stretch = values[start..<min(end, values.count)]
            return (stretch.reduce(0) { $0 + $1 * $1 } / Float(stretch.count)).squareRoot()
        }
        return (0..<count).map { index in
            WaveBar(you: level(you, index), call: call.map { level($0, index) })
        }
    }

    /// `floor` and quieter is flat; `full` and louder fills the side.
    static func height(dB: Double, floor: Double, full: Double) -> Float {
        Float(min(max((dB - floor) / (full - floor), 0), 1))
    }
}

/// One bar: your side and the call's, 0 to 1.
struct WaveBar {
    /// Nil while your mic was muted.
    var you: Float?
    /// Nil when there is no call side; your side is then drawn both ways from the middle.
    var call: Float?
}

/// Bars centred on the middle: you above and the call below a line between
/// them, or, with one track (a dictation, or the iPhone's room), your side
/// both ways with no line (cyron, 2026-11-29). Live, your side is the accent and the call
/// ink2. In playback both sides of the first `played` bars are ink and the rest
/// `unplayed`: at least 3:1 on the player and 3:1 from ink, so the playhead shows.
private struct WaveBars: View {
    let bars: [WaveBar]
    var played: Int?
    /// Live: the newest bar sits at the right edge and older ones scroll off to the left.
    var trailing = false

    static let width = VQWave.barWidth
    static let pitch = VQWave.pitch
    /// Muted in light; lighter than muted in dark, where muted sat 2.8:1 from ink.
    static let unplayed = VQ.Colors.dynamic(light: 0x6E727C, dark: 0x7A7E88)

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2, half = mid - 1
            // The line divides two tracks; one track has nothing to divide.
            if bars.contains(where: { $0.call != nil }) {
                context.fill(Path(CGRect(x: 0, y: mid - 0.25, width: size.width, height: 0.5)),
                             with: .color(VQ.Colors.faint.opacity(0.5)))
            }
            let first = trailing ? CGFloat(bars.count) * Self.pitch - size.width : 0
            for (index, bar) in bars.enumerated() {
                let x = CGFloat(index) * Self.pitch - first
                // Whole bars only: one cut by the left edge read as a glitch (Fable on #179).
                guard x >= 0, x < size.width else { continue }
                let unplayed = played.map { index >= $0 } ?? false
                let youColor = unplayed ? Self.unplayed : played == nil ? VQ.Colors.accent : VQ.Colors.ink
                let callColor = unplayed ? Self.unplayed : played == nil ? VQ.Colors.ink2 : VQ.Colors.ink
                func draw(_ y: CGFloat, _ height: CGFloat, _ color: Color) {
                    let rect = CGRect(x: x, y: y, width: Self.width, height: max(height, Self.width))
                    context.fill(Path(roundedRect: rect, cornerRadius: Self.width / 2), with: .color(color))
                }
                guard let you = bar.you else {
                    // Muted: a dot on the line where your side would be.
                    draw(mid - Self.width, Self.width, Self.unplayed)
                    if let call = bar.call { draw(mid + 1, CGFloat(call) * half, callColor) }
                    continue
                }
                let up = CGFloat(you) * half
                if let call = bar.call {
                    draw(mid - 1 - max(up, Self.width), up, youColor)
                    draw(mid + 1, CGFloat(call) * half, callColor)
                } else {
                    if up * 2 < Self.width {
                        // One track at rest: the dictation waveform's small dot.
                        let dot = VQWave.idleDot
                        context.fill(Path(ellipseIn: CGRect(x: x + (Self.width - dot) / 2, y: (mid - dot / 2).rounded(),
                                                            width: dot, height: dot)), with: .color(youColor))
                    } else {
                        draw(mid - max(up, Self.width / 2), up * 2, youColor)
                    }
                }
            }
        }
    }
}

/// The recording card's waveform, newest at the right, scrolling left as the
/// meeting goes on, in the playback pill's capsule so it keeps its shape when
/// the recording ends. With a call side (the Mac): you above the line, the call
/// below. With one track (iPhone): `LiveDictationWaveform`, centred both ways
/// with no line. No red now-dot on either.
public struct LiveMeetingWaveform: View {
    @ObservedObject var engine: MeetingEngine
    let style: WaveformStyle
    /// iPhone hears the room on one track, so its waveform has no call side.
    let hearsCall: Bool
    @State private var history: [WaveBar] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(engine: MeetingEngine, style: WaveformStyle, hearsCall: Bool) {
        self.engine = engine; self.style = style; self.hearsCall = hearsCall
    }

    public var body: some View {
        HStack(spacing: 10) {
            if hearsCall {
                VStack(alignment: .leading, spacing: 0) {
                    // Sized for the longer word, so muting doesn't move the waveform.
                    ZStack(alignment: .leading) {
                        Label("Muted", systemImage: "mic.slash.fill").hidden()
                        Label(muted ? "Muted" : "You", systemImage: muted ? "mic.slash.fill" : "mic.fill")
                            .foregroundStyle(muted ? VQ.Colors.muted : VQ.Colors.accent)
                    }
                    Spacer(minLength: 0)
                    Label("Call", systemImage: "speaker.wave.2.fill").foregroundStyle(VQ.Colors.ink2)
                }
                .labelStyle(WaveLegendLabelStyle())
                .font(style.label)
                .fixedSize()
                .padding(.vertical, 4)
            }
            if hearsCall {
                WaveBars(bars: history, trailing: true)
            } else {
                // One track: drawn as dictation is, centred with faint nubs for
                // silence across the width from the start.
                LiveDictationWaveform(heights: history.map { $0.you ?? 0 })
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 16)
        .frame(height: 48)
        .meetingCapsule()
        // The whole row is the VoiceOver element: the one-track waveform's
        // shapes span only its nub row, which made a 3 pt focus target.
        .contentShape(.accessibility, Rectangle())
        // Restarted when Reduce Motion changes: the loop keeps the value it began with.
        .task(id: reduceMotion) {
            while !Task.isCancelled {
                sample()
                // Under Reduce Motion the one-track waveform stands every bar at
                // the latest height, so update it calmly, as the Mac pill does.
                try? await Task.sleep(for: .milliseconds(reduceMotion && !hearsCall ? 500 : 100))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live sound")
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// Only the Mac can mute the mic mid-meeting.
    private var muted: Bool {
        #if os(macOS)
        engine.micMute.isMuted
        #else
        false
        #endif
    }

    private func sample() {
        guard let levels = engine.liveLevels else { return }
        history.append(WaveBar(you: muted ? nil : VQWave.height(rms: levels.mic),
                               call: hearsCall ? VQWave.height(rms: levels.call) : nil))
        if history.count > 400 { history.removeFirst(history.count - 400) }
    }

    private var accessibilityValue: String {
        if engine.isPaused { return "Paused" }
        let recent = history.suffix(10)
        func hearing(_ side: (WaveBar) -> Float?) -> String {
            recent.contains { (side($0) ?? 0) > 0.3 } ? "hearing sound" : "quiet"
        }
        let you = muted ? "Your mic is muted" : "You: \(hearing(\.you))"
        return hearsCall ? "\(you). Call: \(hearing { $0.call })" : hearing(\.you)
    }
}

/// The meeting waveform's live bars alone, for the Mac meeting pill: you
/// above the line and the call below, newest at the right, scrolling left. Dictation's version is `LiveDictationWaveform`.
public struct LiveWaveBars: View {
    /// Read every 100 ms, 0 to 1. A nil `you` is a muted mic.
    let sample: @MainActor () -> (you: Float?, call: Float)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var history: [WaveBar] = []

    public init(sample: @escaping @MainActor () -> (you: Float?, call: Float)) {
        self.sample = sample
    }

    public var body: some View {
        WaveBars(bars: history, trailing: true)
            // Restarted when Reduce Motion changes: the loop keeps the value it began with.
            .task(id: reduceMotion) {
                while !Task.isCancelled {
                    let level = sample()
                    let bar = WaveBar(you: level.you, call: level.call)
                    // Reduce Motion stops the scroll: every bar stands at the latest level,
                    // updated twice a second rather than ten times.
                    if reduceMotion {
                        history = Array(repeating: bar, count: 60)
                    } else {
                        history.append(bar)
                        if history.count > 120 { history.removeFirst(history.count - 120) }
                    }
                    try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 100))
                }
            }
            .accessibilityHidden(true)
    }
}

extension View {
    /// The meeting player's floating capsule: surface (raised in dark), hairline ring, the one shadow.
    func meetingCapsule() -> some View {
        background {
            Capsule().fill(VQ.Colors.surface)
                .overlay(Capsule().strokeBorder(VQ.Colors.hairline, lineWidth: 1))
                .vqFloatingShadow()
        }
    }
}

/// Icon and word, the icon small enough to sit in a caption line.
private struct WaveLegendLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// The playback bar for every recording, meetings and dictations alike: play
/// and pause, back 15 seconds, the time, the waveform to tap or drag to a
/// moment, the length, and the speed. A meeting draws both sides (you above
/// the line, the call below); a dictation, with one track, draws it centred
/// both ways with no line.
public struct MeetingPlaybackBar: View {
    let audio: RecordedAudio
    let style: WaveformStyle
    @StateObject private var player: RecordingPlayer
    @State private var loudness: MeetingLoudness?
    /// Where the finger or pointer is while dragging along the waveform, 0 to 1.
    /// Gesture state, so a drag the system cancels never leaves it set.
    @GestureState private var scrub: Double?
    /// Kept across recordings and launches.
    @AppStorage("meetingPlaybackRate") private var rate: Double = 1

    static let rates: [Double] = [1, 1.5, 2]
    #if os(iOS)
    /// Apple's minimum touch target.
    static let target: CGFloat = 44
    /// A drag must travel this far before it scrubs, so a scroll that starts on the waveform still scrolls.
    static let dragStart: CGFloat = 20
    static let spacing: CGFloat = 0
    #else
    static let target: CGFloat = 30
    static let dragStart: CGFloat = 2
    static let spacing: CGFloat = 6
    #endif

    /// Most recently read meeting waveforms, so selecting one again doesn't read both tracks again.
    @MainActor private static var cache: [RecordedAudio.Source: MeetingLoudness] = [:]
    @MainActor private static var cacheOrder: [RecordedAudio.Source] = []

    public init(audio: RecordedAudio, style: WaveformStyle, player: RecordingPlayer? = nil) {
        _player = StateObject(wrappedValue: player ?? RecordingPlayer())
        self.audio = audio; self.style = style
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: player.state == .playing ? 0.1 : 60)) { _ in
            // The player knows the length as soon as it plays, before a long meeting's waveform is read.
            let duration = loudness?.duration ?? player.duration ?? 0
            let position = scrub.map { $0 * duration } ?? min(player.position, duration)
            // On iPhone the 44 pt targets already space the controls. The times
            // win space from the waveform first, then shrink, so they never
            // spill out of the capsule on a narrow phone or at large type.
            HStack(spacing: Self.spacing) {
                playButton
                Button { player.seek(to: player.position - 15) } label: {
                    Image(systemName: "gobackward.15")
                        .frame(minWidth: Self.target, minHeight: Self.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(VQ.Colors.ink)
                .accessibilityLabel("Back 15 seconds")
                .help("Back 15 seconds")
                // The waveform's value reads the same times.
                Text(Self.clock(position)).font(style.time).foregroundStyle(VQ.Colors.ink)
                    .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                    .padding(.horizontal, 3).accessibilityHidden(true)
                waveform(progress: duration > 0 ? position / duration : 0, duration: duration)
                Text(Self.clock(duration)).font(style.time).foregroundStyle(VQ.Colors.muted)
                    .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                    .padding(.horizontal, 3).accessibilityHidden(true)
                speedButton
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: 48)
        .meetingCapsule()
        .task(id: audio.source) {
            loudness = nil
            guard let source = audio.source else { return }
            if let cached = Self.cache[source] { loudness = cached; return }
            // Only meetings are kept: a dictation reads in milliseconds, and
            // browsing dictations must not push out a long meeting's waveform.
            let keep: Bool
            if case .meeting = source { keep = true } else { keep = false }
            let reader = Task.detached(priority: .utility) { try MeetingLoudness.read(source) }
            // Choosing another recording stops this read, not only its result.
            let read = await withTaskCancellationHandler { try? await reader.value } onCancel: { reader.cancel() }
            guard !Task.isCancelled, let read else { return }
            loudness = read
            guard keep else { return }
            Self.cache[source] = read
            Self.cacheOrder.removeAll { $0 == source }
            Self.cacheOrder.append(source)
            if Self.cacheOrder.count > 8 { Self.cache[Self.cacheOrder.removeFirst()] = nil }
        }
        .onAppear { player.rate = Float(rate) }
        .onChange(of: audio.source) { _, _ in player.stop() }
        .onDisappear { player.stop() }
    }

    private var playButton: some View {
        Button { player.playPause(audio) } label: {
            ZStack {
                if player.state == .preparing {
                    ProgressView().controlSize(.small).tint(VQ.Colors.canvas)
                } else {
                    Image(systemName: player.state == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(VQ.Colors.canvas)
                }
            }
            .frame(width: 30, height: 30)
            .background(Circle().fill(VQ.Colors.ink))
            .frame(minWidth: Self.target, minHeight: Self.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(player.state == .playing ? "Pause" : player.state == .preparing ? "Cancel" : "Play")
        .accessibilityValue(playbackStatus)
        .help(player.state == .preparing ? "Getting the audio ready" : player.state == .playing ? "Pause" : "Play")
    }

    private var playbackStatus: String {
        switch player.state {
        case .idle: "Stopped"
        case .preparing: "Preparing audio"
        case .playing: "Playing"
        case .paused: "Paused"
        }
    }

    private func waveform(progress: Double, duration: TimeInterval) -> some View {
        GeometryReader { geometry in
            let count = max(1, Int(geometry.size.width / 5))
            let width = geometry.size.width
            // Sideways only, and alongside the scroll view, so a vertical swipe still scrolls the note.
            let drag = DragGesture(minimumDistance: Self.dragStart)
                .updating($scrub) { value, scrub, _ in
                    #if os(iOS)
                    guard scrub != nil || abs(value.translation.width) > abs(value.translation.height) else { return }
                    #endif
                    scrub = Self.fraction(value.location.x, of: width)
                }
                .onEnded { value in
                    #if os(iOS)
                    // A mostly vertical swipe was the note scrolling.
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    #endif
                    seek(to: Self.fraction(value.location.x, of: width) * duration, of: duration)
                }
            WaveBars(bars: bars(count), played: Int((progress * Double(count)).rounded()))
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { seek(to: Self.fraction($0.x, of: width) * duration, of: duration) }
                .simultaneousGesture(drag)
                // Nothing to seek in until the length is known.
                .allowsHitTesting(duration > 0)
        }
        .frame(minWidth: 44)
        .frame(height: Self.target)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(Self.clock(progress * duration)) of \(Self.clock(duration))")
        .accessibilityAdjustableAction { direction in
            // A tenth of a short dictation, so one swipe doesn't jump to an end.
            let step = max(1, min(15, duration / 10))
            seek(to: player.position + (direction == .increment ? step : -step), of: duration)
        }
    }

    /// How far along the waveform `x` is, 0 to 1.
    private static func fraction(_ x: CGFloat, of width: CGFloat) -> Double { min(max(x / width, 0), 1) }

    /// Within the recording: past the end would start the next Play from 0:00.
    private func seek(to seconds: TimeInterval, of duration: TimeInterval) {
        guard duration > 0 else { return }
        player.seek(to: min(seconds, duration))
    }

    private var speedButton: some View {
        Button {
            let next = (Self.rates.firstIndex(of: rate) ?? 0) + 1
            rate = Self.rates[next % Self.rates.count]
            player.rate = Float(rate)
        } label: {
            Text(rate.formatted(.number.precision(.fractionLength(0...1))) + "×")
                .font(style.time)
                .foregroundStyle(VQ.Colors.ink)
                .frame(minWidth: Self.target, minHeight: Self.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Speed")
        .accessibilityValue("\(rate.formatted()) times")
        .help("Playback speed")
    }

    private func bars(_ count: Int) -> [WaveBar] {
        loudness?.bars(count) ?? Array(repeating: WaveBar(you: 0, call: nil), count: count)
    }

    /// "0:07", "12:40", "1:02:05", rounded down. Every recording length uses it,
    /// so a list, a meta line and the player never disagree by a second.
    public static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
