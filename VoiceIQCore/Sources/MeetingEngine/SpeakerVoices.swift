import Foundation
import VoiceIQSpeech

/// One transcript speaker's voice in one meeting: the speaker model's
/// unit-length mean embedding, and how long they talked.
public struct SpeakerVoice: Codable, Equatable, Sendable {
    public var embedding: [Float]
    public var seconds: Double
    public init(embedding: [Float], seconds: Double) { self.embedding = embedding; self.seconds = seconds }
}

/// Voices heard in a meeting, and the names of voices heard in earlier ones.
///
/// Names from the call window depend on the call app; a voice does not. Once
/// the user names a speaker, a later meeting in any app, or in a room, names
/// the speaker whose voice is close to that one (`KnownVoices`). The owner's
/// own voice comes from every call, where the mic is theirs alone, and finds
/// them in a room recording.
public enum SpeakerVoices {
    /// Saved in the meeting's folder, and synced with the meeting (`SyncedMeeting.voices`).
    static let fileName = "speaker-voices.json"

    /// A stretch of the transcript said by one speaker: a word, or a whole
    /// turn when the transcription model gives no word times. Any
    /// transcript with times will do; nothing here depends on which model
    /// heard it.
    public struct Span: Sendable {
        public var speaker: String
        public var start: Double
        public var end: Double
        public init(speaker: String, start: Double, end: Double) { self.speaker = speaker; self.start = start; self.end = end }
    }

    /// Each speaker-model slot goes to the transcript speaker whose spans
    /// overlap its stretches longest; a speaker's voice is the
    /// chunk-weighted mean of its slots' voices. A speaker with no slot gets
    /// no voice.
    public static func perSpeaker(_ spans: [Span], heard: LocalMeetingResult) -> [String: SpeakerVoice] {
        guard let voices = heard.voices, !voices.isEmpty else { return [:] }
        var votes: [Int: [String: Double]] = [:]
        for span in spans {
            for segment in heard.segments {
                let overlap = min(span.end, segment.end) - max(span.start, segment.start)
                if overlap > 0 { votes[segment.speaker, default: [:]][span.speaker, default: 0] += overlap }
            }
        }
        var sums: [String: (sum: [Float], chunks: Int)] = [:]
        for voice in voices {
            guard let owner = votes[voice.speaker]?.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key else { continue }
            var entry = sums[owner] ?? ([Float](repeating: 0, count: voice.embedding.count), 0)
            for index in entry.sum.indices where index < voice.embedding.count {
                entry.sum[index] += voice.embedding[index] * Float(voice.chunks)
            }
            entry.chunks += voice.chunks
            sums[owner] = entry
        }
        var talk: [String: Double] = [:]
        for span in spans { talk[span.speaker, default: 0] += max(0, span.end - span.start) }
        var out: [String: SpeakerVoice] = [:]
        for (id, entry) in sums {
            if let embedding = unit(entry.sum) { out[id] = SpeakerVoice(embedding: embedding, seconds: talk[id] ?? 0) }
        }
        return out
    }

