import AppKit
import VoiceIQCore
import SwiftUI

/// The transcript beside the notes: one heading per turn with the speaker's
/// name in their own colour and the turn's start time, with search, a way into Assign speakers, and
/// Edit and Delete on each line's right-click menu.
struct MeetingTranscriptColumn: View {
    static let width: CGFloat = 340
    static let inset = NSSize(width: 14, height: 4)
    /// Marks each line's text with its segment's id, for the right-click menu.
    private static let segmentKey = NSAttributedString.Key("VoiceIQTranscriptSegment")
    private static let bodyStart = NSAttributedString.Key("VoiceIQTranscriptBodyStart")

    let meeting: MeetingMeta
    let notes: MeetingNotes?
    let transcript: [TranscriptSegment]
    let store: MeetingStore
    let meetings: [MeetingMeta]
    let replace: (TranscriptSegment, String) throws -> TranscriptSegment?
    let play: ((TimeInterval) -> Void)?
    /// Nil while the meeting is recording or being redone, which would overwrite the change.
    let edit: ((TranscriptSegment.ID, String) -> Void)?
    let delete: ((TranscriptSegment.ID) -> Void)?
    let assign: () -> Void
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var editing: TranscriptSegment?
    @State private var draft = ""
    @FocusState private var editorFocused: Bool
    @State private var deleting: TranscriptSegment?
    @State private var fixing: TranscriptWord?
    @State private var anchor = CGPoint.zero
    @State private var undo: (line: TranscriptSegment, original: String)?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: VoiceIQUI.Spacing.xs) {
                if searching {
                    TextField("Search", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .focused($searchFocused)
                        .onExitCommand(perform: closeSearch)
                } else {
                    Spacer()
                }
                Button { searching ? closeSearch() : openSearch() } label: {
                    Image(systemName: searching ? "xmark.circle.fill" : "magnifyingglass")
                }
                .help(searching ? "Close search" : "Search transcript")
                Button(action: assign) { Image(systemName: "person.2") }
                    .help("Assign speakers")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 14))
            .foregroundStyle(VQ.Colors.muted)
            .frame(height: 28)
            .padding(.horizontal, VoiceIQUI.Spacing.s)
            .padding(.top, VoiceIQUI.Spacing.s)
            if let editing, edit != nil { editor(editing) }
            if let undo, edit != nil {
                HStack {
                    Text("Spelling changed").foregroundStyle(.secondary)
                    Spacer()
                    Button("Undo") {
                        if (try? replace(undo.line, undo.original)) == nil { failed = true }
                        self.undo = nil
                    }
                    Button { self.undo = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, VoiceIQUI.Spacing.s)
            }
            if shown.isEmpty {
                Text("No matches").foregroundStyle(VQ.Colors.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // One text view for the whole transcript. A SwiftUI Text per segment with
                // selection enabled froze the window on scroll at twenty minutes of speech.
                RichTextView(text: text, inset: Self.inset, menuItems: menuItems, scrollKey: [meeting.id.uuid.uuidString, trimmedQuery], openLink: { url in
                    if let start = TimeInterval(url.lastPathComponent) { play?(start) }
                })
                .popover(isPresented: Binding(get: { fixing != nil }, set: { if !$0 { fixing = nil } }),
                         attachmentAnchor: .rect(.rect(CGRect(origin: anchor, size: CGSize(width: 1, height: 1))))) {
                    if let word = fixing {
                        WordFixPopover(word: word, names: meetings.flatMap { $0.speakerNames.values },
                                       store: store, meeting: meeting.id) { spelling, remember in
                            guard let changed = try replace(word.segment, word.replacing(with: spelling)) else { return false }
                            if remember { DictionaryStore().add(term: spelling, misspelling: word.heard) }
                            undo = remember ? nil : (changed, word.segment.text)
                            fixing = nil
                            return true
                        }
                        .id(word.id)
                    }
                }
            }
        }
        .onChange(of: meeting.id) { _, _ in editing = nil; fixing = nil; undo = nil }
        .onChange(of: edit == nil) { _, busy in if busy { fixing = nil; undo = nil } }
        .alert("Couldn’t undo this fix. Check the latest transcript.", isPresented: $failed) {}
        .confirmationDialog("Delete this line?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { segment in
            Button("Delete", role: .destructive) { delete?(segment.id) }
        }
    }

    private func menuItems(_ attributes: [NSAttributedString.Key: Any], index: Int, point: CGPoint) -> [RichTextView.MenuItem] {
        guard edit != nil, delete != nil, let id = attributes[Self.segmentKey] as? String,
              let segment = transcript.first(where: { $0.id == id }) else { return [] }
        var items: [RichTextView.MenuItem] = []
        if editing == nil, let start = attributes[Self.bodyStart] as? Int,
           let word = TranscriptWord(segment, utf16Offset: index - start) {
            items.append(.init(title: "Fix spelling…") { anchor = point; fixing = word })
        }
        return items + [
            .init(title: "Edit") { draft = segment.text; editing = segment },
            .init(title: "Delete…") { deleting = segment },
        ]
    }

    /// The line being edited, above the transcript, with its speaker and time as they are.
    private func editor(_ segment: TranscriptSegment) -> some View {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let save = {
            if !words.isEmpty, words != segment.text { edit?(segment.id, words) }
            editing = nil
        }
        return VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.xs) {
            HStack {
                Text(meeting.displayName(segment.speaker, notes: notes))
                    .font(VoiceIQUI.TypeScale.label())
                    .foregroundStyle(Color(nsColor: SpeakerPalette.color(segment.speaker, order: MeetingSpeaker.others(in: transcript))))
                Spacer()
                if let start = segment.start {
                    Text(MeetingNotesPrompt.clock(start)).font(VoiceIQUI.TypeScale.numeric()).foregroundStyle(VQ.Colors.muted)
                }
            }
            TextField("Text", text: $draft, axis: .vertical)
                .font(VoiceIQUI.TypeScale.body())
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...10)
                .focused($editorFocused)
                .onAppear { editorFocused = true }
                .onSubmit(save)
                .onExitCommand { editing = nil }
            HStack(spacing: VoiceIQUI.Spacing.xs) {
                Spacer()
                Button("Cancel") { editing = nil }
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .tint(VoiceIQUI.Colors.primaryFill)
                    .disabled(words.isEmpty)
            }
        }
        .padding(VoiceIQUI.Spacing.s)
        .background(RoundedRectangle(cornerRadius: VoiceIQUI.Radius.medium).fill(VoiceIQUI.Colors.surface))
        .padding(.horizontal, VoiceIQUI.Spacing.s)
        .padding(.vertical, VoiceIQUI.Spacing.xs)
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    private func matches(_ segment: TranscriptSegment) -> Bool {
        trimmedQuery.isEmpty
            || segment.text.localizedCaseInsensitiveContains(trimmedQuery)
            || meeting.displayName(segment.speaker, notes: notes).localizedCaseInsensitiveContains(trimmedQuery)
    }

    // As the turns show them: a lone-letter fragment is not a match on its own.
    private var shown: [TranscriptSegment] { transcript.filter { matches($0) && !MeetingSpeaker.isFragment($0.text) } }

    private func openSearch() { searching = true; searchFocused = true }
    private func closeSearch() { searching = false; query = "" }

    private var text: NSAttributedString {
        let order = MeetingSpeaker.others(in: transcript)
        let nameFont = GTFont.nsFlex(12, weight: 600), asideNameFont = GTFont.nsFlex(VQ.TypeScale.caption.size, weight: VQ.TypeScale.caption.weight)
        let body = GTFont.nsFlex(14, weight: 400)
        let time = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let hours = transcript.contains { ($0.start ?? 0) >= 3600 }
        func timestamp(_ segment: TranscriptSegment, style: NSParagraphStyle) -> NSAttributedString {
            guard let start = segment.start else { return NSAttributedString(string: "") }
            var clock = MeetingNotesPrompt.clock(start)
            if hours && start < 3600 { clock = "0:" + clock }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: time, .foregroundColor: NSColor(VQ.Colors.muted), .paragraphStyle: style, Self.segmentKey: segment.id,
            ]
            if play != nil {
                attributes[.link] = URL(string: "voiceiq-play:/\(start)")
                attributes[.toolTip] = "Play from \(clock)"
            }
            return NSAttributedString(string: clock, attributes: attributes)
        }
        let head = NSMutableParagraphStyle()
        head.paragraphSpacing = 3
        // Lines of one turn sit close; a new speaker starts after a gap.
        let line = NSMutableParagraphStyle()
        line.lineSpacing = 2
        line.paragraphSpacing = 6
        let last = line.mutableCopy() as! NSMutableParagraphStyle
        last.paragraphSpacing = 16
        // An aside is set in a little, so the run's own lines read on around it.
        let aside = line.mutableCopy() as! NSMutableParagraphStyle
        aside.firstLineHeadIndent = 12; aside.headIndent = 12
        let asideLast = last.mutableCopy() as! NSMutableParagraphStyle
        asideLast.firstLineHeadIndent = 12; asideLast.headIndent = 12
        let out = NSMutableAttributedString()
        // Grouped before the search filters, so turns apart stay apart.
        let turns = MeetingSpeaker.turns(in: transcript).flatMap { turn -> [TranscriptTurn] in
            var turn = turn
            turn.lines = turn.lines.filter { matches($0.segment) }
            guard !turn.lines.isEmpty else { return [] }
            guard turn.lines.allSatisfy(\.aside) else { return [turn] }
            // Only asides matched: each reads under its own speaker, not under someone silent (Codex).
            var own: [TranscriptTurn] = []
            for line in turn.lines {
                let plain = TranscriptTurn.Line(segment: line.segment, aside: false)
                if own.last?.speaker == line.segment.speaker { own[own.count - 1].lines.append(plain) }
                else { own.append(TranscriptTurn(speaker: line.segment.speaker, lines: [plain])) }
            }
            return own
        }
        for turn in turns {
            // The heading is the run's speaker even when search hid their first line (Codex);
            // it belongs to their first shown line, for the right-click menu and the time.
            let first = (turn.lines.first { !$0.aside } ?? turn.lines[0]).segment
            out.append(NSAttributedString(string: meeting.displayName(turn.speaker, notes: notes), attributes: [
                .font: nameFont, .foregroundColor: SpeakerPalette.color(turn.speaker, order: order), .paragraphStyle: head,
                Self.segmentKey: first.id,
            ]))
            if first.start != nil {
                out.append(NSAttributedString(string: "  ", attributes: [.font: time, .paragraphStyle: head]))
                out.append(timestamp(first, style: head))
            }
            out.append(NSAttributedString(string: "\n", attributes: [.font: nameFont, .paragraphStyle: head, Self.segmentKey: first.id]))
            for (index, entry) in turn.lines.enumerated() {
                let segment = entry.segment
                let isLast = index == turn.lines.count - 1
                let style = entry.aside ? (isLast ? asideLast : aside) : (isLast ? last : line)
                let words = NSMutableAttributedString()
                if segment.id != first.id, segment.start != nil {
                    words.append(timestamp(segment, style: style))
                    words.append(NSAttributedString(string: "  ", attributes: [.font: time, .paragraphStyle: style]))
                }
                // Someone else's short reply stays in the run under a small muted name, unlike a heading;
                // the run's speaker is named again where they go on after it.
                if entry.aside {
                    // An em space parts the name from the words, as on iPhone.
                    words.append(NSAttributedString(string: meeting.displayName(segment.speaker, notes: notes) + "\u{2003}", attributes: [
                        .font: asideNameFont, .foregroundColor: NSColor(VQ.Colors.muted),
                        .paragraphStyle: style, Self.segmentKey: segment.id,
                    ]))
                } else if turn.resumes(at: index) {
                    words.append(NSAttributedString(string: meeting.displayName(turn.speaker, notes: notes) + "  ", attributes: [
                        .font: nameFont, .foregroundColor: SpeakerPalette.color(turn.speaker, order: order),
                        .paragraphStyle: style, Self.segmentKey: segment.id,
                    ]))
                }
                // Only the words are highlighted, as the headings' names are not.
                let said = NSMutableAttributedString(string: segment.text + "\n", attributes: [
                    .font: body, .foregroundColor: entry.aside ? NSColor(VQ.Colors.muted) : NSColor.labelColor,
                    .paragraphStyle: style, Self.segmentKey: segment.id, Self.bodyStart: out.length + words.length,
                ])
                highlight(said)
                words.append(said)
                out.append(words)
            }
        }
        return out
    }

    private func highlight(_ text: NSMutableAttributedString) {
        guard !trimmedQuery.isEmpty else { return }
        let string = text.string as NSString
        var range = NSRange(location: 0, length: string.length)
        while true {
            let found = string.range(of: trimmedQuery, options: [.caseInsensitive, .diacriticInsensitive], range: range)
            guard found.location != NSNotFound else { break }
            text.addAttribute(.backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.5), range: found)
            range = NSRange(location: NSMaxRange(found), length: string.length - NSMaxRange(found))
        }
    }
}

/// A colour per speaker; see `MeetingSpeaker.colorHex`.
enum SpeakerPalette {
    static func color(_ speaker: String, order: [String]) -> NSColor {
        let pair = MeetingSpeaker.colorHex(speaker, others: order)
        return NSColor(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? pair.dark : pair.light)
        }
    }
}
