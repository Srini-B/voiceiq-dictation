import Foundation

/// Where a dictation starts relative to the text before the cursor: the
/// writing model's call (`PromptV1.fieldSection`). It travels to the insert
/// as the line breaks the written text starts with, and
/// `SurroundingText.fitted` makes the break only where the field takes it.
public enum LineStart: String, CaseIterable, Sendable {
    case sameLine = "same line", newLine = "new line", newParagraph = "new paragraph"

    /// The line breaks a written text starts with to ask for this start.
    public var prefix: String {
        switch self {
        case .sameLine: ""
        case .newLine: "\n"
        case .newParagraph: "\n\n"
        }
    }

    /// The start `text` asks for: no line break before its first word,
    /// one, or more.
    public init(of text: String) {
        let breaks = text.prefix { $0.isWhitespace }.filter(\.isNewline).count
        self = breaks == 0 ? .sameLine : breaks == 1 ? .newLine : .newParagraph
    }

    /// `text` without the line breaks that ask for a start, for an insert
    /// that cannot read the field and so makes none.
    public static func dropped(from text: String) -> String {
        LineStart(of: text) == .sameLine ? text : String(text.drop { $0.isWhitespace })
    }
}

/// What a line break does in a field, for whether a dictation may start a
/// new line there. Unknown (nil) gets only the layout's own breaks.
public enum FieldKind: String, Codable, Sendable {
    /// One line only (a search box, a subject, an address): never a line
    /// break before the dictation.
    case singleLine
    /// A code editor or a terminal: a new line would leave a comment's
    /// marker behind or run a command, so none goes in before the dictation.
    case code
    /// A chat composer, where Return sends: only the layout's own breaks
    /// (the next item of a list), never one the writing model asks for.
    case chat
    /// A document, a note or a mail body: the dictation may start a new line
    /// or paragraph.
    case document

    /// This kind, for a field in the app `bundleID` (or on the web page
    /// `page`): a document in a chat app, or in a field where VoiceiQ
    /// presses Return after the text, is a chat; in a code editor or a
    /// terminal, code.
    public func inApp(_ bundleID: String?, page: String? = nil, returnSends: Bool = false) -> FieldKind {
        guard self == .document else { return self }
        if let bundleID, Self.codeApps.contains(bundleID) || bundleID.hasPrefix("com.jetbrains.") { return .code }
        let host = page.flatMap { URL(string: $0)?.host?.lowercased() }
        let chat = returnSends || bundleID.map(Self.chatApps.contains) == true
            || host.map { host in Self.chatPages.contains { host == $0 || host.hasSuffix("." + $0) } } == true
        return chat ? .chat : self
    }

    /// Whether the layout's own line breaks (a list's next item) go in.
    var takesLayoutBreaks: Bool { self == .chat || self == .document }

    /// Mac and iPhone apps where Return sends a message.
    static let chatApps: Set<String> = [
        // Mac chat
        "com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.microsoft.teams2", "com.microsoft.teams",
        "com.apple.MobileSMS", "net.whatsapp.WhatsApp", "desktop.WhatsApp", "ru.keepcoder.Telegram",
        "org.telegram.desktop", "org.whispersystems.signal-desktop", "com.facebook.archon", "us.zoom.xos",
        "com.skype.skype", "im.riot.app", "com.openai.chat", "com.anthropic.claudefordesktop", "ai.perplexity.mac",
        // iPhone chat
        "net.whatsapp.WhatsAppSMB", "ph.telegra.Telegraph", "org.whispersystems.signal", "com.facebook.Messenger",
        "com.tinyspeck.chatlyio", "com.hammerandchisel.discord", "com.microsoft.skype.teams", "com.burbn.instagram",
        "com.anthropic.claude", "com.google.Dynamite",
    ]

    /// Code editors and terminals.
    static let codeApps: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.github.wez.wezterm",
        "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "io.alacritty",
        // Code editors
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "com.apple.dt.Xcode",
        "dev.zed.Zed", "com.sublimetext.4", "com.panic.Nova",
    ]

    /// Web chats, by host or a host it ends with.
    static let chatPages: Set<String> = [
        "app.slack.com", "discord.com", "web.whatsapp.com", "web.telegram.org", "teams.microsoft.com",
        "teams.live.com", "messenger.com", "chat.google.com", "chatgpt.com", "claude.ai", "gemini.google.com",
        "perplexity.ai", "messages.google.com",
    ]
}

