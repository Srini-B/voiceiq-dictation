import Foundation

/// A meeting's notes and transcript saved as Markdown or text by another
/// app: Granola's Markdown, Otter's and Fireflies' text exports, Zoom's and
/// Google Meet's summaries and transcripts (WebVTT too), VoiceiQ's own
/// Export, or notes written by hand. One file is one meeting. It becomes a
/// `GranolaMeeting`, so it is planned, imported and imported again exactly
/// as a row of Granola's export (docs/GRANOLA_IMPORT.md, Markdown notes).
enum MarkdownMeetingImport {
    static let fileExtensions: Set<String> = ["md", "markdown", "mdown", "txt", "text", "vtt"]

    struct File {
        var name: String
        var data: Data
        var modified: Date?
    }

    struct Problem: Error { let text: String }

    /// A meeting from each file. A file with only the notes and another
    /// with only the transcript of the same meeting make one meeting.
    static func export(_ files: [File], now: Date = Date()) -> GranolaExport {
        var meetings: [GranolaMeeting] = [], skipped: [GranolaSkip] = []
        for file in files {
            let name = (file.name as NSString).lastPathComponent
            guard let text = decode(file.data) else {
                skipped.append(GranolaSkip(place: name, reason: "Not a text file")); continue
            }
            switch meeting(text, file: name, modified: file.modified, now: now) {
            case .failure(let problem):
                skipped.append(GranolaSkip(place: name, reason: problem.text))
            case .success(let meeting):
                guard let index = meetings.firstIndex(where: { $0.id == meeting.id }) else { meetings.append(meeting); continue }
                if meetings[index].transcript.isEmpty, meeting.summary.isEmpty {
                    meetings[index].transcript = meeting.transcript
                    meetings[index].hasTranscriptColumn = true
                } else if meetings[index].summary.isEmpty, meeting.transcript.isEmpty {
                    meetings[index].summary = meeting.summary
                    meetings[index].hasNotesColumns = true
                } else {
                    skipped.append(GranolaSkip(place: name, title: meeting.title, reason: "Appears earlier in the export"))
                    continue
                }
                if meetings[index].source == "Markdown" { meetings[index].source = meeting.source }
                if meetings[index].participants.isEmpty { meetings[index].participants = meeting.participants }
            }
        }
        return GranolaExport(meetings: meetings, skipped: skipped)
    }

