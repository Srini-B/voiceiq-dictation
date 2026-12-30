import Accelerate
import Foundation
import VoiceIQSpeech

/// One transcript speaker's voice in one meeting: the speaker model's
/// unit-length mean embedding, and how long they talked.
public struct SpeakerVoice: Codable, Equatable, Sendable {
    public var embedding: [Float]
    public var seconds: Double
    /// Preserve a missing tag on decode so old meetings keep their iCloud digest.
    public let modelVersion: String?
    public init(embedding: [Float], seconds: Double) {
        self.embedding = embedding; self.seconds = seconds
        self.modelVersion = VoiceEmbeddingModel.current
    }
    var isCurrent: Bool { (modelVersion ?? VoiceEmbeddingModel.original) == VoiceEmbeddingModel.current }
    var usable: Bool { isCurrent && seconds >= SpeakerVoices.minimumSeconds }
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
        for voice in voices where voice.isCurrent {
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
    /// changes who said what. A missing or failing model leaves no voices;
    /// when only the mic's run fails, the owner's voice saved before stays.
    /// True for a room: a recording with no call, whose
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
                // No far-side turn: no far-side voice to keep, so the model doesn't run.
                let far = spans.filter { $0.speaker != MeetingSpeaker.you }
                if !far.isEmpty, !MeetingTranscriber.farSideFailed(folder: folder),
                   let heard = try await speakerModel(model, cache: MeetingTranscriber.farSpeakersCacheName, folder: folder,
                                                      duration: audio.system.duration, samples: audio.system.samples) {
                    voices = perSpeaker(far, heard: heard)
                }
            } else if let room = try await speakerModel(model, cache: roomCacheName, folder: folder,
                                                        duration: audio.duration, samples: audio.samples) {
                voices = perSpeaker(spans, heard: room)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.meeting.error("speaker voices not kept: \(String(describing: error), privacy: .public)")
            // Voices saved before belong to an earlier transcript's speaker
            // IDs (a fresh redo numbers them anew), so none are kept.
            save([:], folder: folder)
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
                             requireCurrentVoices: Bool = false,
                             samples: (ClosedRange<Double>) throws -> [Int16]) async throws -> LocalMeetingResult? {
        let cache = folder.appendingPathComponent(name)
        func reusable(_ result: LocalMeetingResult) -> Bool {
            !requireCurrentVoices || (!result.segments.isEmpty && result.voices?.contains(where: \.isCurrent) == true)
        }
        if let cached = (try? Data(contentsOf: cache)).flatMap({ try? JSONDecoder().decode(LocalMeetingResult.self, from: $0) }) {
            if reusable(cached) { return cached }
            try? FileManager.default.removeItem(at: cache)
        }
        guard let model else { return nil }
        let track = folder.appendingPathComponent("speaker-model-mix.caf")
        defer { try? FileManager.default.removeItem(at: track) }
        try FarSideSpeakers.writeMix(duration: duration, samples: samples, to: track)
        let heard = try await model(track)
        if let heard, reusable(heard) { try? JSONEncoder().encode(heard).write(to: cache, options: .atomic) }
        return heard
    }

    /// The voice of the largest slot, for a track one person speaks on (the owner's mic on a call).
    static func dominant(_ heard: LocalMeetingResult) -> [Float]? {
        guard let voices = heard.voices else { return nil }
        var talk: [Int: Double] = [:]
        for segment in heard.segments { talk[segment.speaker, default: 0] += segment.end - segment.start }
        let largest = voices.max { (talk[$0.speaker] ?? 0) < (talk[$1.speaker] ?? 0) }
        return largest?.isCurrent == true ? largest?.embedding : nil
    }

    static func unit(_ vector: [Float]) -> [Float]? {
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard norm.isFinite, norm > 0 else { return nil }
        return vector.map { $0 / norm }
    }

