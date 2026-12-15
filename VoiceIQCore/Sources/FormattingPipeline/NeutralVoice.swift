import Foundation

/// Only the writer's finished prose changes. Never reconstruct its numbers,
/// punctuation, layout or spelling from the raw transcript.
enum NeutralVoice {
    private static let expansions = [
        "i'm": "I am", "i've": "I have", "i'll": "I will",
        "we're": "we are", "we've": "we have", "we'll": "we will",
        "you're": "you are", "you've": "you have", "you'll": "you will",
        "they're": "they are", "they've": "they have", "they'll": "they will",
    ]

    // Consume quoted and literal spans before looking for prose. An unmatched
    // opener protects the rest, including subsequent lines.
    private static let spans = try! NSRegularExpression(pattern: [
        #"(?s)(`++|~{3,}+).*?(?:\1|\z)"#,
        #""(?:\\.|[^"\\])*(?:"|\z)|“[^”]*(?:”|\z)|«[^»]*(?:»|\z)|「[^」]*(?:」|\z)"#,
        #"(?i:\b[a-z][a-z0-9+.-]*://|\bwww\.|\b[\w.'+-]++@|\b[\w-]+\.[\w-]+/)\S*"#,
        #"(?<![^\s(\[—–])(?<word>[a-zA-Z][a-z]*+'[a-z]++)(?=[,.!?;:…]*+(?:\s|[)\]—–]|\z))"#,
    ].joined(separator: "|"))

    static func apply(to text: String, protected: [String]) -> String {
        // Both apostrophes occupy one UTF-16 unit. Match on the folded copy,
        // but edit the original so untouched typography survives.
        let folded = text.replacingOccurrences(of: "’", with: "'")
        let phrases = protected.map { $0.replacingOccurrences(of: "’", with: "'") }.filter { $0.contains("'") }
        let locked = ReplacementEngine.protectedRanges(phrases, in: folded)
        var result = text
        for match in spans.matches(in: folded, range: NSRange(folded.startIndex..., in: folded)).reversed() {
            let span = match.range(withName: "word")
            guard let range = Range(span, in: folded), !locked.contains(where: { $0.overlaps(range) }),
                  let original = Range(span, in: text) else { continue }
            let word = folded[range]
            guard var expansion = expansions[word.lowercased()] else { continue }
            if word.first?.isUppercase == true {
                let previous = folded[..<range.lowerBound].last { $0.isNewline || (!$0.isWhitespace && !"([".contains($0)) }
                if let previous, !previous.isNewline, !".!?".contains(previous) { continue }
                expansion = expansion.prefix(1).uppercased() + expansion.dropFirst()
            }
            result.replaceSubrange(original, with: expansion)
        }
        return result
    }
}
