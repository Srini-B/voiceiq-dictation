import AVFoundation
import Foundation

public extension Notification.Name {
    /// Posted after a meeting's files are written or its folder is deleted,
    /// with `object` = "sync" when `MeetingSync` made the change and
    /// `userInfo[MeetingStore.idKey]` = the meeting's id.
    static let gtMeetingsDidChange = Notification.Name("io.blue.voiceiq.meetings-changed")
    /// An AssemblyAI key was saved (`KeychainStore.saveAPIKey`).
    static let apiKeySaved = Notification.Name("io.blue.voiceiq.api-key-saved")
}

public final class MeetingStore: @unchecked Sendable {
    public let root: URL
    private let encoder: JSONEncoder = { let value = JSONEncoder(); value.outputFormatting = [.prettyPrinted, .sortedKeys]; return value }()
    private let decoder = JSONDecoder()

    private let contents: @Sendable (URL) throws -> [URL]

    public convenience init(root: URL = FileLayout.meetingsRoot) {
        self.init(root: root) { try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }
    }
    init(root: URL, contents: @escaping @Sendable (URL) throws -> [URL]) {
        self.root = root
        self.contents = contents
    }
    public func folder(for id: MeetingID) -> URL? {
        try? contents(root).first { $0.lastPathComponent.hasSuffix(id.uuid.uuidString) }
    }
    public func create(meta: MeetingMeta) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let date = meta.startedAt.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let folder = root.appendingPathComponent("\(date)-\(meta.id.uuid.uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try encoder.encode(meta).write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
        Self.notifyChanged(meta.id)
        return folder
    }
    public func list() -> [MeetingMeta] {
        listWithFolders().map(\.meta)
    }
    /// Unlike the browser, an export must not silently omit an unreadable meeting.
    func exportFolders() throws -> [(meta: MeetingMeta, folder: URL)] {
        let urls: [URL]
        do { urls = try contents(root) } catch CocoaError.fileReadNoSuchFile { return [] }
        return try urls.compactMap { folder -> (meta: MeetingMeta, folder: URL)? in
            guard UUID(uuidString: String(folder.lastPathComponent.suffix(36))) != nil else { return nil }
            return (try load(MeetingMeta.self, from: folder.appendingPathComponent("meta.json")), folder)
        }.sorted { $0.meta.startedAt > $1.meta.startedAt }
    }
    func listWithFolders() -> [(meta: MeetingMeta, folder: URL)] {
        let urls = (try? contents(root)) ?? []
        return urls.compactMap { folder -> (meta: MeetingMeta, folder: URL)? in
            guard let meta = try? load(MeetingMeta.self, from: folder.appendingPathComponent("meta.json")) else { return nil }
            return (meta, folder)
        }.sorted { $0.meta.startedAt > $1.meta.startedAt }
    }
    public func loadTranscript(id: MeetingID) throws -> [TranscriptSegment] { TranscriptSegment.distinctIDs(try loadStoredTranscript(id: id)) }
    /// As on disk, for sync: `loadTranscript`'s ids for repeated turns are not saved until an edit.
    func loadStoredTranscript(id: MeetingID) throws -> [TranscriptSegment] { try load([TranscriptSegment].self, from: requiredFolder(id).appendingPathComponent("transcript.json")) }
    public func loadNotes(id: MeetingID) throws -> MeetingNotes { try load(MeetingNotes.self, from: requiredFolder(id).appendingPathComponent("notes.json")) }
    /// Every meeting's notes in one pass over the folder, which `loadNotes` lists
    /// again for each meeting. Stops early, with what it has, once its task is cancelled.
    public func allNotes() -> [MeetingID: MeetingNotes] {
        let urls = (try? contents(root)) ?? []
        var notes: [MeetingID: MeetingNotes] = [:]
        for url in urls {
            if Task.isCancelled { break }
            guard let uuid = UUID(uuidString: String(url.lastPathComponent.suffix(36))),
                  let note = try? load(MeetingNotes.self, from: url.appendingPathComponent("notes.json")) else { continue }
            notes[MeetingID(uuid: uuid)] = note
        }
        return notes
    }
    public func save(meta: MeetingMeta) throws { try save(meta, id: meta.id, name: "meta.json") }
    public func save(transcript: [TranscriptSegment], id: MeetingID) throws { try save(transcript, id: id, name: "transcript.json") }
    public func save(notes: MeetingNotes, id: MeetingID) throws { try save(notes, id: id, name: "notes.json") }
    /// Questions asked about the meeting and their answers; empty before the first.
    /// A chat.json that no longer decodes is moved aside to chat-unreadable-<time>.json,
    /// so the next answer starts a new chat instead of overwriting the old one.
    /// Read-only callers pass `setAsideUnreadable: false` to leave it in place.
    public func loadChat(id: MeetingID, setAsideUnreadable: Bool = true) -> [MeetingChatTurn] {
        guard let folder = try? requiredFolder(id) else { return [] }
        let url = folder.appendingPathComponent("chat.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        if let turns = try? load([MeetingChatTurn].self, from: url) { return turns }
        guard setAsideUnreadable else { return [] }
        let aside = folder.appendingPathComponent("chat-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return []
    }
    public func save(chat: [MeetingChatTurn], id: MeetingID) throws { try save(chat, id: id, name: "chat.json") }
    /// Every delete is sent to iCloud too. Whether a meeting is there cannot
    /// be told from its folder: a first upload may be on its way while a redo
    /// has the meeting unfinished again. Deleting a record that never went up
    /// fails with `unknownItem`, which sync takes as done.
    public func delete(id: MeetingID) throws {
        let folder = try requiredFolder(id)
        if (try? load(MeetingMeta.self, from: folder.appendingPathComponent("meta.json")))?.importedFrom != nil {
            deletedImports.insert(id.uuid.uuidString)
        }
        try FileManager.default.removeItem(at: folder)
        pendingDeletes.insert(id.uuid.uuidString)
        Self.notifyChanged(id, deletedFromCloud: true)
    }
    public func renameSpeaker(id: MeetingID, label: String, name: String) throws {
        var meta = try load(MeetingMeta.self, from: requiredFolder(id).appendingPathComponent("meta.json"))
        meta.speakerNames[label] = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try save(meta: meta)
    }
    /// Empty puts back the title from the notes.
    public func renameMeeting(id: MeetingID, title: String) throws {
        var meta = try load(MeetingMeta.self, from: requiredFolder(id).appendingPathComponent("meta.json"))
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        meta.userTitle = title.isEmpty ? nil : title
        try save(meta: meta)
    }
    /// New words for one turn; its speaker, times and id stay, and so does
    /// every other turn. The notes are not written again. Nothing happens
    /// when the turn is gone, as after a sync replaced the transcript.
    public func editTranscriptSegment(_ segmentID: TranscriptSegment.ID, text: String, meeting id: MeetingID) throws {
        _ = try replaceSegment(segmentID, expected: nil, text: text.trimmingCharacters(in: .whitespacesAndNewlines), meeting: id)
    }

    /// A word fix or its undo must not overwrite a newer edit to the same line.
    public func replaceSegment(_ segmentID: TranscriptSegment.ID, expected: TranscriptSegment?, text: String, meeting id: MeetingID) throws -> TranscriptSegment? {
        var transcript = try loadTranscript(id: id)
        guard let index = transcript.firstIndex(where: { $0.id == segmentID }),
              expected == nil || transcript[index] == expected else { return nil }
        transcript[index].savedID = segmentID
        transcript[index].text = text
        try save(transcript: transcript, id: id)
        return transcript[index]
    }
    /// Removes one turn and leaves every other one as it was. A speaker's
    /// last turn takes their voice and name with it.
    public func deleteTranscriptSegment(_ segmentID: TranscriptSegment.ID, meeting id: MeetingID) throws {
        var transcript = try loadTranscript(id: id)
        guard let index = transcript.firstIndex(where: { $0.id == segmentID }) else { return }
        let speaker = transcript.remove(at: index).speaker
        try save(transcript: transcript, id: id)
        // Their last turn: the meeting forgets their voice and name, so a
        // voice no turn shows can't name anyone later (`KnownVoices`).
        guard !transcript.contains(where: { $0.speaker == speaker }) else { return }
        let folder = try requiredFolder(id)
        var voices = SpeakerVoices.load(folder: folder)
        if voices.removeValue(forKey: speaker) != nil { SpeakerVoices.save(voices, folder: folder) }
        var meta = try load(MeetingMeta.self, from: folder.appendingPathComponent("meta.json"))
        meta.speakerNames[speaker] = nil
        meta.screenNames?.speakers[speaker] = nil
        try save(meta: meta)
    }
    /// Name-like text read off the screen while recording; see `ScreenNameSampler`.
    public func save(screenSamples: [ScreenNameSample], id: MeetingID) throws { try save(screenSamples, id: id, name: "screen-names.json") }
    public func loadScreenSamples(id: MeetingID) -> [ScreenNameSample]? {
        try? load([ScreenNameSample].self, from: requiredFolder(id).appendingPathComponent("screen-names.json"))
    }

    /// Give Retry metadata first claim on the remaining space. Even if that
    /// write fails, launch recovery can use any samples that fit.
    func saveForRetry(_ meta: MeetingMeta, reason: String, samples: [ScreenNameSample]?) throws {
        defer { if let samples { try? save(screenSamples: samples, id: meta.id) } }
        var interrupted = meta
        interrupted.status = .failed(reason)
        interrupted.failedStep = .transcript
        try save(meta: interrupted)
    }

    public struct ExportParts: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let notes = ExportParts(rawValue: 1), transcript = ExportParts(rawValue: 2)
        public static let both: ExportParts = [.notes, .transcript]
    }

    /// The meeting as one Markdown document: the notes, the transcript, or the notes above the transcript.
    /// With a range, the transcript holds only the turns that overlap it and its heading names the range.
    public func markdown(id: MeetingID, parts: ExportParts, range: TranscriptRange? = nil) throws -> String {
        let folder = try requiredFolder(id), meta = try load(MeetingMeta.self, from: folder.appendingPathComponent("meta.json"))
        let notes = try? loadNotes(id: id)
        var lines = ["# \(meta.displayTitle(notes: notes) ?? "Meeting")", "", meta.startedAt.formatted(date: .long, time: meta.timeText == nil ? .omitted : .shortened),
                     meta.importedFrom.map { "Imported from \($0)" } ?? Duration.seconds(meta.durationSeconds.rounded())
                         .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))]
        if parts.contains(.notes), let notes {
            lines += ["", "## Summary", notes.summary]
            for section in notes.sections ?? [] { append(section.title, section.items, to: &lines) }
            append("Decisions", notes.decisions, to: &lines)
            if !notes.actions.isEmpty { lines += ["", "## Action items"] + notes.actions.map { item in
                var suffix = [item.owner, item.deadline].compactMap { $0 }.joined(separator: " · ")
                if !suffix.isEmpty { suffix = " (\(suffix))" }; return "- [ ] \(item.text)\(suffix)"
            }}
            append("Notes", notes.notes, to: &lines)
        }
        if parts.contains(.transcript) {
            let transcript = ((try? loadTranscript(id: id)) ?? []).filter { range?.includes($0) ?? true }
            lines += ["", range.map { "## Transcript (\($0.label))" } ?? "## Transcript", ""] + transcript.map { segment in
                let time = segment.start.map { "[\(MeetingNotesPrompt.clock($0))] " } ?? ""
                return "\(time)**\(meta.displayName(segment.speaker, notes: notes)):** \(segment.text)\n"
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }
    func requiredFolder(_ id: MeetingID) throws -> URL {
        guard let folder = folder(for: id) else { throw CocoaError(.fileNoSuchFile) }; return folder
    }
    func load<T: Decodable>(_ type: T.Type, from url: URL) throws -> T { try decoder.decode(type, from: Data(contentsOf: url)) }
    func save<T: Encodable>(_ value: T, id: MeetingID, name: String, fromSync: Bool = false) throws {
        try encoder.encode(value).write(to: requiredFolder(id).appendingPathComponent(name), options: .atomic)
        Self.notifyChanged(id, fromSync: fromSync)
    }

    /// The longer saved track's length, from the files' headers.
    func trackLength(id: MeetingID) -> Double? {
        guard let folder = folder(for: id) else { return nil }
        return ["mic.caf", "system.caf"].compactMap { name in
            (try? AVAudioFile(forReading: folder.appendingPathComponent(name))).map { Double($0.length) / $0.fileFormat.sampleRate }
        }.max()
    }

    /// Finished meetings that builds before 0.8.0 recovered with a length of
    /// 0 ("0 s") and that have tracks to measure.
    func unmeasuredDoneMeetings() -> [MeetingID] {
        list().filter { $0.status == .done && $0.durationSeconds == 0 && $0.importedFrom == nil && (trackLength(id: $0.id) ?? 0) > 0 }.map(\.id)
    }

    /// Gives each of `unmeasuredDoneMeetings` its tracks' length. The repair
    /// uploads like any edit here, so `MeetingSync` runs it only after it has
    /// read those meetings' iCloud copies.
    func measureDoneMeetings() {
        for var meta in list() where meta.status == .done && meta.durationSeconds == 0 && meta.importedFrom == nil {
            guard let length = trackLength(id: meta.id), length > 0 else { continue }
            meta.durationSeconds = length
            if meta.endedAt == nil || meta.endedAt == meta.startedAt { meta.endedAt = meta.startedAt.addingTimeInterval(length) }
            try? save(meta: meta)
        }
    }

    public static let idKey = "meetingID"
    /// In `userInfo`: true when the deleted meeting may be in iCloud. Every local delete
    /// posts it, and the iPhone note page closes on it.
    public static let deletedFromCloudKey = "deletedFromCloud"

    static func notifyChanged(_ id: MeetingID, fromSync: Bool = false, deletedFromCloud: Bool = false) {
        NotificationCenter.default.post(name: .gtMeetingsDidChange, object: fromSync ? "sync" : nil,
                                        userInfo: [idKey: id.uuid.uuidString, deletedFromCloudKey: deletedFromCloud])
    }
    private func append(_ title: String, _ items: [String], to lines: inout [String]) { if !items.isEmpty { lines += ["", "## \(title)"] + items.map { "- \($0)" } } }
}