    /// Cosine distance between two unit-length voices.
    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 2 }
        // Even the runner-up can affect learning up to 0.2 + 0.3 or
        // 0.3 + 0.2. Keep scalar rounding for that entire range (ties too).
        // For 256 unit-vector terms, two Float summations differ by less
        // than 0.0001. Leave extra room and screen only WeSpeaker prints.
        if a.count == 256 {
            let estimate = 1 - vDSP.dot(a, b)
            if estimate > 0.501 { return estimate }
        }
        return 1 - zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }

    public static func load(folder: URL) -> [String: SpeakerVoice] {
        (try? Data(contentsOf: folder.appendingPathComponent(fileName)))
            .flatMap { try? JSONDecoder().decode([String: SpeakerVoice].self, from: $0) } ?? [:]
    }

    /// Voices cleared from a meeting that had some stay as an empty file, so
    /// sync sends the clearing (`SyncedMeeting.voices` empty, not nil).
    static func save(_ voices: [String: SpeakerVoice], folder: URL) {
        let url = folder.appendingPathComponent(fileName)
        guard !voices.isEmpty || FileManager.default.fileExists(atPath: url.path) else { return }
        try? JSONEncoder().encode(voices).write(to: url, options: .atomic)
    }

    /// A recording with no call, whose speakers are all on the mic: the
    /// speaker model ran over the whole recording (`keep`), even once the
    /// owner was found among them.
    public static func isRoom(folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(roomCacheName).path)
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
        for (id, voice) in voices where id != MeetingSpeaker.you && !named.contains(id) && voice.usable {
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

    /// `fresh` names for a redone meeting, still holding each voice name of
    /// `earlier` the user typed a different name over: that correction puts
    /// the voice on probation (`KnownVoices`), and a redo must not forget it.
    public static func keepingCorrections(_ fresh: ScreenNames?, earlier: ScreenNames?, typed: [String: String]) -> ScreenNames? {
        let corrected = (earlier?.speakers ?? [:]).filter { speaker, match in
            let name = typed[speaker]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return match.isByVoice && !name.isEmpty && name.lowercased() != match.name.lowercased()
        }
        guard !corrected.isEmpty else { return fresh }
        var out = fresh ?? ScreenNames(seen: [], speakers: [:])
        out.speakers.merge(corrected) { _, correction in correction }
        return out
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
        let ranked = voices.filter { $0.key != MeetingSpeaker.you && $0.value.usable }
            .map { ($0.key, distance(known, $0.value.embedding)) }
            .sorted { $0.1 < $1.1 }
        guard let best = ranked.first, best.1 <= sameVoice else { return nil }
        if ranked.count > 1, ranked[1].1 - best.1 < margin { return nil }
        return best.0
    }
}

/// The voices this device knows, read from its meetings each time, oldest
/// first, so they learn as the meetings did. Nothing is kept apart from the
/// meetings: renaming a speaker, clearing a name or deleting the meeting
/// changes what is known.
///
/// After Transcripted (r3dbars/transcripted): a person starts from a name
/// the user typed, or from the call window or calendar in their first
/// meeting (a clue); after that, their voice learns from every rock-solid
/// match, typed or not, and freezes whenever anything is unsure.
/// - A typed name keeps that meeting's voice as a print (up to 8 per person,
///   newest first) and moves the person's average 15 % toward it.
/// - A clue names a voice nobody known sounds like: a new person. A clue
///   for a known person only counts as a match, below.
/// - Any other speaker whose voice is rock-solid one person's (`weight`)
///   moves that person's average 15 % or 5 % toward it. A voice that is the
///   owner's (leaked into the call), close to two people, or not close
///   enough moves nothing.
/// - A voice name the user typed over with another name puts that person on
///   probation: they name nobody and learn nothing until the user names them
///   in a later meeting.
/// Matching takes the nearest of the average and the prints, so a headset
/// and a laptop mic both match.
public struct KnownVoices: Sendable {
    public struct Person: Equatable, Sendable {
        public var name: String
        /// The voice learned so far.
        public var average: [Float]
        /// Voices the user named, newest first.
        public var prints: [[Float]]
        func distance(to embedding: [Float]) -> Float {
            prints.reduce(SpeakerVoices.distance(average, embedding)) { best, print in
                min(best, SpeakerVoices.distance(print, embedding))
            }
        }
    }

    /// One meeting as the voices learn from it.
    struct Meeting {
        var voices: [String: SpeakerVoice]
        /// Speaker id → a name the user typed.
        var typed: [String: String]
        /// Speaker id → a name from the call window or the calendar.
        var clues: [String: String]
        /// Speaker id → a name given by voice (`SpeakerVoices.named`).
        var byVoice: [String: String]
    }

    /// Prints kept per person, and owner prints averaged: the newest win.
    static let printsPerPerson = 8
    /// How far a rock-solid match moves a person's average: 15 % for a
    /// strong one, 5 % for a weaker one. Anything less moves nothing.
    /// MEASURED 2026-12-08: see docs/MEETINGS.md, Names from voices.
    static let strongVoice: Float = 0.2, strongGap: Float = 0.3
    static let solidVoice: Float = 0.3, solidGap: Float = 0.2

    public var people: [Person]
    /// The mean of the owner's voice on their latest calls.
    public var owner: [Float]?

    /// From `store`'s meetings, leaving out `excluding` (the meeting being
    /// named, whose voices are not yet anyone's).
    public init(store: MeetingStore, excluding: MeetingID? = nil) {
        var meetings: [Meeting] = []
        for (meta, folder) in store.listWithFolders() where meta.id != excluding {
            meetings.append(Meeting(meta: meta, folder: folder))
        }
        self.init(newestFirst: meetings)
    }