    /// Each speaker's voice in a finished transcript, from any transcription
    /// model, saved beside the audio for naming: the far side's from the
    /// speaker model's run over the far track (the one that split it, when it
    /// ran), the owner's from a run over the mic when it heard only them and
    /// they spoke long enough to name, and a room's speakers from a run over
    /// the whole recording. Turns without times give no voice. Nothing here
    /// changes who said what. A missing model leaves no voices; one that
    /// fails leaves the voices saved before (the owner's alone, when only
    /// the mic's run fails). True for a room: a recording with no call, whose
    /// owner only their voice can find (`findingOwner`).
    @discardableResult
    public static func keep(_ transcript: [TranscriptSegment], folder: URL,
                            model: MeetingTranscriber.FarSideDiarizer?) async throws -> Bool {
        var voices: [String: SpeakerVoice] = [:]
        let spans = transcript.compactMap { segment -> Span? in
            guard let start = segment.start else { return nil }
            return Span(speaker: segment.speaker, start: start, end: max(start, segment.end ?? start))
        }
        let audio: CallAudio
        do {
            audio = try MeetingTranscriber.callAudio(folder: folder)
            if audio.isOnline {
                if !MeetingTranscriber.farSideFailed(folder: folder),
                   let far = try await speakerModel(model, cache: MeetingTranscriber.farSpeakersCacheName, folder: folder,
                                                    duration: audio.system.duration, samples: audio.system.samples) {
                    voices = perSpeaker(spans.filter { $0.speaker != MeetingSpeaker.you }, heard: far)
                }
            } else if let room = try await speakerModel(model, cache: roomCacheName, folder: folder,
                                                        duration: audio.duration, samples: audio.samples) {
                voices = perSpeaker(spans, heard: room)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.meeting.error("speaker voices not kept: \(String(describing: error), privacy: .public)")
            return false
        }
        let talk = spans.filter { $0.speaker == MeetingSpeaker.you }.reduce(0) { $0 + $1.end - $1.start }
        if audio.isOnline, audio.micIsEchoFree, talk >= minimumSeconds {
            do {
                if let mic = try await speakerModel(model, cache: micCacheName, folder: folder,
                                                    duration: audio.mic.duration, samples: audio.mic.samples),
                   let owner = dominant(mic) {
                    voices[MeetingSpeaker.you] = SpeakerVoice(embedding: owner, seconds: talk)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                Log.meeting.error("owner's voice not kept: \(String(describing: error), privacy: .public)")
                voices[MeetingSpeaker.you] = load(folder: folder)[MeetingSpeaker.you]
            }
        }
        save(voices, folder: folder)
        return !audio.isOnline
    }

    /// Cached beside the audio; a fresh redo removes them with the transcription.
    static let micCacheName = "transcribe-mic-speakers-v2.json"
    static let roomCacheName = "transcribe-room-speakers-v2.json"

    /// The speaker model over one track, cached beside the audio under
    /// `cache`. Nil without a model.
    static func speakerModel(_ model: MeetingTranscriber.FarSideDiarizer?, cache name: String, folder: URL, duration: Double,
                             samples: (ClosedRange<Double>) throws -> [Int16]) async throws -> LocalMeetingResult? {
        let cache = folder.appendingPathComponent(name)
        if let cached = (try? Data(contentsOf: cache)).flatMap({ try? JSONDecoder().decode(LocalMeetingResult.self, from: $0) }) {
            return cached
        }
        guard let model else { return nil }
        let track = folder.appendingPathComponent("speaker-model-mix.caf")
        defer { try? FileManager.default.removeItem(at: track) }
        try FarSideSpeakers.writeMix(duration: duration, samples: samples, to: track)
        let heard = try await model(track)
        if let heard { try? JSONEncoder().encode(heard).write(to: cache, options: .atomic) }
        return heard
    }

    /// The voice of the largest slot, for a track one person speaks on (the owner's mic on a call).
    static func dominant(_ heard: LocalMeetingResult) -> [Float]? {
        guard let voices = heard.voices else { return nil }
        var talk: [Int: Double] = [:]
        for segment in heard.segments { talk[segment.speaker, default: 0] += segment.end - segment.start }
        return voices.max { (talk[$0.speaker] ?? 0) < (talk[$1.speaker] ?? 0) }?.embedding
    }

    static func unit(_ vector: [Float]) -> [Float]? {
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard norm.isFinite, norm > 0 else { return nil }
        return vector.map { $0 / norm }
    }

    /// Cosine distance between two unit-length voices.
    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 2 }
        return 1 - zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }

    public static func load(folder: URL) -> [String: SpeakerVoice] {
        (try? Data(contentsOf: folder.appendingPathComponent(fileName)))
            .flatMap { try? JSONDecoder().decode([String: SpeakerVoice].self, from: $0) } ?? [:]
    }

    static func save(_ voices: [String: SpeakerVoice], folder: URL) {
        let url = folder.appendingPathComponent(fileName)
        guard !voices.isEmpty else { try? FileManager.default.removeItem(at: url); return }
        try? JSONEncoder().encode(voices).write(to: url, options: .atomic)
    }

    /// A voice this close to a known one, and clearly closer to it than to
    /// any other known name, is that person. MEASURED 2026-12-08 with the
    /// speaker model's clusters of AMI ES2004a-d (the same four people in
    /// four meetings, each as a call's far side and as a room) and IS1009a
    /// and TS3003a (eight other people): one person's voices in different
    /// meetings were 0.03 to 0.42 apart (median 0.10), two people's at least
    /// 0.58. Naming each meeting's speakers from every other meeting's at
    /// these settings gave 86 right names, 0 wrong and 4 left unnamed.
    static let sameVoice: Float = 0.3
    static let margin: Float = 0.1
    /// A speaker heard for less than this has too little voice to name.
    static let minimumSeconds = 5.0

    /// Names for speakers nothing else named, from known voices. A voice
    /// whose closest known name is already on a speaker (typed, or read off
    /// the screen) gets none, and each name goes to the one closest voice.
    public static func named(_ screen: ScreenNames?, voices: [String: SpeakerVoice], known: [KnownVoices.Person],
                             typed: [String: String]) -> ScreenNames? {
        let typed = typed.filter { !$0.value.isEmpty }
        let named = Set(screen?.speakers.keys.map { $0 } ?? []).union(typed.keys)
        let taken = Set(((screen?.speakers.values.map(\.name) ?? []) + typed.values).map { $0.lowercased() })
        var pairs: [(id: String, name: String, distance: Float)] = []
        for (id, voice) in voices where id != MeetingSpeaker.you && !named.contains(id) && voice.seconds >= minimumSeconds {
            let ranked = known.map { ($0.name, $0.distance(to: voice.embedding)) }.sorted { $0.1 < $1.1 }
            guard let best = ranked.first, best.1 <= sameVoice, !taken.contains(best.0.lowercased()) else { continue }
            if ranked.count > 1, ranked[1].1 - best.1 < margin { continue }
            pairs.append((id, best.0, best.1))
        }
        var out = screen ?? ScreenNames(seen: [], speakers: [:])
        var given = Set<String>()
        for pair in pairs.sorted(by: { $0.distance < $1.distance }) where out.speakers[pair.id] == nil && given.insert(pair.name.lowercased()).inserted {
            out.speakers[pair.id] = .init(name: pair.name, seen: 0, of: 0,
                                          reason: "Sounds like \(pair.name) from an earlier meeting", byVoice: true)
        }
        return given.isEmpty ? screen : out
    }

