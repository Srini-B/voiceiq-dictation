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
        "gonna": "going to", "lemme": "let me",
        "yeah": "yes", "yep": "yes", "nope": "no",
    ]

    // Consume quoted and literal spans before looking for prose. An unmatched
    // opener protects the rest, including subsequent lines.
    private static let spans = try! NSRegularExpression(pattern: [
        #"(?s)(`++|~{3,}+).*?(?:\1|\z)"#,
        #""(?:\\.|[^"\\])*(?:"|\z)|“[^”]*(?:”|\z)|«[^»]*(?:»|\z)|「[^」]*(?:」|\z)"#,
        #"(?<![\p{L}\p{N}])['‘].*?(?:['’](?![\p{L}\p{N}])|\z)"#,
        #"(?<!\S)(?<word>[a-zA-Z]+(?:['’][a-zA-Z]+)?)(?=[,.!?;:…]*+(?:\s|\z))"#,
    ].joined(separator: "|"))

    private static let codeLine = try! NSRegularExpression(pattern:
        #"(?m)^(?:\t| {4}|>|\s*(?://|\$ |# |import |from |return |echo |def |func |let |var |const ))[^\n]*|^[^\n]*[{}=;<>][^\n]*"#)

    static func apply(to text: String, protected: [String]) -> String {
        func key(_ word: String) -> String { word.lowercased().replacingOccurrences(of: "’", with: "'") }
        let locked = Set(protected.flatMap { phrase in
            key(phrase).split { !$0.isLetter && $0 != "'" }.map(String.init)
        })
        let full = NSRange(text.startIndex..., in: text)
        let code = codeLine.matches(in: text, range: full)
        var result = text
        for match in spans.matches(in: text, range: full).reversed() {
            guard let range = Range(match.range(withName: "word"), in: text) else { continue }
            let word = String(text[range])
            let token = key(word)
            guard let expansion = expansions[token], !locked.contains(token),
                  word.dropFirst().allSatisfy({ !$0.isUppercase }),
                  !code.contains(where: { NSLocationInRange(match.range.location, $0.range) }) else { continue }
            if token.hasSuffix("n't") {
                let tail = text[range.upperBound...]
                if tail.first(where: { $0.isNewline || ".!?;:".contains($0) }) == "?" { continue }
                let next = tail.drop(while: { $0.isWhitespace && !$0.isNewline }).prefix(while: \.isLetter)
                if next.first?.isUppercase == true || ["i", "you", "we", "they", "he", "she", "it", "there"].contains(next.lowercased()) {
                    continue
                }
            }
            let replacement = word.first?.isUppercase == true ? expansion.prefix(1).uppercased() + expansion.dropFirst() : expansion
            result.replaceSubrange(range, with: replacement)
        }
        return result
    }
}
