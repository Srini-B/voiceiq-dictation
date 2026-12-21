import Foundation

/// Only the writer's finished prose changes. Never reconstruct its numbers,
/// punctuation, layout or spelling from the raw transcript.
enum NeutralVoice {
    private static let expansions = [
        "i'm": "I am", "i've": "I have", "i'll": "I will",
        "we're": "we are", "we've": "we have", "we'll": "we will",
        "you're": "you are", "you've": "you have", "you'll": "you will",
        "they're": "they are", "they've": "they have", "they'll": "they will",
        "isn't": "is not", "aren't": "are not", "don't": "do not", "doesn't": "does not",
        "didn't": "did not", "can't": "cannot", "won't": "will not", "haven't": "have not",
        "hasn't": "has not", "wouldn't": "would not", "couldn't": "could not", "shouldn't": "should not",
        "gonna": "going to", "lemme": "let me", "yeah": "yes", "yep": "yes", "nope": "no",
    ]

    // Consume literal spans first. A plural possessive or abbreviated year
    // is not the start of a single-quoted passage.
    private static let spans = try! NSRegularExpression(pattern: [
        #"(?s)(`++|~{3,}+).*?(?:\1|\z)"#,
        #""(?:\\.|[^"\\])*(?:"|\z)|“[^”]*(?:”|\z)|«[^»]*(?:»|\z)|「[^」]*(?:」|\z)"#,
        // Prefer a clear closing mark over a possible plural possessive. If all
        // candidates look possessive, stop at the first instead of swallowing prose.
        #"(?<!\w)['‘](?:[^'‘]++|(?<=\w)'(?=\w)|(?<=[sS])'(?=\s))*(?!(?<=[sS])'\s)'(?!\w)"#,
        // Without a clear closer, a decade or clipping is prose, not a
        // quotation ending at a later possessive (the parents' house).
        #"(?<!\w)['‘](?i:\d\ds|til|em|cause|bout|round)\b"#,
        #"(?<!\w)['‘](?:[^'‘]++|(?<=\w)'(?=\w))*'(?!\w)"#,
        // Only treat a two-digit opener as a year when there is no closing quote.
        #"(?s)(?<!\w)['‘](?!\d\d[sS]?\b).*?\z"#,
        #"(?i:\b[a-z][a-z0-9+.-]*://|\bwww\.|\b[\w.'+-]++@|\b[\w-]+\.[\w-]+/)\S*"#,
        #"(?<![^\s(\[—–])(?<word>[a-zA-Z][a-z]*+'[a-z]++|[Gg]onna|[Ll]emme|[Yy]eah|[Yy]ep|[Nn]ope)(?=[,.!?;:…]*+(?:\s|[)\]—–]|\z))"#,
    ].joined(separator: "|"))

    private static let subjects: Set<String> = ["i", "you", "we", "they", "he", "she", "it", "this", "that", "these", "those"]

    private static func fits(_ token: String, before: Substring, after: Substring) -> Bool {
        let prefix = before.reversed().drop(while: { $0 == " " || $0 == "\t" })
        let previous = String(prefix.prefix(while: { $0.isLetter || $0 == "'" }).reversed()).lowercased()
        if token.hasSuffix("n't") {
            // Require a subject before the verb. Never infer sentence boundaries
            // from periods or colons in abbreviations, amounts, times or domains.
            return subjects.contains(previous) && !after.prefix(while: { !$0.isNewline }).contains("?")
        }
        switch token {
        case "gonna":
            return ["am", "are", "is", "was", "were", "i'm", "we're", "you're", "they're", "he's", "she's", "it's"].contains(previous)
                && after.first == " " && after.drop(while: { $0 == " " }).first?.isLowercase == true
        case "lemme", "yeah", "yep", "nope":
            guard prefix.first.map({ $0.isNewline || ".!?".contains($0) }) ?? true else { return false }
            if token == "lemme" {
                let verb = after.drop(while: { $0 == " " }).prefix(while: \.isLetter)
                return ["ask", "call", "check", "get", "know", "look", "see", "send", "show", "tell", "try"].contains(String(verb))
            }
            guard after.hasPrefix(", ") else { return false }
            let subject = after.dropFirst(2).prefix(while: \.isLetter)
            return subjects.contains(subject.lowercased())
        default:
            return true
        }
    }

    static func apply(to text: String, protected: [String]) -> String {
        // Both apostrophes occupy one UTF-16 unit. Match on the folded copy,
        // but edit the original so untouched typography survives.
        let folded = text.replacingOccurrences(of: "’", with: "'")
        let phrases = protected.map { $0.replacingOccurrences(of: "’", with: "'") }.filter { !$0.isEmpty }
        let locked = ReplacementEngine.protectedRanges(phrases, in: folded)
        var result = text
        for match in spans.matches(in: folded, range: NSRange(folded.startIndex..., in: folded)).reversed() {
            let span = match.range(withName: "word")
            guard let range = Range(span, in: folded), !locked.contains(where: { $0.overlaps(range) }),
                  let target = Range(span, in: result) else { continue }
            let word = folded[range]
            let token = word.lowercased()
            guard var expansion = expansions[token],
                  fits(token, before: folded[..<range.lowerBound], after: folded[range.upperBound...]) else { continue }
            if word.first?.isUppercase == true && word.first != "I" {
                let previous = folded[..<range.lowerBound].last { $0.isNewline || (!$0.isWhitespace && !"([".contains($0)) }
                if let previous, !previous.isNewline, !".!?".contains(previous) { continue }
                expansion = expansion.prefix(1).uppercased() + expansion.dropFirst()
            }
            result.replaceSubrange(target, with: expansion)
        }
        return result
    }
}
