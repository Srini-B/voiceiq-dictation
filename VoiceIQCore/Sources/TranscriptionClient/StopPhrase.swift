import Foundation
import VoiceIQBridge

struct StopPhrase: Codable, Equatable, Sendable {
    private let words: [String]

    init?(_ phrase: String) {
        words = Self.tokens(phrase).map { $0.lowercased() }
        if words.isEmpty { return nil }
    }

    private static func tokens(_ text: String) -> [Substring] {
        var result: [Substring] = []
        var start = text.startIndex
        for i in text.indices {
            let character = text[i]
            guard character.isWhitespace || character.isPunctuation else { continue }
            let next = text.index(after: i)
            if start < i, "-'’/._".contains(character), next < text.endIndex,
               !text[next].isWhitespace, !text[next].isPunctuation { continue }
            if start < i { result.append(text[start..<i]) }
            start = next
        }
        if start < text.endIndex { result.append(text[start...]) }
        return result.flatMap { wordsInToken($0, in: text) }
    }

    private static func wordsInToken(_ token: Substring, in text: String) -> [Substring] {
        // Internal punctuation belongs to a compound or URL. Keep it intact
        // even when Foundation would split it into separate words.
        guard token.contains(where: SurroundingText.isSpaceless), !token.contains(where: \.isPunctuation) else {
            return [token]
        }
        var result: [Substring] = []
        var start = token.startIndex
        text.enumerateSubstrings(in: token.startIndex..<token.endIndex, options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            let boundary = range.lowerBound
            guard boundary > start, SurroundingText.isSpaceless(token[boundary]) else { return }
            result.append(token[start..<boundary])
            start = boundary
        }
        result.append(token[start...])
        return result
    }

    /// Nil means no command. An empty string means the command was all we heard.
    func removingSuffix(from text: String) -> String? {
        let tokens = Self.tokens(text)
        let tail = tokens.suffix(words.count)
        guard let first = tail.first, tail.map({ $0.lowercased() }) == words else { return nil }
        guard tokens.count > words.count else { return "" }
        var prefix = text[..<first.startIndex]
        while let last = prefix.last {
            if last == "\"" || last == "'" {
                if let before = prefix.dropLast().last, !before.isWhitespace, !",;:-–—([{".contains(before) { break }
            } else if !last.isWhitespace && !",;:-–—(“‘[{«，、；：「『（".contains(last) { break }
            prefix.removeLast()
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
