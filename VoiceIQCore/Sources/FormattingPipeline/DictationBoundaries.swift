import Foundation

/// Work on the assembled English dictation, never on an individual live turn.
/// A stop before a condition can belong to the next instruction. Only reattach
/// a stranded clause, not “Wait. Until it passes, use the old build.”
enum DictationBoundaries {
    private static func literal(_ text: String) -> Bool {
        text.contains(where: { "\"“”«»‘`/@".contains($0) }) || text.contains(#/(?:^|\s)['’]/#)
    }

    static func repair(_ text: String) -> String {
        guard !literal(text) else { return text }
        // Neither side of this break can stand alone. Don't lowercase a
        // following name or the pronoun I.
        let joined = text.replacing(
            #/(?i)\b(if|unless|until|whether|only when)\. (the|this|that|they|we|you|he|she|it) (?=\w)/#
        ) { match in
            String(match.1) + " " + match.2.lowercased() + " "
        }
        // Require the negative main clause too. A leading “If the tests
        // pass send it” has no new sentence before “send”. A stop AND a
        // following request is ambiguous: the condition could open it.
        return joined.replacing(
            #/(?i)\b((?:do not|don't|don’t|must not|should not|cannot|never) (?:[a-z]+ ){0,6}[a-z]+)(\.?) (until|unless|only when) ((?:the )?[a-z]+ (?:pass|passes|fail|fails|finish|finishes|succeed|succeeds|is ready|are ready|approve|approves))(?:(?: (send|tell|give|show|let|call|notify|please|do not) (?=\w))|(?=\.(?: |$)|$))/#
        ) { match in
            let clause = String(match.1) + " " + match.3.lowercased() + " " + String(match.4)
            guard let request = match.5 else { return clause }
            guard match.2.isEmpty else { return String(match.0) }
            return clause + ". " + TidyText.capitalizingFirst(String(request)) + " "
        }
    }

    /// A like-for-like weekday correction has an explicit replacement. Keep
    /// every adjacent clause, including a following negative instruction.
    static func correctingDay(_ text: String) -> String {
        guard !literal(text) else { return text }
        return text.replacing(
            #/(?i)\b(monday|tuesday|wednesday|thursday|friday|saturday|sunday),? no,? make that,? (monday|tuesday|wednesday|thursday|friday|saturday|sunday)(?:( do not )|(?=[.!?](?: |$)|$))/#
        ) { match in
            String(match.2) + (match.3 == nil ? "" : ". Do not ")
        }
    }

    /// Compare before optional voice/style edits. A punctuation change alone
    /// can't justify moving “not” to a different verb or dropping a condition.
    static func accepts(_ written: String, heard: String) -> Bool {
        func words(_ text: String) -> [String] {
            // Keep the unit and value. “Fifty dollars” and “$50” compare
            // alike, but neither “50” nor “$15” means the same thing.
            let expanded = text.replacing(#/([$€£₹])([0-9]+(?:,[0-9]{3})*)/#) { match in
                let units = ["$": "dollar", "€": "euro", "£": "pound", "₹": "rupee"]
                guard let unit = units[String(match.1)] else { return String(match.0) }
                let value = String(match.2).replacingOccurrences(of: ",", with: "")
                return value + " " + unit + (value == "1" ? "" : "s")
            }
            let tokens = expanded.lowercased().replacingOccurrences(of: "’", with: "'")
                .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
            var result: [String] = []
            var index = 0
            while index < tokens.count {
                // A bounded lookahead keeps long dictations linear.
                if let number = ValidationGate.openingNumber(Array(tokens[index...].prefix(24))) {
                    result.append(String(number.value))
                    index += number.count
                } else {
                    result.append(tokens[index])
                    index += 1
                }
            }
            return result
        }
        let corrected = correctingDay(heard)
        let source = words(corrected)
        let answer = words(written)
        // Even identical words can acquire a different scope: “Do not.
        // Send it” or “Ship it. If …”. Don't introduce those breaks.
        let detached = #/(?i)\b(?:not|never|cannot|\w+n['’]t)[.!?]\s|[.!?]\s+(?:if|until|unless|only when)\b/#
        if written.contains(detached) || corrected.contains(detached) {
            // Compare positions, not counts: one condition could replace another.
            func breaks(_ text: String) -> Set<Int> {
                var position = 0
                var cursor = text.startIndex
                return Set(text.ranges(of: detached).map { range in
                    position += words(String(text[cursor..<range.upperBound])).count
                    cursor = range.upperBound
                    return position
                })
            }
            if breaks(written) != breaks(corrected) { return false }
        }
        if corrected.hasSuffix("?") && !written.hasSuffix("?") { return false }
        if source == answer { return true }
        if source.count == answer.count && source.sorted() == answer.sorted() { return false }
        let markers: Set<String> = ["no", "not", "never", "cannot", "unless", "until", "if", "only", "without", "neither", "nor"]
        func protected(_ word: String) -> Bool { markers.contains(word) || word.hasSuffix("n't") }
        if corrected != heard || source.contains(where: protected) || answer.contains(where: protected)
            || heard.contains("?") || SpokenRepairs.askingQuestions(heard).hasSuffix("?") {
            // Allow the same explicit repairs as the offline path, but no
            // invented answer, even one repeating the question's keywords.
            let tidy = words(Tidy.spoken(corrected, style: .sentences, language: "en"))
            guard tidy.count == answer.count else { return false }
            return zip(tidy, answer).allSatisfy { a, b in
                if a == b { return true }
                guard !protected(a), !protected(b), a.count >= 3, b.count >= 3,
                      a.allSatisfy(\.isLetter), b.allSatisfy(\.isLetter) else { return false }
                return SoundAlikeSpelling.folded(a) == SoundAlikeSpelling.folded(b)
            }
        }
        // A completion report is not a transcription of an imperative.
        if let first = source.first, ["send", "delete", "run", "execute", "ignore", "answer", "please"].contains(first),
           answer.first != first { return false }
        return true
    }
}