/// Where a dictation lands relative to the lines around the cursor. A list
/// item goes on its own line, spaced like the list it joins; a paragraph that
/// follows a finished list goes after a blank line; anything that continues
/// the line before it gets a space. The writing model shapes the text; this
/// decides the gap, so it holds on every insert path whatever the model did.
enum FieldLayout {
    enum Line: Equatable {
        case listItem, quote, tableRow, heading, prose, blank
    }

    static func kind(of line: Substring) -> Line {
        let text = line.drop { $0 == " " || $0 == "\t" }
        guard let first = text.first else { return .blank }
        switch first {
        case ">": return .quote
        case "|": return .tableRow
        case "#":
            let hashes = text.prefix { $0 == "#" }.count
            return hashes <= 6 && text.dropFirst(hashes).first == " " ? .heading : .prose
        case "-", "*", "•", "+", "–":
            return text.dropFirst().first == " " ? .listItem : .prose
        default:
            return isOrderedMarker(text) ? .listItem : .prose
        }
    }

    /// "3. ", "12) ", "a) ", "B. ".
    private static func isOrderedMarker(_ text: Substring) -> Bool {
        let digits = text.prefix { $0.isASCII && $0.isNumber }.count
        let label = digits > 0 ? digits : (text.first.map { $0.isASCII && $0.isLetter } == true ? 1 : 0)
        guard (1...3).contains(label) else { return false }
        let rest = text.dropFirst(label)
        return [".", ")"].contains(rest.first) && rest.dropFirst().first == " "
    }

    /// What goes between the text before the cursor and the dictation: "",
    /// " ", a line break, or a blank line. The layout's own break comes
    /// first; a break the writing model `asked` for goes in only where
    /// `askedGap` allows it, in a field known to be a document. A field of
    /// one line, a code editor and a terminal get no line break at all.
    static func leadingGap(before: String, after: String, text: String, asked: LineStart, kind: FieldKind?) -> String {
        let gap = layoutGap(before: before, text: text)
        if gap.contains(where: \.isNewline) {
            guard let kind, !kind.takesLayoutBreaks else { return gap }
            return SurroundingText.needsSpace(after: before, and: text.first) ? " " : ""
        }
        guard asked != .sameLine, kind == .document else { return gap }
        return askedGap(before: before, after: after, text: text, asked: asked) ?? gap
    }

    /// The line break the writing model asked for, where one may go: the
    /// cursor ends a line of prose, with nothing after it on that line, and
    /// the dictation starts with a capital, a digit or a mark, not a
    /// lowercase continuation. After a finished sentence, a lead-in
    /// ("Agenda:"), a greeting ("Hi Priya,") or a sign-off ("Thanks,") it
    /// is the break asked for, a paragraph spaced like the field's; after a
    /// title (the field's one line) or an entry of a list without markers
    /// ("Passport" under "Charger"), one line break. Nil anywhere else, such
    /// as after a line that stops mid-sentence, and after a comment line,
    /// which the new line would not be part of.
    private static func askedGap(before: String, after: String, text: String, asked: LineStart) -> String? {
        guard let next = text.first, !next.isLowercase,
              after.drop(while: { $0 == " " || $0 == "\t" }).first.map(\.isNewline) ?? true else { return nil }
        let field = String(before.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
        let fieldLines = lines(field)
        guard let previous = field.last, !previous.isNewline,
              let line = fieldLines.last?.drop(while: { $0 == " " || $0 == "\t" }),
              kind(of: line) == .prose, !commentMarkers.contains(where: line.hasPrefix) else { return nil }
        let words = line.split(separator: " ")
        let greeting = previous == "," && words.count <= 4
            && words.first.map { greetings.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) } == true
        if endsSentence(line) || previous == ":" || greeting {
            // A field whose paragraphs are single lines gets no blank line.
            let paragraph = field.contains("\n") && !field.contains("\n\n") ? "\n" : "\n\n"
            return asked == .newLine ? "\n" : paragraph
        }
        let earlier = fieldLines.dropLast().last?.drop(while: { $0 == " " || $0 == "\t" })
        let listed = earlier.map { isEntry($0) || $0.hasSuffix(":") } ?? true
        return isEntry(line) && listed ? "\n" : nil
    }

    /// A short line that starts with a capital and ends without a mark or a
    /// word that needs more after it: a title, or an entry of a list.
    private static func isEntry(_ line: Substring) -> Bool {
        let words = line.split(separator: " ")
        guard let first = line.first, first.isUppercase || first.isNumber, (1...6).contains(words.count),
              let last = line.last, last.isLetter || last.isNumber,
              let lastWord = words.last?.lowercased() else { return false }
        return !SurroundingText.midSentenceWords.contains(lastWord) || words.count == 1
    }