    /// In a room recording (`keep` returned true), the speaker whose voice is
    /// the owner's becomes "you", and the others keep their IDs, so names
    /// already typed for them on a retried meeting stay on the right person.
    /// That speaker's saved voice is dropped: the owner's known voice comes
    /// from call mics alone, so a wrong match here never teaches it.
    public static func findingOwner(_ transcript: [TranscriptSegment], folder: URL, known: KnownVoices) -> [TranscriptSegment] {
        guard !transcript.contains(where: { $0.speaker == MeetingSpeaker.you }) else { return transcript }
        var voices = load(folder: folder)
        guard let owner = owner(voices, known: known.owner) else { return transcript }
        voices[owner] = nil
        save(voices, folder: folder)
        Log.meeting.info("owner found by voice in a recording with no call")
        return transcript.map { segment in
            var segment = segment
            if segment.speaker == owner { segment.speaker = MeetingSpeaker.you }
            return segment
        }
    }

    /// The speaker whose voice is the owner's, in a recording with no call to
    /// say so (a room, or a call whose mic also heard the room).
    static func owner(_ voices: [String: SpeakerVoice], known: [Float]?) -> String? {
        guard let known else { return nil }
        let ranked = voices.filter { $0.key != MeetingSpeaker.you && $0.value.seconds >= minimumSeconds }
            .map { ($0.key, distance(known, $0.value.embedding)) }
            .sorted { $0.1 < $1.1 }
        guard let best = ranked.first, best.1 <= sameVoice else { return nil }
        if ranked.count > 1, ranked[1].1 - best.1 < margin { return nil }
        return best.0
    }
}

/// The voices this device knows, read from its meetings each time: every
/// speaker the user named (`MeetingMeta.speakerNames`, on either device)
/// whose meeting has that speaker's voice, and the owner's own voice from
/// every call. Nothing is kept apart from the meetings, so renaming a
/// speaker, clearing a name or deleting the meeting changes what is known.
///
/// Prints change only when the user names someone, never from a match, so a
/// wrong guess can't drift a voice toward someone else (Transcripted nudges
/// one averaged print after strong matches instead). A person whose voice
/// name the user typed over with another name is on probation: their voice
/// names nobody until the user names them again in a later meeting.
public struct KnownVoices: Sendable {
    public struct Person: Equatable, Sendable {
        public var name: String
        /// One voice per meeting the person was named in, newest first, so a
        /// headset and a room mic both match.
        public var prints: [[Float]]
        func distance(to embedding: [Float]) -> Float {
            prints.map { SpeakerVoices.distance($0, embedding) }.min() ?? 2
        }
    }

    /// Prints kept per person, and owner prints averaged: the newest win.
    static let printsPerPerson = 8

    public var people: [Person]
    /// The mean of the owner's voice on their latest calls.
    public var owner: [Float]?

    /// From `store`'s meetings, newest first, leaving out `excluding` (the
    /// meeting being named, whose voices are not yet anyone's).
    public init(store: MeetingStore, excluding: MeetingID? = nil) {
        var people: [String: Person] = [:], order: [String] = [], owner: [[Float]] = []
        // Names the user typed in meetings newer than the one being read, and
        // names whose voice guess was corrected with none of those after it.
        var namedSince = Set<String>(), probation = Set<String>()
        for meta in store.list() where meta.id != excluding {
            let typed = meta.speakerNames.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            for (speaker, guess) in meta.screenNames?.speakers ?? [:] where guess.byVoice == true {
                let key = guess.name.lowercased()
                if let name = typed[speaker], !name.isEmpty, name != key, !namedSince.contains(key) { probation.insert(key) }
            }
            namedSince.formUnion(typed.values.filter { !$0.isEmpty })
            guard let folder = store.folder(for: meta.id) else { continue }
            let voices = SpeakerVoices.load(folder: folder)
            guard !voices.isEmpty else { continue }
            if let mine = voices[MeetingSpeaker.you], mine.seconds >= SpeakerVoices.minimumSeconds,
               owner.count < Self.printsPerPerson {
                owner.append(mine.embedding)
            }
            for (speaker, name) in meta.speakerNames where speaker != MeetingSpeaker.you {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, let voice = voices[speaker], voice.seconds >= SpeakerVoices.minimumSeconds else { continue }
                let key = name.lowercased()
                if people[key] == nil { people[key] = Person(name: name, prints: []); order.append(key) }
                if people[key]!.prints.count < Self.printsPerPerson { people[key]!.prints.append(voice.embedding) }
            }
        }
        self.people = order.filter { !probation.contains($0) }.compactMap { people[$0] }
        self.owner = owner.first.flatMap { first in SpeakerVoices.unit(owner.dropFirst().reduce(first) { zip($0, $1).map { $0 + $1 } }) }
    }
}
