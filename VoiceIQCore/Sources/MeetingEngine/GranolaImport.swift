import CryptoKit
import Foundation

/// One meeting from Granola's account export (Settings › Profile › Generate
/// CSV), as the export gives it, or from a Markdown file of a meeting's
/// notes (`MarkdownMeetingImport`). Granola's export carries no audio,
/// duration, attendees, folders or speaker names; see docs/GRANOLA_IMPORT.md.
public struct GranolaMeeting: Equatable, Sendable {
    public var documentID: String
    public var title: String
    /// When the note was created in Granola, which is when the meeting started.
    public var createdAt: Date
    /// Granola's AI notes, in Markdown.
    public var summary: String
    /// What the user typed during the meeting.
    public var notes: String
    public var transcript: String
    public var workspace: String
    /// For a row with no `document_id`: the fingerprint VoiceiQ 0.8.0 used,
    /// with the title in it, so a meeting it imported is still found.
    public var legacyDocumentID: String?
    /// Whether the file had the summary and notes columns, and the
    /// transcript column. A part the file leaves out is not taken as
    /// emptied in Granola when the meeting is already here.
    public var hasNotesColumns = true
    public var hasTranscriptColumn = true
    /// The app it came from, shown as "Imported from Granola".
    public var source = GranolaImport.sourceName
    /// The people a Markdown file lists as attending.
    public var participants: [String] = []
    var restoredNotes: MeetingNotes?
    var restoredSegments: [TranscriptSegment]?

    var segments: [TranscriptSegment] {
        restoredSegments ?? GranolaImport.transcript(transcript, participants: participants)
    }

    /// The same for the same Granola note on every device and every import,
    /// so a repeat import or iCloud never makes a second copy.
    public var id: MeetingID { GranolaImport.meetingID(documentID: documentID) }
}

/// A row, a file, or a meeting that was left out, and why.
public struct GranolaSkip: Equatable, Sendable, Identifiable {
    public var id = UUID()
    /// "export.csv, row 12", or the meeting's date.
    public var place: String
    public var title: String?
    public var reason: String

    public init(place: String, title: String? = nil, reason: String) {
        self.place = place; self.title = title; self.reason = reason
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.place == rhs.place && lhs.title == rhs.title && lhs.reason == rhs.reason
    }
}

/// Everything read from one export file, before anything is saved.
public struct GranolaExport: Sendable {
    public var meetings: [GranolaMeeting]
    public var skipped: [GranolaSkip]
}

/// What an import would do, shown before it does it. Each list is oldest first.
public struct GranolaImportPlan: Sendable {
    public var new: [GranolaMeeting]
    /// Already in VoiceiQ, and changed in Granola since the last import in a
    /// part not changed in VoiceiQ since.
    public var updated: [GranolaMeeting]
    /// Already in VoiceiQ, from an earlier import here or on another device,
    /// with nothing to bring across.
    public var unchanged: [GranolaMeeting]
    public var skipped: [GranolaSkip]
    /// Some unchanged meetings, imported before 0.8.1, still need what this
    /// export holds saved as their baseline, so Granola's later changes can
    /// come across.
    public var recordsBaselines = false
    public var total: Int { new.count + updated.count + unchanged.count + skipped.count }
}

public struct GranolaImportReport: Sendable {
    public var imported: Int
    public var updated: Int
    public var unchanged: Int
    public var skipped: [GranolaSkip]
    /// Meetings that could not be written, with the error.
    public var failed: [GranolaSkip] = []
}

public enum GranolaImportError: Error, LocalizedError, Equatable {
    case unreadable(String)

    public var errorDescription: String? {
        switch self { case .unreadable(let reason): return reason }
    }
}

public enum GranolaImport {
    public static let sourceName = "Granola"
    /// The speaker of transcript lines Granola gives no label.
    public static let unlabeledSpeaker = "Transcript"
    /// Far above any real export (a year of daily meetings is tens of MB),
    /// low enough that a damaged size field cannot exhaust memory.
    static let maximumBytes = 512 * 1024 * 1024

    // MARK: - Reading

    public static func read(_ url: URL) throws -> GranolaExport { try read([url]) }

