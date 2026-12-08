import Foundation

/// A finished on-device transcript, shaped for the dictation's language.
/// Empty decoder text gives an empty output, never nil: nil from a session
/// means the model could not run and AssemblyAI takes the recording, while
/// a decode that heard no words is an empty dictation and sends nothing.
public enum EnglishText {
    /// Final transcripts only. `original` is the raw decoder text.
    /// Normalization that yields nothing falls back to its input. Numbers
    /// are written by `SpokenNumbers`; it replaced NeMo inverse normalization,
    /// which read ranges and times wrongly ("nine to five" → "04:51").
    static func output(original: String, protectedTerms: [String] = []) -> LocalSpeechOutput {
        let original = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return LocalSpeechOutput(original: "", normalized: "") }
        let normalized = SpokenNumbers.digits(in: original, language: "en", protectedTerms: protectedTerms)
            .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? original
        return LocalSpeechOutput(original: original, normalized: normalized)
    }

    /// A finished on-device transcript in the dictation's language. English
    /// number formatting would rewrite other languages as English. With
    /// Detect, it applies when the transcript reads as English.
    public static func output(_ text: String, options: LocalSpeechOptions) -> LocalSpeechOutput {
        let language = options.language == LocalSpeechLanguage.detect.code ? LocalSpeechLanguage.detected(in: text) : options.language
        guard language?.hasPrefix("en") == true else {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return LocalSpeechOutput(original: text, normalized: text)
        }
        return output(original: text, protectedTerms: options.vocabulary.map(\.text))
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
