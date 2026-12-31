import Foundation

/// Deterministic post-model replacement layer (§3.7): the dictionary's guarantee.
/// The cleanup prompt *suggests* spellings to the model; this layer *enforces* the
/// explicit wrong→right rules afterward. Longest-match-first, word-boundary,
/// case-preserving (ALL-CAPS / Title / lower propagation).
public enum ReplacementEngine {
    public struct Rule: Codable, Equatable, Sendable {
        public var wrong: String
        public var right: String

        public init(wrong: String, right: String) {
            self.wrong = wrong
            self.right = right
        }
    }

    static func protectedRanges(_ phrases: [String], in text: String) -> [Range<String.Index>] {
        phrases.flatMap { phrase -> [Range<String.Index>] in
            let pattern = "(?<!\\w)" + NSRegularExpression.escapedPattern(for: phrase) + "(?!\\w)"
            let regex = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
        }
    }

    /// Only recognition can establish that the speaker used both forms. Never
    /// infer this from the writer's answer or a previous replacement.
    static func distinctForms(_ rules: [Rule], in transcript: String) -> [String] {
        var protected = Set<String>()
        for rule in rules where !rule.wrong.isEmpty && !rule.right.isEmpty {
            guard rule.wrong.caseInsensitiveCompare(rule.right) != .orderedSame,
                  transcript.range(of: rule.wrong, options: .caseInsensitive) != nil,
                  transcript.range(of: rule.right, options: .caseInsensitive) != nil else { continue }
            let heard = protectedRanges([rule.wrong], in: transcript)
            let written = protectedRanges([rule.right], in: transcript)
            // A word inside the longer phrase isn't an independent mention,
            // even when the speaker repeats the phrase.
            let (short, long) = rule.wrong.count < rule.right.count ? (heard, written) : (written, heard)
            guard !long.isEmpty, short.contains(where: { span in !long.contains { $0.overlaps(span) } }) else { continue }
            protected.insert(rule.wrong)
            protected.insert(rule.right)
        }
        return Array(protected)
    }

    /// Compare the mentions in order, allowing changes in casing, punctuation
    /// and surrounding words (including transliteration into Roman letters).
    static func mentions(_ forms: [String], in text: String) -> [String] {
        protectedRanges(forms, in: text).sorted {
            if $0.lowerBound == $1.lowerBound { return $0.upperBound > $1.upperBound }
            return $0.lowerBound < $1.lowerBound
        }.map { text[$0].lowercased() }
    }

    /// A longer shortcut can consume a complete form, never just part of it.
    static func conflicts(_ match: Range<String.Index>, with mixed: [Range<String.Index>]) -> Bool {
        mixed.contains { span in
            span.overlaps(match) && (span == match || span.lowerBound < match.lowerBound || span.upperBound > match.upperBound)
        }
    }

    public static func apply(_ rules: [Rule], to text: String, protected: [String] = [], distinct: [String] = []) -> String {
        guard !rules.isEmpty else { return text }
        var result = text
        // Longest wrong-form first so "gemini api" wins over "gemini".
        for rule in rules.sorted(by: { $0.wrong.count > $1.wrong.count }) {
            guard !rule.wrong.isEmpty else { continue }
            // Lookarounds instead of \b: word boundaries silently never match when
            // the wrong form starts/ends with punctuation ("e.g.", "c++") (audit L21).
            let pattern = "(?<![\\w])\(NSRegularExpression.escapedPattern(for: rule.wrong))(?![\\w])"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            guard !matches.isEmpty else { continue }
            let locked = protectedRanges(protected, in: result)
            // Keep “cream” inside “ice cream”, but allow a longer shortcut
            // containing the phrase and allow explicit capitalization.
            let mixed = rule.wrong.caseInsensitiveCompare(rule.right) == .orderedSame ? [] : protectedRanges(distinct, in: result)
            for match in matches {
                guard let range = Range(match.range, in: result), !locked.contains(where: { $0.overlaps(range) }) else { continue }
                if conflicts(range, with: mixed) { continue }
                let original = String(result[range])
                result.replaceSubrange(range, with: propagateCase(from: original, to: rule.right, wrong: rule.wrong))
            }
        }
        return result
    }

    /// "KUBERNETES"→"GRPC" stays caps; "Kubernetes"→"GRPC"… follows the rule's
    /// canonical casing unless the match was ALL-CAPS or the rule carries
    /// EXPLICIT casing. A rule is explicitly cased when its right side contains
    /// uppercase (gRPC, iPhone) — or when its WRONG side does ("NPM"→"npm" is a
    /// deliberate lowercase rule; ALL-CAPS propagation would silently undo it).
    static func propagateCase(from original: String, to replacement: String, wrong: String = "") -> String {
        let hasExplicitCasing = replacement.dropFirst().contains(where: { $0.isUppercase })
            || replacement.first?.isUppercase == true
            || wrong.contains(where: { $0.isUppercase })
            || (!wrong.isEmpty && wrong.lowercased() == replacement.lowercased())
        if hasExplicitCasing {
            return replacement // dictionary term carries its own casing (gRPC, iPhone)
        }
        if original == original.uppercased(), original.count > 1 {
            return replacement.uppercased()
        }
        if original.first?.isUppercase == true {
            return replacement.prefix(1).uppercased() + replacement.dropFirst()
        }
        return replacement
    }
}
