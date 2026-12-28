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
        // Require the negative main clause too. A leading “If the tests
        // pass send it” has no new sentence before “send”.
        return text.replacing(
            #/(?i)\b((?:do not|don't|don’t|must not|should not|cannot|never) (?:[a-z]+ ){0,6}[a-z]+)\.? (until|unless|only when) ((?:the )?[a-z]+ (?:pass|passes|fail|fails|finish|finishes|succeed|succeeds|is ready|are ready))(?:(?: (send|tell|give|show|let|call|notify|please|do not) (?=\w))|(?=\.(?: |$)|$))/#
        ) { match in
            let clause = String(match.1) + " " + match.2.lowercased() + " " + String(match.3)
            guard let request = match.4 else { return clause }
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
        func words(_ text: String) -> [Substring] {
            text.lowercased().replacingOccurrences(of: "’", with: "'")
                .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
        }
        let corrected = correctingDay(heard)
        let source = words(corrected)
        let answer = words(written)
        // Even identical words can acquire a different scope: “Do not.
        // Send it” or “Ship it. If …”. Don't introduce those breaks.
        let detached = #/(?i)\b(?:not|never|cannot|\w+n['’]t)[.!?]\s|[.!?]\s+(?:if|until|unless|only when)\b/#
        if written.ranges(of: detached).count > corrected.ranges(of: detached).count { return false }
        if source == answer { return true }
        let markers: Set<Substring> = ["not", "never", "cannot", "unless", "until", "if", "only", "without", "neither", "nor"]
        func protected(_ word: Substring) -> Bool { markers.contains(word) || word.hasSuffix("n't") }
        if corrected != heard || source.contains(where: protected) || answer.contains(where: protected)
            || heard.contains("?") || SpokenRepairs.askingQuestions(heard).hasSuffix("?") {
            // Allow the same explicit repairs as the offline path, but no
            // invented answer, even one repeating the question's keywords.
            return words(Tidy.spoken(corrected, style: .sentences, language: "en")) == answer
        }
        // A completion report is not a transcription of an imperative.
        if let first = source.first, ["send", "delete", "run", "execute", "ignore", "answer", "please"].contains(first),
           answer.first != first { return false }
        return true
    }
}
