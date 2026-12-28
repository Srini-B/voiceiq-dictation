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
            if text[..<match.range.lowerBound].suffix(3).lowercased() == "as " { return String(match.0) }
            return String(match.1) + " " + match.2.lowercased() + " "
        }
        // Require the negative main clause too. A leading “If the tests
        // pass send it” has no new sentence before “send”. A stop AND a
        // following request is ambiguous: the condition could open it.
        return joined.replacing(
            #/(?i)\b((?:do not|don't|don’t|must not|should not|cannot|never) (?:[a-z]+ ){0,6}[a-z]+)(\.?) (until|unless|only when) ((?:the )?[a-z]+ (?:pass|passes|fail|fails|finish|finishes|succeed|succeeds|is ready|are ready|approve|approves|say so))(?:(?: (send|tell|give|show|let(?! alone\b)|call|notify|please|do not) (?=\w))|(?=\.(?: |$)|$))/#
        ) { match in
            let clause = String(match.1) + " " + match.3.lowercased() + " " + String(match.4)
            guard let request = match.5 else { return clause }
            guard match.2.isEmpty else { return String(match.0) }
            return clause + ". " + TidyText.capitalizingFirst(String(request)) + " "
        }
    }

    /// Corrections are separate from punctuation. Only withdraw an instruction
    /// when an explicit reversal repeats the same action and object. A change
    /// to a different action may be a second instruction, so retain both.
    static func correcting(_ text: String) -> String {
        guard !literal(text) else { return text }
        let reversed = text.replacing(
            #/(?i)(^|[.!?] )((?:do not |don['’]t )?)([a-z]+(?: [a-z]+){1,7}?)[.,]? (?:actually,? no|scratch that|no,? wait),? ((?:do not |don['’]t )?)([a-z]+(?: [a-z]+){1,7})(?=[.!?]|$)/#
        ) { match in
            guard match.2.isEmpty != match.4.isEmpty, match.3.lowercased() == match.5.lowercased() else {
                return String(match.0)
            }
            return String(match.1) + TidyText.capitalizingFirst(String(match.4) + String(match.5))
        }
        // Keep every adjacent clause, including a following negative instruction.
        return reversed.replacing(
            #/(?i)\b(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday),? no,? make that,? ((?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b(?: (?:morning|afternoon|evening|night)\b)?)(?:,? (do not|don['’]t) )?/#
        ) { match in
            guard let next = match.2 else { return String(match.1) }
            return String(match.1) + ". " + TidyText.capitalizingFirst(String(next)) + " "
        }
    }

    // For comparison only. Inflection can change without changing which
    // action was negated; the insertion retains the writer's words.
    private static let actionForms: [String: String] = {
        var forms: [String: String] = [:]
        for group in ["send sends sent sending", "delete deletes deleted deleting", "call calls called calling",
                      "pay pays paid paying", "run runs ran running", "ship ships shipped shipping",
                      "publish publishes published publishing", "deploy deploys deployed deploying",
                      "approve approves approved approving", "reject rejects rejected rejecting",
                      "pass passes passed passing", "fail fails failed failing", "wait waits waited waiting",
                      "attach attaches attached attaching", "email emails emailed emailing", "execute executes executed executing"] {
            let verbs = group.components(separatedBy: " ")
            for verb in verbs { forms[verb] = verbs[0] }
        }
        return forms
    }()

    /// Compare before optional voice/style edits. A punctuation change alone
    /// can't justify moving “not” to a different verb or dropping a condition.
    static func accepts(_ written: String, heard: String) -> Bool {
        func words(_ text: String) -> [String] {
            // Keep the unit and value. “Fifty dollars” and “$50” compare
            // alike, but neither “50” nor “$15” means the same thing.
            let expanded = text.lowercased().replacing(#/([$€£₹¥]?)([0-9]+(?:,[0-9]{3})*(?:\.[0-9]+)?)( (?:million|billion|thousand|crore|lakh)\b)?(%?)/#) { match in
                let units = ["$": "dollar", "€": "euro", "£": "pound", "₹": "rupee", "¥": "yen"]
                let value = String(match.2).replacingOccurrences(of: ",", with: "")
                let amount = value + String(match.3 ?? "")
                guard let unit = units[String(match.1)] else { return amount + (match.4.isEmpty ? "" : " percent") }
                return amount + " " + unit + (amount == "1" || unit == "yen" ? "" : "s")
            }
            // Separate the fractional part before parsing cardinals: the
            // five in “one point five million” isn't five million.
            let tokens = expanded.replacingOccurrences(of: "’", with: "'")
                .replacing(#/(\d)\.(?=\d)/#) { String($0.1) + " point " }
                .replacing(#/\b(?:indian (?=rupees?\b)|japanese (?=yen\b)|british (?=pounds?\b)|us (?=dollars?\b))/#, with: "")
                .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
            var result: [String] = []
            var index = 0
            while index < tokens.count {
                // A bounded lookahead keeps long dictations linear.
                let window = tokens[index...].prefix(24).prefix { $0 != "point" }
                if let number = ValidationGate.openingNumber(Array(window)) {
                    var value = String(number.value)
                    index += number.count
                    if index + 1 < tokens.count, tokens[index] == "point" {
                        var fraction = ""
                        let digits = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
                        var end = index + 1
                        while end < tokens.count {
                            if let digit = digits.firstIndex(of: tokens[end]) { fraction += String(digit) }
                            else if tokens[end].allSatisfy(\.isNumber) { fraction += tokens[end] }
                            else { break }
                            end += 1
                        }
                        if !fraction.isEmpty { value += "." + fraction; index = end }
                    }
                    result.append(value)
                } else {
                    // Don't equate an imperative opener with a completion
                    // report ("Delete the file" vs "Deleted the file").
                    let word = tokens[index]
                    result.append(index == 0 ? word : (actionForms[word] ?? word))
                    index += 1
                }
            }
            return result
        }
        // Ignore layout on both sides before checking clause breaks, not
        // just when comparing the words. Keep the writer's actual layout.
        let listMarker = #/(?m)^[ \t]*(?:\d+[.)]|\[\d+\]|[-*•])[ \t]+/#
        let input = heard.trimmingCharacters(in: .whitespacesAndNewlines).replacing(listMarker, with: "")
        let corrected = correcting(input)
        let output = written.trimmingCharacters(in: .whitespacesAndNewlines).replacing(listMarker, with: "")
        let questions = SpokenRepairs.askingQuestions(corrected)
        if questions.hasSuffix("?") && !output.hasSuffix("?") { return false }
        if questions.filter({ $0 == "?" }).count > output.filter({ $0 == "?" }).count { return false }

        // A stranded condition may be joined. A new sentence with its own
        // main clause (“If it fails, call me”) is not a stranded condition.
        let stranded = #/(?i)\b(?:not|never|cannot|\w+n['’]t)[.!?]\s|[.!?]\s+(?:if|until|unless|only when)\b[^,;.!?\n]*(?=[.!?]|$)/#
        let leading = #/(?i)[.!?]\s+(?:if|until|unless|only when)\b[^,;.!?\n]+,/#
        if output.ranges(of: stranded).count > corrected.ranges(of: stranded).count
            || output.ranges(of: leading).count < corrected.ranges(of: leading).count { return false }

        let source = words(corrected)
        let answer = words(output)
        if source == answer { return true }
        if source.count == answer.count && source.sorted() == answer.sorted() { return false }
        // Compare each operator against the words that survive on either
        // side. Spelling, grammar and time formatting elsewhere are free to
        // change. A moved “not” crosses a shared word even with new fillers.
        let shared = Set(source).intersection(answer)
        if questions.contains("?") && shared.isEmpty { return false }
        if source.starts(with: ["no"]) != answer.starts(with: ["no"]) { return false }
        let markers: Set<String> = ["not", "never", "cannot", "unless", "until", "if", "only", "without", "neither", "nor"]
        func scope(_ tokens: [String]) -> [String] {
            var previous = ""
            var result: [String] = []
            var needsNext = false
            for (index, token) in tokens.enumerated() {
                if markers.contains(token) || token.hasSuffix("n't") {
                    result += [previous, token]
                    // The subject alone won't distinguish “if tests pass”
                    // from “if tests fail”. Compare the local outcome too.
                    if ["if", "until", "unless", "only"].contains(token) {
                        let outcomes: Set<String> = ["pass", "fail", "approve", "reject"]
                        if let outcome = tokens[(index + 1)...].prefix(4).first(where: outcomes.contains) {
                            result.append(outcome)
                        }
                    }
                    needsNext = true
                } else if shared.contains(token) || (needsNext && actionForms[token] != nil) {
                    if needsNext { result.append(token); needsNext = false }
                    previous = token
                }
            }
            return result
        }
        let originalScope = scope(source)
        guard originalScope == scope(answer) else { return false }
        if !originalScope.isEmpty || questions.contains("?") {
            // Compare like amounts, not a time rewritten as digits elsewhere.
            let units: Set<String> = ["dollar", "dollars", "pound", "pounds", "euro", "euros", "rupee", "rupees", "yen", "percent"]
            func amounts(_ tokens: [String]) -> [[String]] {
                tokens.indices.dropFirst().compactMap { i in
                    guard units.contains(tokens[i]) else { return nil }
                    let scaled = ["million", "billion", "thousand", "crore", "lakh"].contains(tokens[i - 1])
                    let start = i - (scaled ? 2 : 1)
                    guard start >= 0, tokens[start].first?.isNumber == true else { return nil }
                    var value = tokens[start]
                    if !scaled, !value.contains("."), tokens[i] == "pounds", i + 1 < tokens.count,
                       let pence = Int(tokens[i + 1]), (10...99).contains(pence) { value += "." + String(pence) }
                    return [value, scaled ? tokens[i - 1] : "", tokens[i]]
                }
            }
            if amounts(source) != amounts(answer) { return false }
        }
        if corrected != input {
            let days: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
            if source.filter(days.contains) != answer.filter(days.contains) { return false }
        }
        // A completion report is not a transcription of an imperative.
        if let first = source.first, actionForms[first] == first || ["ignore", "answer", "please"].contains(first),
           answer.first != first { return false }
        return true
    }
}
