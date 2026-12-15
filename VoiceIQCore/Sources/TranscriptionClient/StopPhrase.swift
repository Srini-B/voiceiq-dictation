import Foundation

struct StopPhrase: Codable, Equatable, Sendable {
    private let words: [String]

    init?(_ phrase: String) {
        words = Self.tokens(phrase).map(Self.matchKey)
        if words.isEmpty { return nil }
    }

    // Keep the original ranges for insertion. Double quotes delimit tokens;
    // only apostrophes inside words survive tokenization.
    private static func matchKey(_ word: Substring) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
    }

    private static func tokens(_ text: String) -> [Substring] {
        var result: [Substring] = []
        var start = text.startIndex
        for i in text.indices {
            let character = text[i]
            guard character.isWhitespace || character.isPunctuation else { continue }
            let next = text.index(after: i)
            if start < i, "-'’‘/._".contains(character), next < text.endIndex,
               !text[next].isWhitespace, !text[next].isPunctuation { continue }
            if start < i { result.append(text[start..<i]) }
            start = next
        }
        if start < text.endIndex { result.append(text[start...]) }
        return result
    }

    /// Nil means no command. An empty string means the command was all we heard.
    func removingSuffix(from text: String) -> String? {
        let tokens = Self.tokens(text)
        let tail = tokens.suffix(words.count)
        guard let first = tail.first, let last = tail.last, tail.map(Self.matchKey) == words else { return nil }
        guard tokens.count > words.count else { return "" }
        var prefix = text[..<first.startIndex]
        let openers = "(“‘[{«「『（"
        let separators = ",;:-–—，、；：" + openers
        func trimSeparators() {
            while let end = prefix.last, end.isWhitespace || separators.contains(end) {
                prefix.removeLast()
            }
        }
        trimSeparators()
        // A quote after punctuation may close the body even without a gap.
        if let quote = prefix.last, quote == "\"" || quote == "'",
           let before = prefix.dropLast().last {
            let adjacentOpener = prefix.endIndex == first.startIndex && (before.isWhitespace || openers.contains(before))
            let boundary = before.isWhitespace || separators.contains(before) || ".!?…。！？".contains(before)
            if adjacentOpener || (boundary && text[last.endIndex...].contains(quote)) {
                prefix.removeLast()
                trimSeparators()
            }
        }
        return prefix.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct VoiceStop: Codable, Equatable, Sendable {
    let phrase: StopPhrase
    let body: String
}

extension DictationContext {
    /// If the recording recognizer spells the command differently, use the
    /// live text that triggered the stop instead of inserting the command.
    func withoutStopPhrase(_ text: String) -> String {
        guard let voiceStop else { return text }
        guard let body = voiceStop.phrase.removingSuffix(from: text), !body.isEmpty else { return voiceStop.body }
        return body
    }
}