    /// UTF-8, UTF-16 with a byte-order mark, or Windows Latin 1; nil for a binary file.
    static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        guard !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
    }

    // MARK: - One file

    static func meeting(_ text: String, file: String, modified: Date?, now: Date) -> Result<GranolaMeeting, Problem> {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        if lines[0].hasPrefix("\u{FEFF}") { lines[0].removeFirst() }
        var fields = frontMatter(&lines)

        // The transcript: the whole of a WebVTT file; under a "Transcript"
        // heading; else where speakers' lines begin.
        var head = lines, transcript: [String] = []
        var titled = false
        if (file as NSString).pathExtension.lowercased() == "vtt" || lines.first?.trimmingCharacters(in: .whitespaces).hasPrefix("WEBVTT") == true {
            transcript = lines
            head = []
        } else if let start = lines.firstIndex(where: { transcriptHeading($0) != nil }) {
            if transcriptHeading(lines[start]) == 1, isTitled(lines[start]) {
                // "# Weekly sync - Transcript": the file's title over a transcript,
                // with header lines between; split after reading them.
                titled = true
            } else {
                let level = transcriptHeading(lines[start])!
                let end = level == 0 ? lines.endIndex
                    : lines[(start + 1)...].firstIndex(where: { headingLevel($0).map { $0 <= level } ?? false }) ?? lines.endIndex
                transcript = Array(lines[(start + 1)..<end])
                head = Array(lines[..<start] + lines[end...])
            }
        }
        metadata(&head, into: &fields, now: now)
        let participants = people(fields["participants"] ?? [])
        if !titled, transcript.isEmpty, head.contains(where: { !$0.isEmpty }), let start = transcriptStart(head, participants: participants) {
            transcript = Array(head[start...])
            head = Array(head[..<start])
        }

        // The title, and the date on the line under it. Google Meet puts it
        // under a "📝 Notes" heading, as "Title - Notes by Gemini".
        var title = fields["title"]?.first, dateLine: String?
        if let gemini = head.firstIndex(where: { $0.hasSuffix(" - Notes by Gemini") }) {
            title = title ?? GranolaImport.plain(String(head[gemini].drop { $0 == "#" }))
            head.remove(at: gemini)
            if let notes = head.firstIndex(where: { $0.hasPrefix("# ") && $0.lowercased().hasSuffix(" notes") }) { head[notes] = "# \(title!)" }
        }
        // A titled transcript heading's place: the transcript starts below it
        // and the date and length lines under it, once those are read.
        let titledAt = titled ? head.firstIndex(where: { transcriptHeading($0) == 1 }) : nil
        var index = head.firstIndex { $0.hasPrefix("# ") }
        if let found = titledAt {
            let h1 = GranolaImport.plain(String(head[found].dropFirst(2))).trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            title = title ?? h1
            head.remove(at: found)
            index = found
        } else if let found = index {
            let h1 = GranolaImport.plain(String(head[found].dropFirst(2)))
            if title == nil || title == h1 { title = h1; head.remove(at: found) }
        } else if title == nil {
            // Otter's text: the title, then the date line.
            let filled = head.indices.filter { !head[$0].trimmingCharacters(in: .whitespaces).isEmpty }
            if filled.count > 1, date(head[filled[1]], now: now) != nil, GranolaImport.heading(head[filled[0]]) == nil,
               !"-*+>".contains(head[filled[0]].trimmingCharacters(in: .whitespaces).first!) {
                title = GranolaImport.plain(head[filled[0]])
                head.remove(at: filled[0])
                index = filled[0]
            }
        }
        let top = min(index ?? 0, head.count)
        if let below = head[top...].firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
           below < top + 4, date(head[below], now: now) != nil {
            dateLine = head[below].trimmingCharacters(in: .whitespaces)
            head.remove(at: below)
            // The length or source VoiceiQ's Export writes under the date.
            if let next = head[below...].firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
               head[next].trimmingCharacters(in: .whitespaces).wholeMatch(of: #/(?:\d+ (?:hours?|minutes?|seconds?|hr|min|sec)[, ]*(?:and )?)+|Imported from .+/#) != nil {
                head.remove(at: next)
            }
        }
        if titledAt != nil {
            transcript = Array(head[top...])
            head = Array(head[..<top])
        }

        // Titles that carry their date: "Weekly sync - 2026/11/26 - Notes by Gemini", "Meeting summary for Weekly sync (11/26/2026)".
        var titleDate: String?
        if var name = title {
            for prefix in ["Meeting summary for ", "Meeting summary: ", "Meeting notes: ", "Notes: "] where name.hasPrefix(prefix) {
                name = String(name.dropFirst(prefix.count))
            }
            for suffix in [" - Notes by Gemini", " - Transcript"] where name.hasSuffix(suffix) { name = String(name.dropLast(suffix.count)) }
            if let match = name.wholeMatch(of: #/(.+?)\s*\(([^()]+)\)/#), date(String(match.2), now: now) != nil {
                name = String(match.1)
                titleDate = String(match.2)
            } else {
                // The last spaced separator with a date after it: dates have hyphens
                // ("2026-11-26", "GMT-05:00") and bars ("Nov 20, 2026 | 10:00 AM").
                for separator in name.ranges(of: #/\s+[-–|]\s+/#).reversed() {
                    let when = String(name[separator.upperBound...])
                    guard date(when, now: now) != nil else { continue }
                    titleDate = when
                    name = String(name[..<separator.lowerBound])
                    break
                }
            }
            title = name
        }
        var fileTitle = (file as NSString).deletingPathExtension
        var fileDate: String?
        if let match = fileTitle.wholeMatch(of: #/(.+?)[ _-]+(\d{4}-\d{2}-\d{2})/#) {
            fileTitle = String(match.1)
            fileDate = String(match.2)
        }
        let finalTitle = title.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 } ?? fileTitle

        let dateField = fields["date"]?.first
        let candidates = [dateField.map { [$0, fields["time"]?.first].compactMap { $0 }.joined(separator: " ") }, dateField,
                          dateLine, titleDate, fileDate]
        // A date that gives its year wins over one that leaves it to be guessed
        // (Granola writes "Tue, 17 Nov 26" under the title and "Date: Nov 17" below).
        let dates = candidates.compactMap { $0.flatMap { date($0, now: now) } }
        let when = dates.first { !$0.yearless } ?? dates.first

        let body = head.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let words = transcript.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var meeting = GranolaMeeting(
            documentID: documentID(text, fields: fields, title: finalTitle, day: when?.key, file: file),
            title: finalTitle, createdAt: when?.date ?? modified ?? now, summary: body, notes: "", transcript: words,
            workspace: "", source: source(text), participants: participants)
        // Notes only when the body has some: a transcript file's participants
        // are saved with it but don't make it a notes file, which would replace
        // the notes another file of the meeting brought.
        var bodyOnly = meeting
        bodyOnly.participants = []
        meeting.hasNotesColumns = GranolaImport.notes(bodyOnly) != nil
        meeting.hasTranscriptColumn = !GranolaImport.transcript(words, participants: participants).isEmpty
        guard meeting.hasNotesColumns || meeting.hasTranscriptColumn else { return .failure(Problem(text: "No notes or transcript")) }
        if !meeting.hasNotesColumns { meeting.summary = "" }
        if !meeting.hasTranscriptColumn { meeting.transcript = "" }
        return .success(meeting)
    }

    // MARK: - Parts

    /// YAML front matter between "---" lines: "key: value", "key: [a, b]",
    /// or "key:" over "- item" lines. Taken out of `lines`.
    private static func frontMatter(_ lines: inout [String]) -> [String: [String]] {
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.indices.dropFirst().first(where: { ["---", "..."].contains(lines[$0].trimmingCharacters(in: .whitespaces)) })
        else { return [:] }
        var fields: [String: [String]] = [:], key: String?
        for line in lines[1..<end] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if trimmed.hasPrefix("- ") {
                if let key { fields[key, default: []].append(unquote(trimmed.dropFirst(2))) }
                continue
            }
            if line.first == " " || line.first == "\t" { continue }
            // Not YAML after all: a rule above ordinary text.
            guard let colon = trimmed.firstIndex(of: ":") else { return [:] }
            key = field(String(trimmed[..<colon]), frontMatter: true)
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard let key, !value.isEmpty else { continue }
            if value.hasPrefix("["), value.hasSuffix("]") {
                fields[key, default: []] += value.dropFirst().dropLast().split(separator: ",").map(unquote)
            } else {
                fields[key, default: []].append(unquote(Substring(value)))
            }
        }
        lines.removeSubrange(0...end)
        return fields
    }

    private static func unquote(_ value: Substring) -> String {
        value.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    /// "Meeting Title:", "Date:", "Attendees:" and the like, outside lists:
    /// taken out of the notes into `fields`. A "Date:" whose value is no date stays.
    private static func metadata(_ head: inout [String], into fields: inout [String: [String]], now: Date) {
        var kept: [String] = [], listing = false, listed = false, index = 0
        // How often each label starts a line: one said more than once ("Host: …" turns) is a speaker, not a field.
        var labels: [String: Int] = [:]
        for line in head {
            let bare = GranolaImport.plain(line.trimmingCharacters(in: .whitespaces))
            if let colon = bare.prefix(40).firstIndex(of: ":") { labels[bare[..<colon].lowercased(), default: 0] += 1 }
        }
        while index < head.count {
            let line = head[index]
            index += 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // Names listed under "Attendees:", until the list ends.
            if listing, let first = trimmed.first, "-*•".contains(first), trimmed.dropFirst().first == " " {
                let item = GranolaImport.plain(String(trimmed.dropFirst(2)))
                if listed || isPeople(item) {
                    fields["participants", default: []].append(item)
                    listed = true
                    continue
                }
            }
            // A blank line may sit between "Attendees:" and its list, not inside it.
            if listing, !listed, trimmed.isEmpty { kept.append(line); continue }
            listing = false
            listed = false
            // Otter's text export: "SPEAKERS" over the names, "SUMMARY KEYWORDS" over the keywords.
            if trimmed == "SPEAKERS", let next = head[index...].firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                fields["participants", default: []].append(head[next])
                index = next + 1
                continue
            }
            if trimmed == "SUMMARY KEYWORDS" || trimmed == "KEYWORDS" { kept.append("## Keywords"); continue }
            let bare = GranolaImport.plain(trimmed)
            // Google Meet's "Invited Ada, Grace"; a lone link to the meeting's recording or notes.
            if bare.hasPrefix("Invited "), isPeople(String(bare.dropFirst(8))) {
                fields["participants", default: []].append(String(bare.dropFirst(8)))
                continue
            }
            if let url = link(bare), url.wholeMatch(of: #/https?:\/\/\S*(?:granola\.ai|otter\.ai|fireflies\.ai|zoom\.us|meet\.google\.com)\S*/#) != nil {
                fields["link", default: []].append(url)
                continue
            }
            guard let first = bare.first, !"-*+#>".contains(first), let colon = bare.firstIndex(of: ":"),
                  let key = field(String(bare[..<colon]), frontMatter: false) else { kept.append(line); continue }
            let value = bare[bare.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            let repeated = labels[bare[..<colon].lowercased(), default: 0] > 1
            switch key {
            // A name said more than once ("Host:" turns, inline or over the words) is a speaker.
            case "participants" where repeated && name(String(bare[..<colon])) != nil,
                 "date" where date(value, now: now) == nil, "time" where value.wholeMatch(of: timePattern) == nil,
                 "title" where value.isEmpty, "link" where link(value) == nil,
                 "skip" where !value.contains(where: \.isNumber),
                 "participants" where !value.isEmpty && !isPeople(value):
                kept.append(line)
                continue
            case "participants" where value.isEmpty:
                listing = true
            case "link":
                fields["link", default: []].append(link(value)!)
            default:
                if !value.isEmpty { fields[key, default: []].append(value) }
            }
        }
        head = kept
    }

    /// The address a link gives as "https://…", "<https://…>" or "[text](https://…)"; nil for other text.
    private static func link(_ text: String) -> String? {
        if text.hasPrefix("http") { return text }
        guard let match = text.wholeMatch(of: #/<(https?:\/\/\S+)>|\[[^\]]*\]\((https?:\/\/[^\s)]+)\)/#) else { return nil }
        return String(match.1 ?? match.2!)
    }

    /// "Ada Lovelace, Grace <grace@example.test>, bob@example.test": names or addresses only.
    private static func isPeople(_ value: String) -> Bool {
        let parts = split(people: value)
        return !parts.isEmpty && parts.allSatisfy { $0.contains("@") && !$0.contains(" ") || name($0) != nil }
    }

    /// "Ada, Grace <grace@example.test>; and Bob" as ["Ada", "Grace", "Bob"].
    private static func split(people value: String) -> [String] {
        value.split(whereSeparator: { ",;|".contains($0) }).map {
            var part = GranolaImport.plain(String($0))
            if let open = part.firstIndex(of: "<"), open != part.startIndex { part = String(part[..<open]) }
            part = part.trimmingCharacters(in: .whitespaces)
            return part.hasPrefix("and ") ? String(part.dropFirst(4)) : part
        }.filter { !$0.isEmpty }
    }

    private static var timePattern: Regex<Substring> { #/\d{1,2}:\d{2}(?::\d{2})?\s*(?:[AaPp]\.?\s?[Mm]\.?)?(?:\s+[A-Z]{2,4})?/# }

    /// The field a label names, or nil when it names none.
    private static func field(_ label: String, frontMatter: Bool) -> String? {
        let label = label.lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespaces)
        switch label {
        case "title", "meeting title", "meeting name": return "title"
        case "date", "meeting date", "date and time", "when", "start", "start time", "started", "started at",
             "created", "created at", "recorded", "recorded on": return "date"
        case "time": return "time"
        case "participants", "meeting participants", "attendees", "invitees", "invited", "speakers", "people",
             "guests", "organizer", "host": return "participants"
        case "chat with meeting transcript", "link", "url", "meeting link", "recording", "recording link",
             "transcript link": return "link"
        case "duration", "length", "meeting id": return "skip"
        case "id", "uuid", "document id", "note id", "granola id", "otter id", "fireflies id": return frontMatter ? "id" : nil
        default: return nil
        }
    }

    /// A line that opens the transcript ("## Transcript", "Transcript:",
    /// "📖 Transcript", "# Weekly sync - Transcript"), with its heading
    /// level, 0 when it is no heading.
    private static func transcriptHeading(_ line: String) -> Int? {
        // A list item is no heading: "- Transcript" is a note.
        guard !line.contains(where: \.isLetter) || line.trimmingCharacters(in: .whitespaces).prefixMatch(of: #/(?:[-*+]|\d+[.)])\s/#) == nil else { return nil }
        let level = headingLevel(line) ?? 0
        var text = GranolaImport.plain(String(line.drop { $0 == "#" }))
        text = String(text.drop { !$0.isLetter }).trimmingCharacters(in: CharacterSet(charactersIn: ": "))
        // VoiceiQ's Export of a part: "## Transcript (0:00 to 1:00)".
        if let open = text.lastIndex(of: "("), text.hasSuffix(")"), text[..<open].lowercased().hasSuffix("transcript ") {
            text = text[..<open].trimmingCharacters(in: .whitespaces)
        }
        let lower = text.lowercased()
        if ["transcript", "full transcript", "meeting transcript", "call transcript", "raw transcript", "transcription"].contains(lower) {
            return level
        }
        return level > 0 && lower.count <= 100 && (lower.hasSuffix(" transcript") || lower.hasSuffix("- transcript")) ? level : nil
    }

    /// A transcript heading that also names the meeting ("# Weekly sync - Transcript").
    private static func isTitled(_ line: String) -> Bool {
        let text = String(GranolaImport.plain(String(line.drop { $0 == "#" })).drop { !$0.isLetter })
            .trimmingCharacters(in: CharacterSet(charactersIn: ": ")).lowercased()
        return text.hasSuffix(" transcript") && !["full transcript", "meeting transcript", "call transcript", "raw transcript"].contains(text)
    }

    /// 1 for "# …", 2 for "## …", nil for anything else.
    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        return hashes > 0 && line.dropFirst(hashes).first == " " ? hashes : nil
    }

    /// Where a file that ends in a transcript with no heading over it starts:
    /// at its first speaker, when a quarter of the lines from there on are
    /// speakers' and none is a heading or a list item (Otter's text, a WebVTT
    /// file, a pasted transcript). Notes that credit people ("Ada: shipped
    /// it") sit under headings or in lists.
    private static func transcriptStart(_ lines: [String], participants: [String]) -> Int? {
        let parsed = GranolaImport.labelled(lines, participants: participants)
        guard parsed.filter({ if case .said = $0 { return true }; return false }).count >= 3 else { return nil }
        // From the end: speakers' lines and lines kept, until a heading or list item.
        var turns = 0, kept = 0, start: Int?
        for index in parsed.indices.reversed() {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            let said: Bool = { if case .said = parsed[index] { return true }; return false }()
            // "**Ada:**" alone on a line is a speaker, not a heading.
            if headingLevel(trimmed) != nil || (!said && GranolaImport.heading(trimmed) != nil)
                || trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") { break }
            guard parsed[index] != .skip else { continue }
            kept += 1
            if said {
                turns += 1
                if turns * 4 >= kept { start = index }
            }
        }
        guard var first = start, turns >= 3 else { return nil }
        // Times and cue lines just above the first speaker belong to the transcript.
        while first > 0, parsed[first - 1] == .skip { first -= 1 }
        return first
    }

    private static func people(_ values: [String]) -> [String] {
        var seen = Set<String>(), names: [String] = []
        for name in values.flatMap(split(people:)) where seen.insert(name.lowercased()).inserted { names.append(name) }
        return names
    }

    /// Where the file came from, shown as "Imported from …".
    private static func source(_ text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("notes.granola.ai") || lower.contains("chat with meeting transcript") { return GranolaImport.sourceName }
        if lower.contains("otter.ai") || text.contains("SUMMARY KEYWORDS") { return "Otter" }
        if lower.contains("fireflies.ai") { return "Fireflies" }
        if lower.contains("notes by gemini") || lower.contains("meet.google.com") { return "Google Meet" }
        if lower.contains("zoom.us") || lower.contains("ai companion") || lower.contains("meeting summary for") { return "Zoom" }
        return "Markdown"
    }

    /// The same meeting gets the same id on every import and every device:
    /// the note's own id when the file has one (Granola's link, Otter's or
    /// Fireflies' URL, an id in the front matter), else its title and day.
    private static func documentID(_ text: String, fields: [String: [String]], title: String, day: String?, file: String) -> String {
        if let match = text.firstMatch(of: #/notes\.granola\.ai\/[a-z]+\/([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})/#) {
            return String(match.1).lowercased()
        }
        if let id = fields["id"]?.first, !id.isEmpty { return "markdown:id:\(id)" }
        if let match = text.firstMatch(of: #/otter\.ai\/u\/([A-Za-z0-9_-]+)/#) { return "otter:\(match.1)" }
        if let match = text.firstMatch(of: #/fireflies\.ai\/view\/([^\s)\]>]+)/#) { return "fireflies:\(match.1)" }
        let name = title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return "markdown:\(name)|\(day ?? "file:\(file)")"
    }

    // MARK: - Names and dates

    /// A person's name as a transcript or an action item gives it: one to
    /// four words, the first capitalised, no digits or sentence punctuation,
    /// and not a word notes use as a label ("Note", "Summary", "Friday").
    static func name(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let words = text.split(separator: " ")
        guard (1...40).contains(text.count), (1...4).contains(words.count),
              !text.contains(where: { $0.isNumber || "?!;:,\"()[]{}<>/\\=*#@|_~`+".contains($0) }),
              let initial = words[0].first, initial.isLetter, !initial.isLowercase,
              words.dropFirst().allSatisfy({ word in
                  word.first.map { !$0.isLowercase } ?? false || ["van", "der", "de", "da", "di", "von", "la", "le", "bin", "al", "del"].contains(word)
              }),
              !notNames.contains(text.lowercased()),
              // "AWS", "SSO": an acronym, not a person.
              text.filter(\.isLetter).count < 3 || text.contains(where: \.isLowercase) || !text.contains(where: \.isUppercase) else { return nil }
        return text
    }

    private static let notNames: Set<String> = [
        "note", "notes", "summary", "overview", "recap", "action", "actions", "action items", "action item", "decision",
        "decisions", "next steps", "update", "updates", "agenda", "topic", "topics", "question", "answer", "date", "time",
        "title", "participants", "attendees", "link", "recording", "transcript", "speakers", "keywords", "optional",
        "pending", "tentative", "ongoing", "done", "blocked", "urgent", "high", "medium", "low", "tbd", "asap", "eod",
        "eow", "today", "tomorrow", "important", "warning", "tip", "example", "total", "step", "goal", "goals", "outcome",
        "result", "status", "owner", "deadline", "due", "context", "background", "problem", "solution", "risk", "risks",
        "issue", "issues", "idea", "ideas", "pros", "cons", "fix", "http", "https", "source", "details", "outline",
        "draft", "later", "maybe", "required", "recommended", "new", "bonus", "stretch", "questions", "open questions",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
    ]

    /// A meeting's date as files write it: "2026-11-26", "2026-11-26T10:00:00Z",
    /// "Thu, 26 Nov 26", "November 26, 2026 at 11:50 AM", "Mon, Nov 30, 2026
    /// 10:00AM • 30 min", "11/26/2026", "26/11/2026", "Nov 26". `key` is
    /// the day (and minute) as written, the same in every time zone; `date`
    /// is that time here, or in the zone written. A day with no year is the
    /// latest one not after tomorrow.
    static func date(_ text: String, now: Date) -> (key: String, date: Date, yearless: Bool)? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard (6...80).contains(text.count) else { return nil }
        // An exact moment with its zone.
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
            iso.formatOptions = options
            if let date = iso.date(from: text) {
                let utc = DateFormatter()
                utc.locale = Locale(identifier: "en_US_POSIX")
                utc.timeZone = TimeZone(identifier: "UTC")
                utc.dateFormat = "yyyy-MM-dd HH:mm"
                return (utc.string(from: date) + " UTC", date, false)
            }
        }
        // Otter's "date time • length", Zoom's "date | time".
        let parts = text.split(whereSeparator: { "•·|".contains($0) }).map(String.init)
        guard let first = parts.first else { return nil }
        // Zoom's time after the bar belongs to the day; Otter's length after the dot doesn't parse as one.
        if parts.count > 1, let both = day(first + " " + parts[1], now: now) { return both }
        return day(first, now: now)
    }

    private static func day(_ text: String, now: Date) -> (key: String, date: Date, yearless: Bool)? {
        var text = text.replacing(#/(\d)T(\d)/#) { "\($0.1) \($0.2)" }
        // A zone written with the time is the time's zone ("10:00 AM GMT-05:00",
        // "11:50 AM IST"). Read first, so "GMT-05:00" is not taken for a time.
        var zone = TimeZone.current
        if let match = text.firstMatch(of: #/\b(?:GMT|UTC)(?:([+-])(\d{1,2})(?::?(\d{2}))?)?|\b(IST|PST|PDT|MST|MDT|EST|EDT|CST|CDT|BST|CET|CEST|AEST|AEDT)\b/#) {
            if let name = match.4 {
                // Fixed offsets: TimeZone's abbreviation table reads BST as Dhaka and IST
                // as Israel, and its regions move with daylight saving where "EST" doesn't.
                let minutes = ["IST": 330, "PST": -480, "PDT": -420, "MST": -420, "MDT": -360, "EST": -300, "EDT": -240,
                               "CST": -360, "CDT": -300, "BST": 60, "CET": 60, "CEST": 120, "AEST": 600, "AEDT": 660]
                zone = minutes[String(name)].flatMap { TimeZone(secondsFromGMT: $0 * 60) } ?? zone
            } else {
                let seconds = ((Int(match.2 ?? "0") ?? 0) * 60 + (Int(match.3 ?? "0") ?? 0)) * 60
                zone = TimeZone(secondsFromGMT: match.1 == "-" ? -seconds : seconds) ?? zone
            }
            text.removeSubrange(match.range)
        }
        var hour: Int?, minute = 0
        if let match = text.firstMatch(of: #/(\d{1,2}):(\d{2})(?::\d{2}(?:\.\d+)?)?\s*(?:([AaPp])\.?\s?[Mm]\.?)?/#),
           var parsedHour = Int(match.1), let parsedMinute = Int(match.2), parsedHour < 24, parsedMinute < 60 {
            if let half = match.3?.lowercased() {
                guard (1...12).contains(parsedHour) else { return nil }
                parsedHour = parsedHour % 12 + (half == "p" ? 12 : 0)
            }
            hour = parsedHour
            minute = parsedMinute
            text.removeSubrange(match.range)
        }
        text = text.replacing(#/(\d)(?:st|nd|rd|th)\b/#) { String($0.1) }
        text = text.replacing(#/\b(?:at|on)\b|,/#, with: " ")
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        // A weekday adds nothing: "Thu", "Thursday".
        if let first = words.first?.lowercased().trimmingCharacters(in: .punctuationCharacters), first.count >= 3,
           ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"].contains(where: { $0.hasPrefix(first) }) {
            words.removeFirst()
        }
        text = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        guard !text.isEmpty else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.isLenient = false
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = hour == nil ? .current : zone
        var found: DateComponents?
        for format in ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy.MM.dd", "d MMM yyyy", "d MMMM yyyy", "MMM d yyyy", "MMMM d yyyy",
                       "MM/dd/yyyy", "dd/MM/yyyy", "dd.MM.yyyy", "d MMM yy", "d MMMM yy", "MMM d yy", "MMMM d yy", "MM/dd/yy"] {
            formatter.dateFormat = format
            guard let date = formatter.date(from: text) else { continue }
            let parts = utc.dateComponents([.year, .month, .day], from: date)
            // "26 Nov 26" read as the year 26 is not this day.
            if let year = parts.year, (1970...2200).contains(year) { found = parts; break }
        }
        let yearless = found == nil
        if yearless {
            for format in ["MMM d", "MMMM d", "d MMM", "d MMMM"] {
                formatter.dateFormat = format
                guard let date = formatter.date(from: text) else { continue }
                var parts = utc.dateComponents([.month, .day], from: date)
                parts.year = calendar.component(.year, from: now)
                if let guess = calendar.date(from: parts), guess > now.addingTimeInterval(86_400) { parts.year! -= 1 }
                found = parts
                break
            }
        }
        guard var parts = found, let year = parts.year, let month = parts.month, let dayOfMonth = parts.day else { return nil }
        var key = String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
        if let hour {
            parts.hour = hour
            parts.minute = minute
            key += String(format: " %02d:%02d", hour, minute)
        }
        guard let date = calendar.date(from: parts) else { return nil }
        return (key, date, yearless)
    }
}