    private static let commentMarkers = ["//", "/*", "*", "#", "--", ";", "%", "<!--"]
    /// First words of a greeting or a sign-off line.
    private static let greetings: Set<String> = [
        "hi", "hello", "hey", "dear", "greetings", "good", "hiya", "namaste", "vanakkam",
        "thanks", "thank", "regards", "best", "cheers", "sincerely", "warm", "warmly", "kind", "yours", "love",
    ]

    /// The layout's own gap, from the lines before the cursor and the dictation's first line.
    private static func layoutGap(before: String, text: String) -> String {
        // Spaces already typed after the last word stand in for a space, not
        // for a line break the layout needs.
        let field = String(before.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
        guard let previous = field.last, !previous.isNewline, let next = text.first else { return "" }
        let beforeLines = lines(field)
        let textLines = lines(text)
        let last = beforeLines[beforeLines.count - 1]
        let lastKind = kind(of: last), firstKind = kind(of: textLines[0])

        if firstKind != .prose, text.contains("\n") || !continuesSentence(last, into: textLines[0]) {
            guard firstKind == lastKind else { return "\n\n" }
            return gap(firstKind, from: Array(beforeLines.reversed()))
                ?? gap(firstKind, from: textLines)
                ?? defaultGap(firstKind, item: last)
        }
        if lastKind == .heading { return "\n" }
        let startsAnew = next.isUppercase || next.isNumber
        if lastKind != .prose, startsAnew, lastKind != .listItem || endsSentence(last) { return "\n\n" }
        // A greeting or lead-in ("Hi Priya,") followed by paragraphs.
        if text.contains("\n\n"), startsAnew, [",", ":"].contains(previous) { return "\n\n" }
        return SurroundingText.needsSpace(after: before, and: next) ? " " : ""
    }

    /// What goes between the dictation and the text after the cursor.
    static func trailingGap(before: String, text: String, after: String) -> String {
        let rest = String(after.drop { $0 == " " || $0 == "\t" })
        guard let next = rest.first, !next.isNewline, !text.isEmpty else { return "" }
        let textLines = lines(text), afterLines = lines(rest)
        let last = textLines[textLines.count - 1]
        let lastKind = kind(of: last), nextKind = kind(of: afterLines[0])

        if nextKind != .prose, !continuesSentence(last, into: afterLines[0]) {
            guard nextKind == lastKind else { return "\n\n" }
            return gap(nextKind, from: Array(textLines.reversed()))
                ?? gap(nextKind, from: afterLines)
                ?? defaultGap(nextKind, item: last)
        }
        // The cursor sat at the start of a line, and the dictation is a whole
        // line or paragraph of its own: keep the break the field had there.
        let lineStart = before.reversed().prefix { $0 == " " || $0 == "\t" || $0.isNewline }
        if lineStart.contains(where: \.isNewline), !next.isLowercase, lastKind != .prose || endsSentence(last) {
            return lineStart.filter(\.isNewline).count >= 2 ? "\n\n" : "\n"
        }
        return SurroundingText.needsSpace(after: before + text, and: after.first) ? " " : ""
    }

    /// An unfinished sentence followed by a number or letter label goes on
    /// ("Meet at" + "3. Then we go home"); a bullet, quote, or table row never
    /// continues a sentence.
    private static func continuesSentence(_ prose: Substring, into line: Substring) -> Bool {
        kind(of: prose) == .prose && !endsSentence(prose) && !prose.hasSuffix(":")
            && isOrderedMarker(line.drop { $0 == " " || $0 == "\t" })
    }

    private static func lines(_ text: String) -> [Substring] {
        text.split(separator: "\n", omittingEmptySubsequences: false)
    }

    /// The gap between `lines[0]`, an item of `kind`, and the nearest other
    /// item of that kind in `lines`; nil when no other item comes before
    /// something else.
    private static func gap(_ kind: Line, from lines: [Substring]) -> String? {
        var blanks = 0
        for line in lines.dropFirst() {
            switch self.kind(of: line) {
            case .blank: blanks += 1
            case kind: return blanks > 0 ? "\n\n" : "\n"
            default: return nil
            }
        }
        return nil
    }

    /// A list of sentences gets air between its items; a list of short
    /// phrases, a quote, or a table does not.
    private static func defaultGap(_ kind: Line, item: Substring) -> String {
        kind == .listItem && endsSentence(item) ? "\n\n" : "\n"
    }

    private static func endsSentence(_ line: Substring) -> Bool {
        let last = line.reversed().first { !$0.isWhitespace && !SurroundingText.closingQuotes.contains($0) }
        return last.map(SurroundingText.terminators.contains) ?? false
    }
}
