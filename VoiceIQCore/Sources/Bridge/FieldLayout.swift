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
/// new line there. Unknown (nil) gets only the layout's own breaks (the
/// next item of a list), as before VoiceiQ told fields apart.
public enum FieldKind: String, Codable, Sendable {
    /// One line only (a search box, a subject, an address), or a field
    /// where an inserted line break submits or sends (an iPhone field with
    /// a Send key): never a line break before the dictation.
    case singleLine
    /// A code editor or a terminal: a new line would leave a comment's
    /// marker behind or run a command, so none goes in before the dictation.
    case code
    /// A chat composer on the Mac, where the Return key sends and an
    /// inserted line break does not: the layout's own breaks only, never
    /// the new line or paragraph the writing model asked for.
    case chat
    /// A document, a note or a mail body: the dictation may start a new line
    /// or paragraph.
    case document

    /// This kind, for a field in the app `bundleID` (or on the web page
    /// `page`): a document in a chat app, or in a field where VoiceiQ
    /// presses Return after the text, is a chat; in a code editor or a
    /// terminal, code. `page` is a URL, or the host and path alone as
    /// `BrowserPageURL` reads them ("app.slack.com/client/T0").
    public func inApp(_ bundleID: String?, page: String? = nil, returnSends: Bool = false) -> FieldKind {
        guard self == .document else { return self }
        if let bundleID, Self.codeApps.contains(bundleID) || bundleID.hasPrefix("com.jetbrains.") { return .code }
        let url = page.flatMap { page in
            let start = page.prefix(8).lowercased()
            let hasScheme = start.hasPrefix("https://") || start.hasPrefix("http://")
            return URL(string: hasScheme ? page : "https://" + page)
        }
        let chat = returnSends || bundleID.map(Self.chatApps.contains) == true || url.map(Self.isChatPage) == true
        return chat ? .chat : self
    }

    /// Whether `url` is on one of `chatPages`.
    private static func isChatPage(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return chatPages.contains { page in
            let parts = page.split(separator: "/", maxSplits: 1)
            guard host == parts[0] || host.hasSuffix("." + parts[0]) else { return false }
            guard parts.count == 2 else { return true }
            let path = "/" + parts[1]
            return url.path == path || url.path.hasPrefix(path + "/")
        }
    }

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
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "com.apple.dt.Xcode", "dev.zed.Zed", "com.sublimetext.4", "com.sublimetext.3",
        "com.panic.Nova",
    ]

    /// Web chats, by host or a host it ends with. An entry with a path
    /// ("facebook.com/messages") is a chat only on that path and under it:
    /// the rest of the site has documents (a post, a profile).
    static let chatPages: Set<String> = [
        "app.slack.com", "discord.com", "web.whatsapp.com", "web.telegram.org", "teams.microsoft.com",
        "teams.live.com", "teams.cloud.microsoft", "messenger.com", "facebook.com/messages", "linkedin.com/messaging",
        "instagram.com/direct", "x.com/messages", "x.com/i/chat", "chat.google.com", "mail.google.com/chat",
        "chatgpt.com", "claude.ai", "gemini.google.com", "perplexity.ai", "messages.google.com", "ampcode.com",
    ]
}

/// Where a dictation lands relative to the lines around the cursor. A list
/// item goes on its own line, spaced like the list it joins; a paragraph that
/// follows a finished list goes after a blank line; anything that continues
/// the line before it gets a space. The writing model shapes the text; this
/// decides the gap, so it holds on every insert path whatever the model did.
public enum FieldLayout {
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
    /// first, in a document, a chat or a field of unknown kind; a field of
    /// one line, a code editor and a terminal get no line break at all. In
    /// a document, `startGap` may then start the dictation on a new line or
    /// paragraph.
    static func leadingGap(before: String, after: String, text: String, asked: LineStart, kind: FieldKind?) -> String {
        let gap = layoutGap(before: before, text: text)
        if gap.contains(where: \.isNewline) {
            guard kind == .singleLine || kind == .code else { return gap }
            return SurroundingText.needsSpace(after: before, and: text.first) ? " " : ""
        }
        guard kind == .document else { return gap }
        return startGap(before: before, after: after, text: text, asked: asked) ?? gap
    }

