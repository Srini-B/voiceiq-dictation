import Foundation

/// A label belongs to a meeting, even when several meetings use the same name.
public struct VoiceReview: Sendable {
    public struct Source: Identifiable, Sendable {
        public let meeting: MeetingMeta
        public let speaker: String
        fileprivate let voice: SpeakerVoice
        public var id: String { meeting.id.uuid.uuidString + ":" + speaker }
        public var short: Bool { !voice.usable }
        private var typedName: String {
            meeting.speakerNames[speaker]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        public var typed: Bool { !typedName.isEmpty }
        public var name: String {
            let name = typedName
            if !name.isEmpty { return name }
            return meeting.screenNames?.speakers[speaker]?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
    }

    public let names: [String]
    public let known: [Source]
    public let other: [Source]
    public let unnamed: [Source]

    public init(store: MeetingStore) throws {
        var meetings: [(MeetingMeta, KnownVoices.Meeting)] = []
        let folders: [URL]
        do { folders = try FileManager.default.contentsOfDirectory(at: store.root, includingPropertiesForKeys: nil) }
        catch CocoaError.fileReadNoSuchFile { folders = [] }
        for folder in folders {
            try Task.checkCancellation()
            guard let meta = try? store.load(MeetingMeta.self, from: folder.appendingPathComponent("meta.json")),
                  folder.lastPathComponent.hasSuffix(meta.id.uuid.uuidString) else { continue }
            meetings.append((meta, .init(meta: meta, folder: folder)))
        }
        meetings.sort { $0.0.startedAt > $1.0.startedAt }
        let library = KnownVoices(newestFirst: meetings.map(\.1))
        names = library.people.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let learned = Set(names.map { $0.lowercased() })
        var known: [Source] = [], other: [Source] = [], unnamed: [Source] = []
        for (meta, meeting) in meetings {
            for (speaker, voice) in meeting.voices.sorted(by: { $0.key < $1.key }) where speaker != MeetingSpeaker.you && voice.isCurrent {
                let source = Source(meeting: meta, speaker: speaker, voice: voice)
                if source.name.isEmpty { unnamed.append(source) }
                else if voice.usable && learned.contains(source.name.lowercased()) { known.append(source) }
                else { other.append(source) }
            }
        }
        self.known = known.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        self.other = other
        self.unnamed = unnamed
    }
}

public extension MeetingStore {
    enum VoiceReviewError: Error { case sourceChanged }

    /// A redo can give the same speaker number to someone else while the picker is open.
    func renameVoice(_ source: VoiceReview.Source, to name: String) throws {
        let folder = try requiredFolder(source.meeting.id)
        let meta = try load(MeetingMeta.self, from: folder.appendingPathComponent("meta.json"))
        guard meta == source.meeting, SpeakerVoices.load(folder: folder)[source.speaker] == source.voice else {
            throw VoiceReviewError.sourceChanged
        }
        try renameSpeaker(id: meta.id, label: source.speaker, name: name)
    }

    func voiceSample(_ source: VoiceReview.Source) -> (url: URL, start: Double, end: Double)? {
        guard let folder = folder(for: source.meeting.id),
              SpeakerVoices.load(folder: folder)[source.speaker] == source.voice,
              let turns = try? loadStoredTranscript(id: source.meeting.id) else { return nil }
        var best: (start: Double, end: Double)?
        for turn in turns where turn.speaker == source.speaker {
            guard let start = turn.start, let end = turn.end, start >= 0, end > start else { continue }
            if let best, best.end - best.start >= end - start { continue }
            best = (start, min(end, start + 8))
            if end - start >= 8 { break }
        }
        guard let best, let url = PlaybackTracks(folder: folder).tracks(for: turns, in: folder)[source.speaker] else { return nil }
        return (url, best.start, best.end)
    }
}