    /// Reads Granola's export (its ZIP or CSV files) and Markdown or text
    /// files of one meeting each, or a ZIP of those, all as one export.
    /// Throws only when nothing at all can be read; bad rows and files are skipped.
    public static func read(_ urls: [URL]) throws -> GranolaExport {
        // One budget for everything kept, ZIPs counted as they unpack.
        var files: [MarkdownMeetingImport.File] = [], total = 0
        for url in urls {
            let (data, modified) = try coordinatedRead(url)
            let kind = url.pathExtension.lowercased()
            if kind == "zip" {
                files += try unzip(data, total: &total)
            } else {
                total += data.count
                guard total <= maximumBytes else { throw GranolaImportError.unreadable("The files are larger than 512 MB.") }
                // Any other file is read as text; a binary one is skipped with its reason.
                files.append(MarkdownMeetingImport.File(name: url.lastPathComponent, data: data, modified: modified))
            }
        }
        return try export(files)
    }

    static func read(zip data: Data) throws -> GranolaExport {
        var total = 0
        return try export(unzip(data, total: &total))
    }

    /// A picked file's bytes and modification date. The read is coordinated,
    /// so a file in iCloud Drive not yet downloaded, or on another file
    /// provider, is fetched first instead of failing (Hex 37959a415, MIT).
    /// Call it off the main actor: the provider may take a while.
    private static func coordinatedRead(_ url: URL) throws -> (Data, Date?) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var result: Result<(Data, Date?), Error>?
        var coordination: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordination) { readable in
            // Not mapped: the bytes must stay valid after the coordinated read ends.
            result = Result {
                // Measured before reading, so a huge file is never loaded; checked again after.
                let values = try? readable.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let tooLarge = GranolaImportError.unreadable("\(url.lastPathComponent) is larger than 512 MB.")
                if let size = values?.fileSize, size > maximumBytes { throw tooLarge }
                let data = try Data(contentsOf: readable)
                guard data.count <= maximumBytes else { throw tooLarge }
                return (data, values?.contentModificationDate)
            }
        }
        do {
            if let coordination { throw coordination }
            guard let result else { throw CocoaError(.fileReadUnknown) }
            return try result.get()
        } catch let error as GranolaImportError {
            throw error
        } catch {
            throw GranolaImportError.unreadable("Couldn't open \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// The CSV, Markdown and WebVTT files in a ZIP. Text files there are
    /// left out: a ZIP's readme is no meeting. A text file chosen on its own is read.
    private static func unzip(_ data: Data, total: inout Int) throws -> [MarkdownMeetingImport.File] {
        let archive: ZipArchive
        do { archive = try ZipArchive(data: data) } catch {
            throw GranolaImportError.unreadable(describe(error))
        }
        let candidates = archive.entries.filter { entry in
            let parts = entry.path.split(separator: "/")
            let kind = (entry.path as NSString).pathExtension.lowercased()
            return !entry.isDirectory && !parts.contains("__MACOSX") && !(parts.last?.hasPrefix(".") ?? true)
                && (kind == "csv" || MarkdownMeetingImport.fileExtensions.subtracting(["txt", "text"]).contains(kind))
        }
        guard !candidates.isEmpty else {
            throw GranolaImportError.unreadable("This ZIP has no CSV or Markdown file in it. Choose the ZIP from Granola's export email.")
        }
        var files: [MarkdownMeetingImport.File] = []
        for entry in candidates {
            total += entry.size
            guard total <= maximumBytes else { throw GranolaImportError.unreadable("The export unpacks to more than 512 MB.") }
            do { files.append(MarkdownMeetingImport.File(name: entry.path, data: try archive.contents(of: entry), modified: nil)) } catch {
                throw GranolaImportError.unreadable(describe(error))
            }
        }
        return files
    }

    /// Granola's CSV files and Markdown files together. A meeting that is in
    /// both, or twice, is imported once.
    private static func export(_ files: [MarkdownMeetingImport.File]) throws -> GranolaExport {
        let csv = files.filter { ($0.name as NSString).pathExtension.lowercased() == "csv" }
        let text = files.filter { ($0.name as NSString).pathExtension.lowercased() != "csv" }
        var export = GranolaExport(meetings: [], skipped: [])
        if !csv.isEmpty {
            do { export = try csvExport(csv.map { ($0.name, $0.data) }) } catch {
                guard !text.isEmpty else { throw error }
                export.skipped.append(GranolaSkip(place: "CSV files", reason: error.localizedDescription))
            }
        }
        let markdown = MarkdownMeetingImport.export(text)
        if csv.isEmpty, markdown.meetings.isEmpty, text.count == 1, let skip = markdown.skipped.first {
            throw GranolaImportError.unreadable("\(skip.place) can't be imported: \(skip.reason.lowercased()).")
        }
        var seen = Set(export.meetings.map(\.id))
        for meeting in markdown.meetings {
            if seen.insert(meeting.id).inserted { export.meetings.append(meeting) } else {
                export.skipped.append(GranolaSkip(place: meeting.createdAt.formatted(date: .abbreviated, time: .omitted),
                                                  title: meeting.title, reason: "Appears earlier in the export"))
            }
        }
        export.skipped += markdown.skipped
        return export
    }

    private static func describe(_ error: Error) -> String {
        switch error as? ZipArchive.Failure {
        case .notAZip?: return "This isn't a ZIP file. Choose the ZIP from Granola's export email."
        case .unsupported(let what)?: return "This ZIP uses \(what), which VoiceiQ can't open. Unzip it and choose the CSV file inside."
        case .damaged(let what)?: return "This ZIP is damaged: \(what). Download the export again."
        case nil: return error.localizedDescription
        }
    }

    /// The meetings in every file that is a Granola notes CSV. A file with
    /// other columns is reported, not fatal, unless no file is usable.
    static func csvExport(_ files: [(String, Data)]) throws -> GranolaExport {
        var meetings: [GranolaMeeting] = [], skipped: [GranolaSkip] = [], seen = Set<String>(), usable = 0
        var lastProblem = "This file isn't a Granola notes export."
        for (name, data) in files {
            let file = (name as NSString).lastPathComponent
            guard let text = String(data: data, encoding: .utf8) else {
                lastProblem = "\(file) isn't UTF-8 text."
                skipped.append(GranolaSkip(place: file, reason: "Not UTF-8 text"))
                continue
            }
            let rows: [[String]]
            do { rows = try csvRows(text) } catch {
                lastProblem = "\(file) isn't valid CSV: \(error.localizedDescription)"
                skipped.append(GranolaSkip(place: file, reason: "Not valid CSV (\(error.localizedDescription))"))
                continue
            }
            guard let header = rows.first.map({ $0.map(column) }), let columns = Columns(header) else {
                lastProblem = "\(file) doesn't have Granola's columns (document_title, document_created, summary, notes, transcript)."
                skipped.append(GranolaSkip(place: file, reason: "Not a Granola notes file (unexpected columns)"))
                continue
            }
            usable += 1
            for (index, row) in rows.enumerated().dropFirst() {
                let place = "\(file), row \(index + 1)"
                switch columns.meeting(row) {
                case .failure(let reason):
                    skipped.append(GranolaSkip(place: place, title: columns.value("document_title", row), reason: reason.text))
                case .success(var meeting):
                    // Rows without an id created in the same millisecond, with
                    // different titles: the later one keeps 0.8.0's fingerprint.
                    if seen.contains(meeting.id.uuid.uuidString), let legacy = meeting.legacyDocumentID {
                        meeting.documentID = legacy
                        meeting.legacyDocumentID = nil
                    }
                    if let legacy = meeting.legacyDocumentID { seen.insert(meetingID(documentID: legacy).uuid.uuidString) }
                    guard seen.insert(meeting.id.uuid.uuidString).inserted else {
                        skipped.append(GranolaSkip(place: place, title: meeting.title, reason: "Appears earlier in the export"))
                        continue
                    }
                    meetings.append(meeting)
                }
            }
        }
        guard usable > 0 else { throw GranolaImportError.unreadable(lastProblem) }
        return GranolaExport(meetings: meetings, skipped: skipped)
    }

    /// "Document Title" and "document_title" are the same column.
    private static func column(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "_")
    }

    private struct Reason: Error { let text: String }

    private struct Columns {
        let index: [String: Int]
        let count: Int

        init?(_ header: [String]) {
            var index: [String: Int] = [:]
            for (position, name) in header.enumerated() where index[name] == nil { index[name] = position }
            // A title and a date make a meeting; without any content column it is some other CSV.
            guard index["document_title"] != nil, index["document_created"] != nil,
                  ["summary", "notes", "transcript"].contains(where: { index[$0] != nil }) else { return nil }
            self.index = index
            count = header.count
        }

        func value(_ name: String, _ row: [String]) -> String? {
            index[name].flatMap { $0 < row.count ? row[$0] : nil }.flatMap { $0.isEmpty ? nil : $0 }
        }

        func meeting(_ row: [String]) -> Result<GranolaMeeting, Reason> {
            guard row.count == count else {
                return .failure(Reason(text: "Has \(row.count) columns instead of \(count)"))
            }
            let text = { (name: String) in value(name, row)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            guard let created = value("document_created", row), let date = GranolaImport.date(created) else {
                return .failure(Reason(text: "No readable date (\(value("document_created", row) ?? "empty"))"))
            }
            let title = text("document_title").isEmpty ? "Untitled meeting" : text("document_title")
            let hasID = !text("document_id").isEmpty
            // Without an id, the creation time to the millisecond: the export
            // has no length or attendees, and a title can change in Granola.
            var meeting = GranolaMeeting(
                documentID: hasID ? text("document_id") : "created:\(Int64((date.timeIntervalSince1970 * 1000).rounded()))",
                title: title, createdAt: date, summary: text("summary"), notes: text("notes"),
                transcript: text("transcript"), workspace: text("workspace_name"),
                legacyDocumentID: hasID ? nil : "\(title)|\(created)",
                hasNotesColumns: index["summary"] != nil && index["notes"] != nil,
                hasTranscriptColumn: index["transcript"] != nil)
            guard !meeting.summary.isEmpty || !meeting.notes.isEmpty || !meeting.transcript.isEmpty else {
                return .failure(Reason(text: "No notes, summary or transcript"))
            }
            if meeting.workspace == "VoiceiQ", value("user_email", row) == nil {
                meeting.source = "VoiceiQ"
                var original = meeting
                original.title = GranolaCSV.unescape(value("document_title", row) ?? title)
                original.summary = GranolaCSV.unescape(value("summary", row) ?? "")
                original.notes = GranolaCSV.unescape(value("notes", row) ?? "")
                original.transcript = GranolaCSV.unescape(value("transcript", row) ?? "")
                GranolaCSV.restore(&original)
                if original.restoredSegments != nil { meeting = original }
            }
            return .success(meeting)
        }
    }

    static func date(_ text: String) -> Date? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: text) { return date }
        // Without a zone Granola's times are UTC, like the ones with a Z.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    struct CSVError: Error, LocalizedError {
        let errorDescription: String?
    }

    /// RFC 4180: quoted fields hold commas, quotes ("") and line breaks; rows
    /// end in LF or CRLF; a leading byte-order mark is dropped.
    static func csvRows(_ text: String) throws -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, afterQuote = false, fieldStarted = false
        var scalars = text.unicodeScalars[...]
        if scalars.first == "\u{FEFF}" { scalars = scalars.dropFirst() }
        var iterator = scalars.makeIterator()
        var pending: Unicode.Scalar? = iterator.next()
        func endRow() {
            row.append(field)
            if row != [""] { rows.append(row) }
            row = []; field = ""; fieldStarted = false; afterQuote = false
        }
        while let scalar = pending {
            pending = iterator.next()
            if quoted {
                if scalar == "\"" {
                    if pending == "\"" { field.unicodeScalars.append("\""); pending = iterator.next() } else { quoted = false; afterQuote = true }
                } else {
                    field.unicodeScalars.append(scalar)
                }
                continue
            }
            switch scalar {
            case "\"":
                guard !fieldStarted else { throw CSVError(errorDescription: "a quote in the middle of a field, row \(rows.count + 1)") }
                quoted = true; fieldStarted = true
            case ",":
                row.append(field); field = ""; fieldStarted = false; afterQuote = false
            case "\r":
                if pending == "\n" { pending = iterator.next() }
                endRow()
            case "\n":
                endRow()
            default:
                guard !afterQuote else { throw CSVError(errorDescription: "text after a closing quote, row \(rows.count + 1)") }
                field.unicodeScalars.append(scalar); fieldStarted = true
            }
        }
        guard !quoted else { throw CSVError(errorDescription: "a quoted field never ends") }
        if fieldStarted || !row.isEmpty || !field.isEmpty { endRow() }
        return rows
    }

    // MARK: - Mapping

    /// Granola's document id is a UUID, used as the meeting's own. Anything
    /// else is hashed into a UUID, so the same note always maps to the same meeting.
    static func meetingID(documentID: String) -> MeetingID {
        if let uuid = UUID(uuidString: documentID) { return MeetingID(uuid: uuid) }
        var bytes = Array(SHA256.hash(data: Data("granola:\(documentID)".utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x50   // version 5 (name-based)
        bytes[8] = bytes[8] & 0x3F | 0x80   // RFC 4122 variant
        let uuid = bytes.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) }
        return MeetingID(uuid: UUID(uuid: uuid))
    }

    /// Local midnight to the second: a file that gave the day without a time.
    public static func isDayOnly(_ date: Date) -> Bool {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        return parts.hour == 0 && parts.minute == 0 && parts.second == 0 && (parts.nanosecond ?? 0) < 1_000_000
    }

    /// "Nov 17, 2026 at 10:00 AM", or "Nov 17, 2026" for a day without a time.
    static func place(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: isDayOnly(date) ? .omitted : .shortened)
    }

    static func meta(_ meeting: GranolaMeeting) -> MeetingMeta {
        var meta = MeetingMeta(id: meeting.id, startedAt: meeting.createdAt, status: .done, title: meeting.title)
        meta.importedFrom = meeting.source
        meta.importBaseline = baseline(meeting)
        return meta
    }

    // MARK: - Importing

    /// Sorts the export against what is already here, without saving anything.
    public static func plan(_ export: GranolaExport, store: MeetingStore) -> GranolaImportPlan {
        let here = store.meetingFolders()
        let deleted = store.deletedImports
        var plan = GranolaImportPlan(new: [], updated: [], unchanged: [], skipped: export.skipped)
        let localCopies = export.meetings.contains { $0.source == "VoiceiQ" } ? Set(here.keys.map(GranolaCSV.copyID)) : []
        for var meeting in export.meetings.sorted(by: { $0.createdAt < $1.createdAt }) {
            if meeting.source == "VoiceiQ", localCopies.contains(meeting.id), here[meeting.id] == nil {
                plan.skipped.append(GranolaSkip(place: place(meeting.createdAt), title: meeting.title,
                                                reason: "The original meeting is already in VoiceiQ"))
                continue
            }
            if here[meeting.id] == nil, let legacy = meeting.legacyDocumentID {
                let old = meetingID(documentID: legacy)
                if here[old] != nil || deleted.contains(old.uuid.uuidString) { meeting.documentID = legacy }
            }
            if let folder = here[meeting.id] {
                let refresh = refresh(meeting, folder: folder, store: store)
                if refresh?.replacesContent == true {
                    plan.updated.append(meeting)
                } else {
                    plan.unchanged.append(meeting)
                    if let refresh, refresh.meta != refresh.old { plan.recordsBaselines = true }
                }
            } else if deleted.contains(meeting.id.uuid.uuidString) {
                plan.skipped.append(GranolaSkip(place: place(meeting.createdAt),
                                                title: meeting.title, reason: "You deleted it in VoiceiQ"))
            } else {
                plan.new.append(meeting)
            }
        }
        return plan
    }

    /// Saves each new meeting as a finished one, so it shows in Meetings, goes
    /// to iCloud and is readable by coding agents like any other, and brings
    /// Granola's changes to the ones already here. Runs on the main actor with
    /// every other meeting edit, yielding between meetings.
    @MainActor
    public static func run(_ plan: GranolaImportPlan, store: MeetingStore,
                           progress: (Int) -> Void = { _ in }) async -> GranolaImportReport {
        var report = GranolaImportReport(imported: 0, updated: 0, unchanged: 0, skipped: plan.skipped)
        let work = plan.new.count + plan.updated.count
        let here = store.meetingFolders()
        var deleted = store.deletedImports
        // Unchanged meetings are read again only to save a missing baseline.
        let unchanged = plan.recordsBaselines ? plan.unchanged : []
        report.unchanged = plan.unchanged.count - unchanged.count
        for (index, meeting) in (plan.new + plan.updated + unchanged).enumerated() {
            if index % 10 == 0 { progress(min(index, work)); await Task.yield() }
            let place = place(meeting.createdAt)
            // Deleted since the preview: never brought back.
            guard !deleted.contains(meeting.id.uuid.uuidString) else {
                report.skipped.append(GranolaSkip(place: place, title: meeting.title, reason: "You deleted it in VoiceiQ"))
                continue
            }
            // A new one is looked for again: iCloud may have brought it
            // meanwhile from another device's import.
            if let folder = here[meeting.id] ?? store.folder(for: meeting.id) {
                guard let refresh = refresh(meeting, folder: folder, store: store) else { report.unchanged += 1; continue }
                do {
                    if let notes = refresh.notes {
                        if let notes { try store.save(notes: notes, id: meeting.id) } else { try store.removeNotes(id: meeting.id) }
                    }
                    if let transcript = refresh.transcript { try store.save(transcript: transcript, id: meeting.id) }
                    // Last, so an update cut short is found and finished next time.
                    if refresh.meta != refresh.old { try store.save(meta: refresh.meta) }
                    if refresh.replacesContent { report.updated += 1 } else { report.unchanged += 1 }
                } catch {
                    report.failed.append(GranolaSkip(place: place, title: meeting.title,
                                                     reason: "Couldn't update: \(error.localizedDescription)"))
                }
                continue
            }
            // Gone since the preview some other way, as when iCloud signed out: only new ones are made.
            guard index < plan.new.count else { report.unchanged += 1; continue }
            // Read again before each one: a deletion may have arrived from iCloud meanwhile.
            deleted = store.deletedImports
            guard !deleted.contains(meeting.id.uuid.uuidString) else {
                report.skipped.append(GranolaSkip(place: place, title: meeting.title, reason: "You deleted it in VoiceiQ"))
                continue
            }
            do {
                // Each save queues an upload, which reads the files when it
                // goes, so the meeting goes up whole after the last one.
                _ = try store.create(meta: meta(meeting))
                let segments = meeting.segments
                if !segments.isEmpty { try store.save(transcript: segments, id: meeting.id) }
                if let notes = notes(meeting) { try store.save(notes: notes, id: meeting.id) }
                report.imported += 1
            } catch {
                // Half written would read as imported next time; take it out.
                if let folder = store.folder(for: meeting.id) { try? FileManager.default.removeItem(at: folder) }
                report.failed.append(GranolaSkip(place: place, title: meeting.title,
                                                 reason: "Couldn't save: \(error.localizedDescription)"))
            }
        }
        progress(work)
        return report
    }

    /// What importing a meeting that is already here writes: Granola's title
    /// and notes, and its transcript, each only where it changed in Granola
    /// and not in VoiceiQ since the last import. The user's title, folders,
    /// speaker names and chat are never touched.
    struct Refresh {
        var old: MeetingMeta
        var meta: MeetingMeta
        /// Set to replace the notes; `.some(nil)` when Granola has none now.
        var notes: MeetingNotes??
        /// Set to replace the transcript, empty when Granola has none now.
        var transcript: [TranscriptSegment]?
        var replacesContent: Bool { notes != nil || transcript != nil }
    }

    static func refresh(_ meeting: GranolaMeeting, folder: URL, store: MeetingStore) -> Refresh? {
        let file = { folder.appendingPathComponent($0) }
        guard let old = try? store.load(MeetingMeta.self, from: file("meta.json")) else { return nil }
        // A text export must never replace the original recording's timed turns or import baseline.
        let upgrade = meeting.source == "VoiceiQ" && old.importedFrom == sourceName && old.importBaseline != nil
        if meeting.source == "VoiceiQ", old.importedFrom != meeting.source, !upgrade { return nil }
        let notes = notes(meeting), transcript = meeting.segments
        let theirs = baseline(meeting)
        let stored = try? store.load(MeetingNotes.self, from: file("notes.json"))
        let here = ImportBaseline(
            notes: digest(TitledNotes(title: old.title, notes: stored)),
            transcript: transcriptDigest((try? store.load([TranscriptSegment].self, from: file("transcript.json"))) ?? [],
                                         names: old.speakerNames))
        // Before 0.8.1 no baseline was kept: a part that differs may be the
        // user's edit, so it stays.
        let last = old.importBaseline
        var refresh = Refresh(old: old, meta: old)
        if upgrade { refresh.meta.importedFrom = meeting.source }
        // A part the file leaves out keeps the baseline it had.
        refresh.meta.importBaseline = ImportBaseline(
            notes: meeting.hasNotesColumns ? theirs.notes : last?.notes ?? theirs.notes,
            transcript: meeting.hasTranscriptColumn ? theirs.transcript : last?.transcript ?? theirs.transcript)
        // Granola's version, removals included, so the new baseline always
        // describes a part that is either Granola's or the user's.
        // Granola's new notes under the old title: an update cut short after
        // its first write (meta.json goes last), finished now.
        let cutShort = digest(TitledNotes(title: old.title, notes: notes))
        if meeting.hasNotesColumns, here.notes != theirs.notes, here.notes == last?.notes || here.notes == cutShort {
            var replacement = notes
            // Attendees another file of the meeting brought stay when this one lists none.
            if replacement?.participants == nil { replacement?.participants = stored?.participants }
            refresh.notes = .some(replacement)
            refresh.meta.title = meeting.title
        } else if !meeting.participants.isEmpty, var kept = stored, kept.participants != meeting.participants,
                  // A notes file's list replaces one not changed here; a file without
                  // notes (a transcript file) only fills an empty list, as importing both together does.
                  (meeting.hasNotesColumns && here.notes == last?.notes) || kept.participants?.isEmpty ?? true {
            // The file's attendees join the notes here, which stay otherwise as they are.
            kept.participants = meeting.participants
            refresh.notes = .some(kept)
        } else if !meeting.participants.isEmpty, stored == nil, here.notes == last?.notes, let notes {
            // No notes yet: the attendees alone, as a first import of this file writes them.
            refresh.notes = .some(notes)
            // Under the title kept here, as the next import reads it.
            refresh.meta.importBaseline?.notes = cutShort
        }
        if meeting.hasTranscriptColumn, here.transcript != theirs.transcript, here.transcript == last?.transcript {
            refresh.transcript = transcript
        }
        return refresh
    }

    /// Other speakers named here count as a change to the transcript: the
    /// import numbers them by first appearance, so a newer transcript could
    /// put a name on someone else. "you" is always the note's owner.
    private static func transcriptDigest(_ transcript: [TranscriptSegment], names: [String: String]) -> String {
        let names = names.filter { $0.key != MeetingSpeaker.you && !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        // Ids saved for repeated turns (as Redo notes does) are not an edit; changed words are.
        let transcript = transcript.map { segment in var segment = segment; segment.savedID = nil; return segment }
        return names.isEmpty ? digest(transcript) : digest(NamedTranscript(transcript: transcript, names: names))
    }

    private struct NamedTranscript: Encodable {
        var transcript: [TranscriptSegment]
        var names: [String: String]
    }

    /// The notes as their digest sees them. Participants are left out: they
    /// can come from another file of the meeting, and imports before
    /// Markdown notes had none, so those digests stay the same.
    private struct TitledNotes: Encodable {
        var title: String?
        var notes: MeetingNotes?

        init(title: String?, notes: MeetingNotes?) {
            self.title = title
            self.notes = notes
            self.notes?.participants = nil
        }
    }

    /// The parts as this import writes them.
    static func baseline(_ meeting: GranolaMeeting) -> ImportBaseline {
        ImportBaseline(notes: digest(TitledNotes(title: meeting.title, notes: notes(meeting))),
                       transcript: digest(meeting.segments))
    }

    private static func digest<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(value)) ?? Data()
        return SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

