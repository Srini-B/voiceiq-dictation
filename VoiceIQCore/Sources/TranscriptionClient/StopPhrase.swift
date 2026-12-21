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
    func removingSuffix(from text: String, confirmedBody: String? = nil) -> String? {
        let tokens = Self.tokens(text)
        let tail = tokens.suffix(words.count)
        guard let first = tail.first, let last = tail.last else { return nil }
        let heard = tail.map(Self.matchKey)
        if heard != words {
            // Only after a confirmed voice stop, tolerate a single spelling
            // edit in a multiword command ("Finnish now" for "finish now").
            guard let confirmedBody, words.count > 1,
                  tokens.count >= Self.tokens(confirmedBody).count + words.count else { return nil }
            let differences = zip(words, heard).filter { $0 != $1 }
            guard differences.count == 1, let (expected, actual) = differences.first,
                  (5...64).contains(expected.count), abs(expected.count - actual.count) <= 1,
                  SpokenWords.distance(expected, actual) == 1 else { return nil }
        }
        guard tokens.count > words.count else { return "" }
        var prefix = text[..<first.startIndex]
        var closing = text[last.endIndex...]
        let openers = "(“‘[{«「『（"
        while let mark = prefix.last {
            if mark == "\"" || mark == "'" {
                if let match = closing.firstIndex(of: mark) {
                    let body = prefix.dropLast()
                    guard Self.canOpen(mark, after: body.last), !Self.hasOpenQuote(mark, in: body) else { break }
                    closing = closing[closing.index(after: match)...]
                } else {
                    guard prefix.endIndex == first.startIndex, let before = prefix.dropLast().last,
                          before.isWhitespace || openers.contains(before) else { break }
                }
            } else if !mark.isWhitespace && !openers.contains(mark) { break }
            prefix.removeLast()
        }
        return prefix.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Measurements and possessives don't open a quotation.
    private static func canOpen(_ mark: Character, after previous: Character?) -> Bool {
        previous?.isNumber != true && !(mark == "'" && previous?.isLetter == true)
    }

    private static func hasOpenQuote(_ mark: Character, in body: Substring) -> Bool {
        var open = false
        for i in body.indices where body[i] == mark {
            let before = body[..<i].last
            if !open && !canOpen(mark, after: before) { continue }
            if mark == "'", before?.isLetter == true,
               body[body.index(after: i)...].first?.isLetter == true { continue }
            open.toggle()
        }
        return open
    }
}

struct VoiceStop: Codable, Equatable, Sendable {
    let phrase: StopPhrase
    let body: String
}

extension DictationContext {
    /// Gemini confirms individual turns only. A mismatched recording suffix
    /// must not replace the recording with a possibly shorter live body.
    func withoutStopPhrase(_ text: String, recordingProvider: CloudProvider? = nil) -> String {
        guard let voiceStop else { return text }
        if recordingProvider == .gemini {
            return voiceStop.phrase.removingSuffix(from: text, confirmedBody: voiceStop.body) ?? text
        }
        guard let body = voiceStop.phrase.removingSuffix(from: text), !body.isEmpty else { return voiceStop.body }
        return body
    }
}