    /// The line break the writing model asked for, in a document, where one
    /// may go: the cursor ends a line of prose, with nothing after it on
    /// that line, and the dictation does not start lowercase; never after a
    /// comment line, which the new line would not be part of. After a
    /// finished sentence, a lead-in ("Agenda:") or a greeting that opens the
    /// field ("Hi Priya,"), the break asked for; after a sign-off line
    /// ("Thanks,"), a title (the field's one short line) or an entry of a
    /// list without markers, one line break. A paragraph is a blank line,
    /// or one line break in a field whose paragraphs are single lines.
    private static func startGap(before: String, after: String, text: String, asked: LineStart) -> String? {
        guard asked != .sameLine, let next = text.first, !next.isLowercase,
              after.drop(while: { $0 == " " || $0 == "\t" }).first.map(\.isNewline) ?? true else { return nil }
        let field = String(before.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
        let fieldLines = trimmedLines(field)
        guard let previous = field.last, !previous.isNewline, let line = fieldLines.last,
              kind(of: line) == .prose, !commentMarkers.contains(where: line.hasPrefix) else { return nil }
        let paragraph = field.contains("\n") && !field.contains("\n\n") ? "\n" : "\n\n"
        if endsSentence(line) || previous == ":" || greets(fieldLines) { return asked == .newLine ? "\n" : paragraph }
        let listed = fieldLines.dropLast().last.map { isEntry($0) || $0.hasSuffix(":") } ?? true
        return signsOff(fieldLines) || isEntry(line) && listed ? "\n" : nil
    }

    /// The start a dictation takes from the shape of the text before it,
    /// whatever the writing model wrote: the body after a greeting that
    /// opens the field ("Hi Priya,") and a sign-off ("Thanks, Arun") after
    /// a body start a new paragraph; the name under a sign-off line
    /// ("Thanks,") and the next short entry of a list without markers
    /// ("Sunscreen" under "Charger" under "Passport") a new line. Nil
    /// otherwise, and for a dictation that starts lowercase.
    public static func expectedStart(before: String, text: String) -> LineStart? {
        guard let next = text.first, !next.isLowercase else { return nil }
        let fieldLines = trimmedLines(String(before.reversed().drop(while: \.isWhitespace).reversed()))
        guard let line = fieldLines.last, !line.isEmpty, kind(of: line) == .prose else { return nil }
        if greets(fieldLines) { return .newParagraph }
        if signsOff(fieldLines) { return .newLine }
        let body = fieldLines.count > 1 || line.count > 40
        if endsSentence(line), body, isSignOff(text) { return .newParagraph }
        let entries = fieldLines.suffix(3)
        if entries.count == 3, entries.dropFirst().allSatisfy(isEntry), entries.first.map({ isEntry($0) || $0.hasSuffix(":") }) == true,
           !text.contains("\n"), isEntry(Substring(text)) { return .newLine }
        return nil
    }

    /// The field's lines with their indents taken off.
    private static func trimmedLines(_ field: String) -> [Substring] {
        lines(field).map { $0.drop { $0 == " " || $0 == "\t" } }
    }

    public static func isGreeting(_ field: String) -> Bool {
        greets(trimmedLines(field.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// The field's only line is a greeting: "Hi Priya,", "Dear team,",
    /// "Good morning,", "Good day,". "Good news," is not one.
    private static func greets(_ fieldLines: [Substring]) -> Bool {
        guard let line = fieldLines.last, line.hasSuffix(","), fieldLines.dropLast().allSatisfy(\.isEmpty) else { return false }
        let goodDay = line.range(of: #"^good\s+(?:morning|afternoon|evening|day)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        return startsWith(line, goodDay ? ["good"] : greetings, within: 4)
    }

    /// The last line is a sign-off ("Thanks,", "Best regards,") that
    /// follows a body, after a blank line.
    private static func signsOff(_ fieldLines: [Substring]) -> Bool {
        guard let line = fieldLines.last, line.hasSuffix(","), fieldLines.count > 2,
              fieldLines[fieldLines.count - 2].isEmpty else { return false }
        return startsWith(line, signOffs, within: 3)
    }

    /// Whether `line` has at most `count` words and starts with one of `words`.
    private static func startsWith(_ line: Substring, _ words: Set<String>, within count: Int) -> Bool {
        let split = line.split(separator: " ")
        return split.count <= count
            && split.first.map { words.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) } == true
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

    /// A mail's sign-off on its own: "Thanks, Arun.", "Best regards,\nMeera", "Cheers!".
    public static func isSignOff(_ text: String) -> Bool {
        text.range(of: signOff, options: .regularExpression) != nil
    }

    /// The sign-off alone, or after a comma the name it signs: one to three
    /// capitalised words. "Best to avoid this." is a sentence.
    private static let signOff = #"^(?i:thanks|thank you|many thanks|regards|best|best regards|kind regards|warm regards|warmly|cheers|sincerely|yours|love|take care)(?:[.!]?|,\s+\p{Lu}[\p{L}'’-]*\.?(?: \p{Lu}[\p{L}'’-]*\.?){0,2}[.!]?)$"#
    private static let commentMarkers = ["//", "/*", "*", "#", "--", ";", "%", "<!--"]
    private static let greetings: Set<String> = ["hi", "hello", "hey", "dear", "greetings", "hiya", "namaste", "vanakkam"]
    private static let signOffs: Set<String> = [
        "thanks", "thank", "regards", "best", "cheers", "sincerely", "warm", "warmly", "kind", "yours", "love", "many",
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
