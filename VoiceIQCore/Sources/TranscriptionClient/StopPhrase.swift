import Foundation

struct StopPhrase: Codable, Equatable, Sendable {
    private let words: [String]

    init?(_ phrase: String) {
        words = Self.tokens(phrase).map { $0.lowercased() }
        if words.isEmpty { return nil }
    }

    private static func tokens(_ text: String) -> [Substring] {
        text.split { $0.isWhitespace || $0.isPunctuation }
    }

    /// Nil means no command. An empty string means the command was all we heard.
    func removingSuffix(from text: String) -> String? {
        let tail = Self.tokens(text).suffix(words.count)
        guard let first = tail.first, tail.map({ $0.lowercased() }) == words else { return nil }
        return text[..<first.startIndex].trimmingCharacters(in: .whitespacesAndNewlines)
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
