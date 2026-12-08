import Foundation
import VoiceIQSpeech

enum EnglishText {
    /// Final transcripts only. `original` is the raw decoder text.
    /// Normalization that yields nothing falls back to its input. Numbers
    /// are written by `SpokenNumbers`; it replaced NeMo inverse normalization,
    /// which read ranges and times wrongly ("nine to five" → "04:51").
    static func output(original: String, protectedTerms: [String] = []) -> LocalSpeechOutput? {
        let original = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return nil }
        let normalized = SpokenNumbers.digits(in: original, language: "en", protectedTerms: protectedTerms)
            .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? original
        return LocalSpeechOutput(original: original, normalized: normalized)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
