import Foundation

/// How another app's notes and transcript become VoiceiQ's, for Granola's
/// CSV export and for Markdown notes alike (docs/GRANOLA_IMPORT.md).
extension GranolaImport {
    // MARK: - Notes

    private enum Part { case actions, decisions, summary, typedNotes }

    /// A heading and what is under it.
    private struct Block {
        var title: String
        var items: [String] = []
        /// Who each item is for, when a bold name above it says (Fireflies).
        var owners: [String?] = []
        /// The lines as a summary shows them, "• " before a bullet.
        var lines: [String] = []
    }

    /// Markdown notes in VoiceiQ's shape: text before the first heading is
    /// the summary, each heading a section, except action items (next
    /// steps, to-dos, follow-ups), decisions, a summary or overview, and
    /// typed notes, which get their own places. What the user typed becomes
    /// Notes. Nil when there is none of it.
    static func notes(_ meeting: GranolaMeeting) -> MeetingNotes? {
        if meeting.restoredSegments != nil { return meeting.restoredNotes }
        var lead: [String] = [], blocks: [Block] = [], owner: String?
        for line in meeting.summary.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.allSatisfy({ "-*_=".contains($0) }) else { continue }
            if let heading = heading(trimmed) {
                // A name in bold among action items heads that person's items
                // (Fireflies), while every item so far has an owner.
                if !trimmed.hasPrefix("#"), let last = blocks.last, part(last.title) == .actions, !last.owners.contains(nil),
                   part(heading) == nil, let name = MarkdownMeetingImport.name(heading) {
                    owner = name
                    continue
                }
                blocks.append(Block(title: heading))
                owner = nil
                continue
            }
            let item = listItem(line)
            let shown = item.bullet ? "• \(item.text)" : item.text
            guard !blocks.isEmpty else { lead.append(shown); continue }
            let last = blocks.count - 1
            blocks[last].lines.append(shown)
            if item.nested, !blocks[last].items.isEmpty {
                blocks[last].items[blocks[last].items.count - 1] += "\n◦ \(item.text)"
            } else {
                blocks[last].items.append(item.text)
                blocks[last].owners.append(owner)
            }
        }
        var summary = lead, decisions: [String] = [], actions: [ActionItem] = [], kept: [NoteSection] = [], typed: [String] = []
        for block in blocks where !block.items.isEmpty {
            switch part(block.title) {
            case .actions?: actions += zip(block.items, block.owners).map { action($0, owner: $1) }
            case .decisions?: decisions += block.items
            case .summary? where summary.isEmpty: summary = block.lines
            case .typedNotes?: typed += block.items
            default: kept.append(NoteSection(title: block.title, items: block.items))
            }
        }
        for line in meeting.notes.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            nest(listItem(line), into: &typed)
        }
        // Participants alone are worth keeping: they name the speakers.
        guard !summary.isEmpty || !kept.isEmpty || !decisions.isEmpty || !actions.isEmpty || !typed.isEmpty
                || !meeting.participants.isEmpty else { return nil }
        return MeetingNotes(title: meeting.title,
                            summary: summary.isEmpty ? "Imported from \(meeting.source)." : summary.joined(separator: "\n"),
                            sections: kept.isEmpty ? nil : kept, decisions: decisions, actions: actions, notes: typed,
                            participants: meeting.participants.isEmpty ? nil : meeting.participants)
    }

    private static func part(_ title: String) -> Part? {
        let title = title.lowercased()
        if ["action item", "next step", "to-do", "todo", "to do", "follow-up", "follow up", "followup"].contains(where: title.contains) {
            return .actions
        }
        if title.contains("decision") { return .decisions }
        // "📝 Summary:" is a summary too.
        let bare = title.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols).union(.whitespaces))
        if ["summary", "overview", "quick recap", "recap", "tl;dr", "tldr", "meeting summary", "executive summary",
            "short summary", "gist"].contains(bare) { return .summary }
        if ["notes", "my notes", "private notes", "personal notes", "typed notes"].contains(bare) { return .typedNotes }
        return nil
    }

    /// An action item, with its owner when the line names one: "[Ada] Send
    /// the deck" (Google Meet), "Send the deck (Ada)" (Granola), "Send the
    /// deck (Ada · Friday)" (VoiceiQ's Export). A time after it is dropped.
    static func action(_ text: String, owner: String?) -> ActionItem {
        var text = text, owner = owner, deadline: String?
        if let match = text.wholeMatch(of: #/(.+?)\s*[\(\[](?:\d{1,2}:)?\d{1,2}:\d{2}[\)\]]/#) { text = String(match.1) }
        if let match = text.wholeMatch(of: #/(?s)\[([^\]\n]+)\]\s*(.+)/#), let name = MarkdownMeetingImport.name(String(match.1)) {
            owner = name
            text = String(match.2)
        } else if let match = text.wholeMatch(of: #/(.+?)\s*\(([^()\n]+)\)/#) {
            let parts = match.2.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }
            let names = parts.first.map { $0.split(separator: #/\s*(?:,|&|\band\b)\s*/#) } ?? []
            if let first = parts.first, !names.isEmpty, names.allSatisfy({ MarkdownMeetingImport.name(String($0)) != nil }) {
                owner = first
                deadline = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : nil
                text = String(match.1)
            } else if isDeadline(String(match.2)) {
                // VoiceiQ's Export writes a deadline with no owner as "Send the deck (Friday)".
                deadline = match.2.trimmingCharacters(in: .whitespaces)
                text = String(match.1)
            }
        }
        return ActionItem(text: text, owner: owner, deadline: deadline)
    }

    /// "Friday", "by Dec 3", "end of week", "tomorrow", "12/03": when, not who or how.
    private static func isDeadline(_ text: String) -> Bool {
        let words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let when: Set<String> = ["today", "tonight", "tomorrow", "eod", "eow", "eom", "asap", "week", "month", "monday", "tuesday",
                                 "wednesday", "thursday", "friday", "saturday", "sunday", "mon", "tue", "wed", "thu", "fri",
                                 "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
                                 "january", "february", "march", "april", "june", "july", "august", "september", "october",
                                 "november", "december"]
        // "May" the month, not "may need review".
        return !words.isEmpty && words.count <= 5
            && (words.contains { when.contains($0.lowercased()) } || words.contains("May")
                || text.firstMatch(of: #/\b\d{1,2}\/\d{1,2}(?:\/\d{2,4})?\b/#) != nil)
    }

    /// A nested bullet goes under the item above it, as its own "◦" line.
    private static func nest(_ item: (text: String, bullet: Bool, nested: Bool), into items: inout [String]) {
        if item.nested, !items.isEmpty { items[items.count - 1] += "\n◦ \(item.text)" } else { items.append(item.text) }
    }

    /// "## Title", or a line that is all bold ("**Title**", "**Title:**").
    static func heading(_ line: String) -> String? {
        if line.hasPrefix("#") {
            let title = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
            return title.isEmpty ? nil : plain(title)
        }
        if line.count > 4, line.hasPrefix("**"), line.hasSuffix("**") || line.hasSuffix("**:"),
           !line.dropFirst(2).dropLast(line.hasSuffix(":") ? 3 : 2).contains("**") {
            return plain(line).trimmingCharacters(in: CharacterSet(charactersIn: ": "))
        }
        return nil
    }

    /// A list line without its marker ("- ", "* ", "1. ", "[ ] "), and
    /// whether it was indented under another.
    private static func listItem(_ line: String) -> (text: String, bullet: Bool, nested: Bool) {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        var text = line.trimmingCharacters(in: .whitespaces)
        var bullet = false
        // VoiceiQ's Export writes a nested item as a "◦" line.
        if text.hasPrefix("◦ ") { return (plain(String(text.dropFirst(2))), true, true) }
        if let first = text.first, "-*+•".contains(first), text.dropFirst().first == " " {
            text = String(text.dropFirst(2)); bullet = true
        } else if let dot = text.firstIndex(where: { $0 == "." || $0 == ")" }), dot != text.startIndex,
                  text[..<dot].allSatisfy(\.isNumber), text[text.index(after: dot)...].first == " " {
            text = String(text[text.index(dot, offsetBy: 2)...]); bullet = true
        }
        for box in ["[ ] ", "[x] ", "[X] "] where text.hasPrefix(box) { text = String(text.dropFirst(box.count)) }
        return (plain(text), bullet, bullet && indent >= 2)
    }

    /// Bold and italic markers off; the notes show plain text.
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Transcript

    /// A transcript line: a speaker's label and words (empty when the words
    /// follow on the next lines), plain words, or nothing to keep.
    enum TranscriptLine: Equatable {
        case skip
        case said(label: String, words: String, form: LabelForm, line: String)
        case text(String)
    }

    enum LabelForm: Equatable {
        /// "Me", "You", "Them", "Speaker 2", WebVTT's "<v Ada>": always a speaker.
        case generic
        /// "**Ada:**" on its own line, the words below: a speaker once some
        /// such label repeats, from its first repeat's line on; before that, or
        /// with none repeating, a bold heading over notes ("**Open Items:**").
        case boldHeader
        /// A name with a time ("Ada  0:03", "Ada (00:01:02):", "[00:01:02] Ada:"):
        /// a speaker when the transcript does it twice.
        case timed
        /// "Ada: …": a speaker when the name comes twice or is a participant.
        case named
    }

    /// One turn per labelled line. "Me:" and "You:" are the note's owner;
    /// "Them:" and "Speaker 2:" are numbered speakers; a name is that person
    /// ("Ada Lovelace:", Otter's "Ada Lovelace  0:03" on a line of its own,
    /// "[00:01:02] Ada:", "**Ada** (00:01:02):", WebVTT's "<v Ada>"). Lines
    /// with no label continue the turn before, or form paragraphs under
    /// `unlabeledSpeaker`. Times and WebVTT cue lines are dropped.
    static func transcript(_ text: String, participants: [String] = []) -> [TranscriptSegment] {
        var segments: [TranscriptSegment] = [], others: [String] = [], pending: String?
        func speaker(_ label: String) -> String {
            let lower = label.lowercased()
            if lower == "me" || lower == "you" { return MeetingSpeaker.you }
            guard isGeneric(lower) else { return label }
            if !others.contains(lower) { others.append(lower) }
            return "s\(others.firstIndex(of: lower)! + 1)"
        }
        for line in labelled(text.components(separatedBy: .newlines), participants: participants) {
            let words: String
            switch line {
            case .skip: continue
            case .said(let label, let said, _, _):
                if said.isEmpty { pending = speaker(label); continue }
                segments.append(TranscriptSegment(speaker: speaker(label), text: said, chunkIndex: 0))
                pending = nil
                continue
            case .text(let text): words = text
            }
            if let speaker = pending {
                segments.append(TranscriptSegment(speaker: speaker, text: words, chunkIndex: 0))
                pending = nil
            } else if let last = segments.last, last.speaker != unlabeledSpeaker || last.text.count < 1_200 {
                segments[segments.count - 1].text += "\n" + words
            } else {
                segments.append(TranscriptSegment(speaker: unlabeledSpeaker, text: words, chunkIndex: 0))
            }
        }
        return segments
    }

    /// Each line read for a speaker; a label that doesn't count as one
    /// ("Note: …" once) comes back as its words.
    static func labelled(_ lines: [String], participants: [String]) -> [TranscriptLine] {
        let vtt = lines.contains { $0.contains("-->") }
        // A WebVTT cue's identifier ("7", "cue-1") opens its block, just above
        // its time; the lines below the time are words, numbers too.
        let parsed = lines.indices.map { index in
            vtt && !lines[index].trimmingCharacters(in: .whitespaces).isEmpty
                && (index == 0 || lines[index - 1].trimmingCharacters(in: .whitespaces).isEmpty)
                && lines.indices.contains(index + 1) && lines[index + 1].contains("-->")
                ? .skip : transcriptLine(lines[index], vtt: vtt)
        }
        var counts: [String: Int] = [:], timed = 0
        for case .said(let label, _, let form, _) in parsed {
            counts[label.lowercased(), default: 0] += 1
            if form == .timed { timed += 1 }
        }
        let known = Set(participants.flatMap { name in
            [name.lowercased(), name.split(separator: " ").first.map { $0.lowercased() } ?? ""]
        })
        let firstBoldSpeaker = parsed.firstIndex { line in
            if case .said(let label, _, .boldHeader, _) = line { return counts[label.lowercased(), default: 0] > 1 }
            return false
        }
        return parsed.enumerated().map { index, line in
            guard case .said(let label, _, let form, let original) = line else { return line }
            switch form {
            case .generic: return line
            case .boldHeader where firstBoldSpeaker.map { index >= $0 } ?? false: return line
            case .timed where timed > 1: return line
            default:
                let lower = label.lowercased()
                return counts[lower, default: 0] > 1 || known.contains(lower) ? line : .text(original)
            }
        }
    }

    private static func isGeneric(_ lower: String) -> Bool {
        if ["me", "you", "them", "speaker"].contains(lower) { return true }
        // "Speaker 2", or AssemblyAI's "Speaker A".
        let mark = lower.dropFirst(8)
        return lower.hasPrefix("speaker ") && mark.allSatisfy(\.isASCII)
            && (((1...2).contains(mark.count) && mark.allSatisfy(\.isNumber)) || (mark.count == 1 && mark.allSatisfy(\.isLetter)))
    }

    private static func transcriptLine(_ raw: String, vtt: Bool) -> TranscriptLine {
        var line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || (vtt && (line == "WEBVTT" || line.hasPrefix("WEBVTT ") || line.hasPrefix("WEBVTT\t") || line.contains("-->"))) { return .skip }
        // Regexes cost far more than a scan: most lines have no time near their start.
        let clock = hasClock(line.prefix(90))
        // A time on a line of its own (Google Meet's "00:00:00"), or before the words.
        if clock, line.count <= 16, isTime(line.trimmingCharacters(in: CharacterSet(charactersIn: "[]()"))) { return .skip }
        // A WebVTT cue's words follow its time.
        var timed = vtt
        // Only a bracketed time or one with seconds: "10:30 works for me" is words.
        if clock, let space = line.firstIndex(of: " ") {
            let first = line[..<space], words = line[space...].trimmingCharacters(in: .whitespaces)
            let bracketed = (first.first == "[" && first.last == "]") || (first.first == "(" && first.last == ")")
            let time = bracketed ? String(first.dropFirst().dropLast()) : String(first)
            if !words.isEmpty, isTime(time), bracketed || time.filter({ $0 == ":" }).count == 2, !time.lowercased().hasSuffix("m") {
                line = words
                timed = true
            }
        }
        let bare = plain(line)
        // Patterns look only at the start of a line, so a long turn costs no more than a short one.
        if bare.hasPrefix("<v"), let match = bare.prefixMatch(of: #/<v(?:\.[^ >]+)?\s+([^>]{1,60})>/#) {
            let words = bare[match.range.upperBound...].replacingOccurrences(of: "</v>", with: "").trimmingCharacters(in: .whitespaces)
            // WebVTT's voice tag names a speaker outright.
            return .said(label: match.1.trimmingCharacters(in: .whitespaces), words: words, form: .generic, line: line)
        }
        // A name and a time on a line of their own: "Ada  0:03", "[Ada] 10:01:02", "Ada (00:01:02)", "Ada - 00:01".
        let named = hasClock(bare.prefix(90))
        if named, bare.count <= 80 {
            var tokens = bare.split(separator: " ")
            if let last = tokens.last, ["am", "pm"].contains(last.lowercased()) { tokens.removeLast() }
            if tokens.count >= 2, isTime(tokens.removeLast().trimmingCharacters(in: CharacterSet(charactersIn: "()[]:"))),
               let label = speakerLabel(tokens.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "[] -–|·"))) {
                return .said(label: label, words: "", form: isGeneric(label.lowercased()) ? .generic : .timed, line: line)
            }
        }
        // "Ada (00:01:02): words", "Ada [0:03]: words".
        if named, let open = bare.prefix(61).firstIndex(where: { $0 == "(" || $0 == "[" }),
           let close = bare[open...].prefix(16).firstIndex(where: { $0 == ")" || $0 == "]" }),
           isTime(String(bare[bare.index(after: open)..<close])) {
            let rest = bare[bare.index(after: close)...].drop { $0 == " " }
            if rest.first == ":", let label = speakerLabel(String(bare[..<open])) {
                let words = rest.dropFirst().trimmingCharacters(in: .whitespaces)
                return .said(label: label, words: words, form: isGeneric(label.lowercased()) ? .generic : .timed, line: line)
            }
        }
        // "Ada: words", or "Ada:" with the words below.
        if let colon = bare.firstIndex(of: ":"), let label = speakerLabel(String(bare[..<colon])) {
            let words = bare[bare.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !words.hasPrefix("//") else { return .text(line) }
            // "**Ada:**" alone on a line, the words below, is a speaker's heading.
            let header = words.isEmpty && line.hasPrefix("**")
            let form: LabelForm = isGeneric(label.lowercased()) ? .generic : header ? .boldHeader : timed ? .timed : .named
            return .said(label: label, words: words, form: form, line: line)
        }
        return .text(line)
    }

    /// "0:03", "00:01:02", "00:00:05.120", "10:00AM".
    private static func isTime(_ text: String) -> Bool {
        var text = Substring(text)
        if text.count > 2, ["am", "pm"].contains(text.suffix(2).lowercased()) { text = text.dropLast(2) }
        guard text.count <= 12 else { return false }
        let fraction = text.firstIndex { $0 == "." || $0 == "," }
        if let fraction {
            guard text[text.index(after: fraction)...].allSatisfy({ $0.isASCII && $0.isNumber }), fraction < text.endIndex else { return false }
        }
        let parts = text[..<(fraction ?? text.endIndex)].split(separator: ":", omittingEmptySubsequences: false)
        func digits(_ part: Substring, _ counts: ClosedRange<Int>) -> Bool {
            counts.contains(part.count) && part.allSatisfy { $0.isASCII && $0.isNumber }
        }
        return (2...3).contains(parts.count) && digits(parts[0], 1...2) && parts.dropFirst().allSatisfy { digits($0, 2...2) }
    }

    /// A clock time ("0:03", "10:01") somewhere in the text.
    private static func hasClock(_ text: Substring) -> Bool {
        let characters = Array(text)
        guard characters.count >= 4 else { return false }
        for index in 0..<(characters.count - 3) where characters[index].isNumber && characters[index + 1] == ":"
            && characters[index + 2].isNumber && characters[index + 3].isNumber { return true }
        return false
    }

    /// "Me", "Them", "Speaker 2", or a person's name.
    private static func speakerLabel(_ text: String) -> String? {
        let label = text.trimmingCharacters(in: .whitespaces)
        return isGeneric(label.lowercased()) ? label : MarkdownMeetingImport.name(label)
    }
}