public extension Notification.Name {
    /// Posted after `MeetingStore.deletedImports` changes, with `object` =
    /// "sync" when `MeetingFolderSync` made the change.
    static let gtDeletedImportsDidChange = Notification.Name("io.blue.voiceiq.deleted-imports-changed")
}

extension MeetingStore {
    /// The ids (UUID strings) of imported meetings deleted on any of the
    /// user's devices, kept for good (unlike the sync queue's
    /// `pendingDeletes`), so importing the same export again does not bring
    /// them back. `MeetingFolderSync` keeps it the same on every device.
    var deletedImports: Set<String> {
        get {
            (try? Data(contentsOf: deletedImportsURL)).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
        }
        set { saveDeletedImports(newValue) }
    }

    /// Granola removed what the notes came from.
    func removeNotes(id: MeetingID) throws {
        let url = try requiredFolder(id).appendingPathComponent("notes.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
        Self.notifyChanged(id)
    }

    func saveDeletedImports(_ ids: Set<String>, fromSync: Bool = false) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(ids), (try? data.write(to: deletedImportsURL, options: .atomic)) != nil else { return }
        NotificationCenter.default.post(name: .gtDeletedImportsDidChange, object: fromSync ? "sync" : nil)
    }

    /// Every meeting's folder, from one listing.
    func meetingFolders() -> [MeetingID: URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var folders: [MeetingID: URL] = [:]
        for url in urls {
            if let uuid = UUID(uuidString: String(url.lastPathComponent.suffix(36))) { folders[MeetingID(uuid: uuid)] = url }
        }
        return folders
    }

    /// Beside the meeting folders; `list()` skips it, having no meta.json.
    private var deletedImportsURL: URL { root.appendingPathComponent("deleted-imports.json") }
}