    init(newestFirst meetings: [Meeting]) {
        let mine = meetings.compactMap { $0.voices[MeetingSpeaker.you] }.filter(\.usable)
            .prefix(Self.printsPerPerson).map(\.embedding)
        owner = mine.first.flatMap { first in SpeakerVoices.unit(mine.dropFirst().reduce(first) { zip($0, $1).map { $0 + $1 } }) }
        // A local, so the closures below don't capture self before `people` is set.
        let ownerVoice = owner
        var people: [String: Person] = [:], order: [String] = [], probation = Set<String>()
        func nudge(_ key: String, toward voice: [Float], by weight: Float) {
            let moved = zip(people[key]!.average, voice).map { $0 * (1 - weight) + $1 * weight }
            if let unit = SpeakerVoices.unit(moved) { people[key]!.average = unit }
        }
        func clean(_ names: [String: String]) -> [String: String] {
            names.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.value.isEmpty }
        }
        for meeting in meetings.reversed() {
            let typed = clean(meeting.typed), clues = clean(meeting.clues), byVoice = clean(meeting.byVoice)
            // A voice name typed over: on probation now, and not lifted by this meeting.
            let probatedNow = Set(byVoice.compactMap { speaker, guess in
                typed[speaker].flatMap { $0.lowercased() != guess.lowercased() ? guess.lowercased() : nil }
            })
            probation.formUnion(probatedNow)
            // Matches are judged against the voices as they were before this
            // meeting, so one speaker here can't change how another is read.
            let before = people, known = order.filter { !probation.contains($0) }
            func ranked(_ voice: [Float]) -> [(key: String, distance: Float)] {
                known.map { ($0, before[$0]!.distance(to: voice)) }.sorted { $0.distance < $1.distance }
            }
            let heard = meeting.voices.sorted { $0.key < $1.key }.filter { speaker, voice in
                speaker != MeetingSpeaker.you && voice.usable
                    && ownerVoice.map { SpeakerVoices.distance($0, voice.embedding) > SpeakerVoices.sameVoice } ?? true
            }
            // Each person learns from one speaker per meeting: the typed one first.
            var claimed = Set<String>()
            for (speaker, voice) in heard {
                guard let name = typed[speaker] else { continue }
                let key = name.lowercased()
                // One speaker per person per meeting, even when two were typed with one name.
                guard claimed.insert(key).inserted else { continue }
                // Corrected in this very meeting: on probation, so it learns nothing here.
                if probatedNow.contains(key) { continue }
                let lifted = probation.remove(key) != nil
                guard people[key] != nil else {
                    people[key] = Person(name: name, average: voice.embedding, prints: [voice.embedding])
                    order.append(key)
                    continue
                }
                let guessed = people[key]!.prints.isEmpty && SpeakerVoices.distance(people[key]!.average, voice.embedding) > SpeakerVoices.sameVoice
                // Back from probation, or learned only from a clue the user's
                // name now contradicts: start again from this voice.
                if lifted || guessed {
                    people[key]!.average = voice.embedding
                    people[key]!.prints = [voice.embedding]
                } else {
                    nudge(key, toward: voice.embedding, by: 0.15)
                    people[key]!.prints = Array(([voice.embedding] + people[key]!.prints).prefix(Self.printsPerPerson))
                }
                people[key]!.name = name
            }
            var candidates: [(key: String, distance: Float, weight: Float, voice: [Float])] = []
            for (speaker, voice) in heard where typed[speaker] == nil {
                let near = ranked(voice.embedding)
                if let clue = clues[speaker] {
                    let key = clue.lowercased()
                    if people[key] == nil, !probation.contains(key), (near.first?.distance ?? 2) > SpeakerVoices.sameVoice {
                        people[key] = Person(name: clue, average: voice.embedding, prints: [])
                        order.append(key)
                        claimed.insert(key)
                        continue
                    }
                }
                guard let best = near.first,
                      let weight = Self.weight(best: best.distance, runnerUp: near.dropFirst().first?.distance ?? 2) else { continue }
                // A clue or a voice name for someone else: unsure, so nothing moves.
                if let other = clues[speaker] ?? byVoice[speaker], other.lowercased() != best.key { continue }
                candidates.append((best.key, best.distance, weight, voice.embedding))
            }
            for candidate in candidates.sorted(by: { $0.distance < $1.distance }) where claimed.insert(candidate.key).inserted {
                nudge(candidate.key, toward: candidate.voice, by: candidate.weight)
            }
        }
        self.people = order.filter { !probation.contains($0) }.compactMap { people[$0] }
    }

    /// How far a match moves the person's average, or nil to leave it.
    static func weight(best: Float, runnerUp: Float) -> Float? {
        if best <= strongVoice, runnerUp - best >= strongGap { return 0.15 }
        if best <= solidVoice, runnerUp - best >= solidGap { return 0.05 }
        return nil
    }
}

extension KnownVoices.Meeting {
    init(meta: MeetingMeta, folder: URL) {
        let guesses = meta.screenNames?.speakers ?? [:]
        self.init(voices: SpeakerVoices.load(folder: folder), typed: meta.speakerNames,
                  clues: guesses.filter { !$0.value.isByVoice }.mapValues(\.name),
                  byVoice: guesses.filter { $0.value.isByVoice }.mapValues(\.name))
    }
}
