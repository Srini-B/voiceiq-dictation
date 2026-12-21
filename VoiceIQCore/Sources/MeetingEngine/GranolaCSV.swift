import Foundation

struct GranolaCSV: Sendable {
    let data: Data
    let count: Int

    // CloudKit keys saves and deletions by meeting UUID, including on older readers.
    static func copyID(_ id: MeetingID) -> MeetingID {
        GranolaImport.meetingID(documentID: "voiceiq-export:\(id.uuid.uuidString)")
    }

    static func export(_ store: MeetingStore) throws -> GranolaCSV {
        var data = Data("document_id,user_email,document_title,workspace_name,document_created,summary,notes,transcript\r\n".utf8)
        let date = ISO8601DateFormatter()
        date.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var count = 0
        for (meta, folder) in try store.exportFolders() {
            func read<T: Decodable>(_ type: T.Type, _ name: String) throws -> T? {
                do { return try store.load(type, from: folder.appendingPathComponent(name)) }
                catch CocoaError.fileReadNoSuchFile { return nil }
            }
            let notes = try read(MeetingNotes.self, "notes.json")
            let segments = try read([TranscriptSegment].self, "transcript.json") ?? []
            let title = meta.displayTitle(notes: notes) ?? "Untitled meeting"
            var people = notes?.participants ?? []
            for name in meta.calendarEvent?.attendees ?? [] where !people.contains(name) { people.append(name) }
            let summary = markdown(notes, participants: people)
            let typed = (notes?.notes ?? []).map { "• " + indent($0) }.joined(separator: "\n")
            let suggestions = meta.suggestions(notes)
            let transcript = segments.map { segment in
                let name = MeetingSpeaker.displayName(segment.speaker, names: meta.speakerNames, suggested: suggestions)
                let label = name.replacingOccurrences(of: ": ", with: ":\u{200B} ")
                return indent("\(label): \(segment.text)")
            }.joined(separator: "\n")
            // A single empty row makes Muesli reject the whole file.
            let empty = [summary, typed, transcript].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let fields = [copyID(meta.id).uuid.uuidString.lowercased(), "", title, "VoiceiQ", date.string(from: meta.startedAt),
                          empty ? "No notes or transcript yet." : summary, typed, transcript]
            let row = fields.map { field in
                // CSV quoting alone doesn't stop a spreadsheet from evaluating a formula.
                let prefix = needsEscape(field) ? "'" : ""
                return "\"" + prefix + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
            data.append(contentsOf: (row + "\r\n").utf8)
            count += 1
        }
        guard count > 0 else { throw GranolaImportError.unreadable("There are no meetings to export.") }
        return GranolaCSV(data: data, count: count)
    }

    private static func needsEscape(_ text: String) -> Bool {
        text.unicodeScalars.first.map { "'=+-@\t\r\n".unicodeScalars.contains($0) } ?? false
    }

    static func unescape(_ text: String) -> String {
        guard text.first == "'" else { return text }
        let rest = String(text.dropFirst())
        return needsEscape(rest) ? rest : text
    }

    // Continuations stay with their item even when they look like headings or speaker labels.
    private static func indent(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: "\n\t")
    }

    private static func markdown(_ notes: MeetingNotes?, participants: [String]) -> String {
        var blocks: [String] = []
        func list(_ heading: String, _ items: [String]) {
            guard !items.isEmpty else { return }
            blocks.append(([heading] + items.map { "- " + indent($0) }).joined(separator: "\n"))
        }
        if let notes {
            if !notes.summary.isEmpty { blocks.append("## Summary\n" + indent(notes.summary)) }
            for section in notes.sections ?? [] { list("### " + indent(section.title), section.items) }
            list("## Decisions", notes.decisions)
            if !notes.actions.isEmpty {
                var lines = ["## Action items"]
                for action in notes.actions {
                    lines.append("- [ ] " + indent(action.text))
                    if let owner = action.owner { lines.append("  - Owner: " + indent(owner)) }
                    if let deadline = action.deadline { lines.append("  - Due: " + indent(deadline)) }
                }
                blocks.append(lines.joined(separator: "\n"))
            }
        }
        list("## Participants", participants)
        return blocks.joined(separator: "\n\n")
    }

    /// Only recognize our own layout. Ordinary Granola exports use the general Markdown parser.
    static func restore(_ meeting: inout GranolaMeeting) {
        func lines(_ text: String) -> [String] {
            text.components(separatedBy: "\n").reduce(into: [String]()) { result, line in
                if line.hasPrefix("\t"), !result.isEmpty { result[result.count - 1] += "\n" + line.dropFirst() }
                else { result.append(line) }
            }
        }
        let typed = meeting.notes.isEmpty ? [] : lines(meeting.notes)
        guard typed.allSatisfy({ $0.hasPrefix("• ") }) else { return }
        var notes = MeetingNotes(title: meeting.title, summary: "", decisions: [], actions: [],
                                 notes: typed.map { String($0.dropFirst(2)) })
        var sections: [NoteSection] = []
        // A blank line before a tab continues the summary. Only a heading starts a new block.
        let separator = #/\n\n(?=##)/#.matchingSemantics(.unicodeScalar)
        for block in meeting.summary.split(separator: separator) {
            if block.hasPrefix("## Summary\n") {
                notes.summary = String(block.dropFirst("## Summary\n".count)).replacingOccurrences(of: "\n\t", with: "\n")
                continue
            }
            let parts = lines(String(block))
            guard let heading = parts.first else { return }
            let body = parts.dropFirst()
            if heading == "## Action items" {
                for line in body {
                    if line.hasPrefix("- [ ] ") { notes.actions.append(ActionItem(text: String(line.dropFirst(6)))) }
                    else if let last = notes.actions.indices.last, line.hasPrefix("  - Owner: ") { notes.actions[last].owner = String(line.dropFirst(11)) }
                    else if let last = notes.actions.indices.last, line.hasPrefix("  - Due: ") { notes.actions[last].deadline = String(line.dropFirst(9)) }
                    else { return }
                }
                continue
            }
            guard body.allSatisfy({ $0.hasPrefix("- ") }) else { return }
            let items = body.map { String($0.dropFirst(2)) }
            if heading == "## Participants" { notes.participants = items }
            else if heading == "## Decisions" { notes.decisions = items }
            else if heading.hasPrefix("### ") { sections.append(NoteSection(title: String(heading.dropFirst(4)), items: items)) }
            else if !heading.isEmpty && heading != "No notes or transcript yet." { return }
        }
        notes.sections = sections.isEmpty ? nil : sections
        guard meeting.summary == "No notes or transcript yet." || markdown(notes, participants: notes.participants ?? []) == meeting.summary else { return }
        var segments: [TranscriptSegment] = []
        if !meeting.transcript.isEmpty {
            for line in lines(meeting.transcript) {
                guard let colon = line.range(of: ": ") else { return }
                let name = String(line[..<colon.lowerBound]).replacingOccurrences(of: ":\u{200B} ", with: ": ")
                segments.append(TranscriptSegment(speaker: name == "You" ? MeetingSpeaker.you : name,
                                                  text: String(line[colon.upperBound...]), chunkIndex: 0))
            }
        }
        meeting.restoredSegments = segments
        meeting.participants = notes.participants ?? []
        if meeting.summary != "No notes or transcript yet.", !meeting.summary.isEmpty || !meeting.notes.isEmpty {
            meeting.restoredNotes = notes
        }
    }
}
