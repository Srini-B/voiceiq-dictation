import Foundation

/// Work on the assembled English dictation, never on an individual live turn.
/// A stop before a condition can belong to the next instruction. Only reattach
/// a stranded clause, not “Wait. Until it passes, use the old build.”
enum DictationBoundaries {
    private static func literal(_ text: String) -> Bool {
        text.contains(where: { "\"“”«»‘`/@".contains($0) }) || text.contains(#/(?:^|\s)['’]/#)
            || text.contains(#/(?i)\b(?:open quote|close quote|unquote)\b/#)
    }

    static func repair(_ text: String) -> String {
        guard !literal(text) else { return text }
        // Neither side of this break can stand alone. Don't lowercase a
        // following name or the pronoun I.
        let joined = text.replacing(
            #/(?i)\b(if|unless|until|whether|only when)\. (the|this|that|they|we|you|he|she|it) (?=\w)/#
        ) { match in
            if text[..<match.range.lowerBound].suffix(4).contains(#/(?i)\bas $/#) { return String(match.0) }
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

    private static let timing = SpokenRepairs.weekdays.union(["at", "before", "after", "on", "by", "in", "around", "until",
        "now", "later", "next", "this", "morning", "afternoon", "evening", "night", "am", "pm", "o'clock",
        "minute", "minutes", "hour", "hours", "day", "days", "week", "weeks", "half", "quarter", "past", "to"])

    private static let nameEnds: Set<String> = [
        "if", "unless", "when", "because", "since", "so", "as", "while", "once",
        "then", "instead", "please", "about", "regarding", "for", "with", "without", "via", "using", "from",
        "that", "whether", "what", "where", "why", "how", "which", "who", "but", "thanks", "thank",
        "the", "a", "an", "these", "those", "my", "your", "his", "her", "our", "their"
    ]

    // “Call ASAP” changes when, not whom. “Email her manager” needs the
    // preceding name. Apply the same exclusions to local and writer repairs.
    static func possibleName(_ word: Substring) -> Bool {
        let first = word.lowercased()
        guard word.first?.isUppercase == true, !Hesitations.removing(from: String(word)).isEmpty,
              !timing.contains(first), !nameEnds.contains(first), ValidationGate.openingNumber([first]) == nil else { return false }
        return !["hers", "him", "them", "theirs", "it", "its", "both", "all", "same", "also", "just", "only", "not",
                 "noon", "midnight", "early", "late", "again", "back", "soon", "over", "through", "into", "and", "or",
                 "right", "during", "asap", "immediately", "directly", "straight", "first", "sometime", "collect",
                 "no", "never", "me", "us", "you", "instead", "everyone", "someone"].contains(first)
    }

    /// A repeated contact instruction can replace its recipient. Start at a
    /// clause boundary so “Do not call Priya” never loses its negation, and
    /// stop at the replacement so a condition after the name survives.
    private static func correctingRecipient(_ text: String, onCorrection: (String, [String], String) -> Void) -> String {
        var result = ""
        var cursor = text.startIndex
        for start in text.matches(of: #/(?i)(?:^|[.!?,;]\s+|\n\s*)(call|email|text|message|ask|notify|invite|add) /#) {
            guard start.range.lowerBound >= cursor else { continue }
            let action = start.1.lowercased()
            var next = start.range.upperBound
            var withdrawn: [String] = []
            // Leave the new name in the input: it may itself be withdrawn.
            while let step = text[next...].prefixMatch(of: #/(?i)(\p{L}+(?:[-'’]\p{L}+)*)[.,]? no,? wait[.,]? (\p{L}+)(,?)[ \t]+/#),
                  step.2.lowercased() == action {
                var target = step.range.upperBound
                while let filler = text[target...].prefixMatch(of: #/(\p{L}+)[,.…]*[ \t]+/#),
                      Hesitations.removing(from: String(filler.1)).isEmpty {
                    target = filler.range.upperBound
                }
                guard step.3.isEmpty || target != step.range.upperBound,
                      let name = text[target...].prefixMatch(of: #/\p{L}+(?:[-'’]\p{L}+)*(?=$|[.!?,;\s])/#),
                      possibleName(name.0) else { break }
                withdrawn.append(step.1.lowercased().replacingOccurrences(of: "’", with: "'"))
                next = target
            }
            if !withdrawn.isEmpty {
                let name = text[next...].prefix { $0.isLetter || "-'’".contains($0) }
                onCorrection(action, withdrawn, name.lowercased().replacingOccurrences(of: "’", with: "'"))
                result += text[cursor..<start.range.upperBound]
                cursor = next
            }
        }
        return result + text[cursor...]
    }

    /// A change to a different action may be a second instruction, so retain both.
    static func correcting(_ text: String, onCorrection: (String, [String], String) -> Void = { _, _, _ in }) -> String {
        guard !literal(text) else { return text }
        let reversed = correctingRecipient(text, onCorrection: onCorrection).replacing(
            #/(?i)(^|[.!?] )((?:do not |don['’]t )?)([a-z]+(?: [a-z]+){1,7}?)[.,]? (?:actually,? no|scratch that|no,? wait)[.,]? ((?:do not |don['’]t )?)([a-z]+(?: [a-z]+){1,7})(?=[.!?]|$)/#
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

    private static let imperatives: Set<String> = ["ignore", "answer", "please", "archive", "forward", "merge", "cancel", "save", "open", "close",
        "share", "review", "book", "schedule", "update", "create", "remove", "ask", "tell", "notify", "invite", "remind", "reply",
        "text", "message", "ping", "contact", "dial", "copy", "move", "rename", "install", "start", "stop", "record", "check",
        "submit", "fix", "upload", "add", "write", "give", "assign", "deliver", "transfer", "push", "revert", "restart", "print", "sign", "build", "test"]

    // Only a veto. Compare the whole utterance before a field restart can
    // hide “Send”, and before resolving corrections or folding verb tense.
    static func requiresTranscript(_ text: String, candidate: String, before: String) -> Bool {
        let actions = imperatives.union(actionForms.values).union(["meet", "use", "walk", "take", "reach", "count", "set", "order",
            "increase", "reduce", "quote", "watch", "skip", "keep", "let", "spend", "exceed", "show", "make", "cc", "bcc"])
        let source = text.lowercased()
        let field = before.lowercased().split(whereSeparator: \.isWhitespace).last
        if let field, field != "please", actions.contains(String(field)) { return true }
        func content(_ value: String) -> [Substring] {
            value.matches(of: #/[\p{L}\p{M}\p{N}]+|[\p{S}%]/#).map { $0.0 }
        }
        let said = content(source), proposed = content(candidate.lowercased())
        guard said != proposed else { return false }
        if !PromptV1.spelledWords(text).isEmpty || source.contains(#/\b(?:spelled|(?:with|without) (?:a|an|the) [a-z]\b)/#) { return true }
        // Direct objects include pronouns and multiword names, even without capitals.
        let recipient = #/\b(?:send|forward|give|assign|deliver|transfer|copy|write)\s+(?:me|us|you|him|her|them|[\p{L}'’-]+(?: [\p{L}'’-]+){0,2} (?:this|that|these|those|the|a|an|my|your|our|their))\b/#
        if source.contains(recipient) {
            // Allow the local repeat cleanup only when it drops one duplicate opener.
            return said.count < 2 || said[0] != said[1] || !said.dropFirst().elementsEqual(proposed)
                || SpokenDisfluencies.removing(from: text).lowercased() != candidate.lowercased()
        }
        guard said.contains(where: { actions.contains(String($0)) }) else { return false }
        // Check for a reply anywhere, not just at the start of the first sentence.
        if proposed.starts(with: said), proposed.dropFirst(said.count).contains(where: { $0.first?.isLetter == true }) { return true }
        let reply = #/\b(?:i|we|done|finished|completed|sure|happy to help|glad to help|[a-z]+ed|sent|wrote|gave|built|ran)\b/#
        // Lists and greetings can move an existing “I” or “we” across a
        // paragraph break. Still reject added pronouns or reordered replies.
        let answer = candidate.lowercased()
        var spoken = source.matches(of: reply).map { $0.0 }[...]
        for word in answer.matches(of: reply) {
            guard let index = spoken.firstIndex(of: word.0) else { return true }
            spoken = spoken[spoken.index(after: index)...]
        }
        // An earlier “sent” cannot vouch for “send” becoming “sent” later.
        // A period inside a decimal or “p.m.” doesn't start a new sentence.
        let boundary = #/[!?;\n]+|\.(?=\s|$)/#
        let sentences = source.split(separator: boundary)
        for (i, sentence) in answer.split(separator: boundary).enumerated() {
            let replies = sentence.matches(of: reply).filter { $0.0 != "i" && $0.0 != "we" }
            if replies.isEmpty { continue }
            guard sentences.indices.contains(i) else { return true }
            var prior = sentences[i].matches(of: reply).map { $0.0 }[...]
            for word in replies {
                guard let index = prior.firstIndex(of: word.0) else { return true }
                prior = prior[prior.index(after: index)...]
            }
        }
        return false
    }

    // Match the complete, unshortened transcript. A cue alone never grants
    // permission to change a name, an instruction or an adjoining clause.
    static func markedCorrection(_ text: String, candidate: String) -> Bool? {
        guard let cue = text.firstMatch(of: #/(?i), (no(?: wait)?|actually|i mean|sorry|scratch that|wait), /#) else { return nil }
        let left = text[..<cue.range.lowerBound], right = text[cue.range.upperBound...]
        let reference = #/(?i)\b(?:he|she|they|him|her|them|his|hers|their|theirs|both|former|latter)\b/#
        if cue.1.lowercased() == "wait" {
            // Bare “wait” isn't a correction. Require the whole request again.
            guard let old = left.wholeMatch(of: #/(Ask|Tell) (\p{L}+)/#),
                  let new = right.wholeMatch(of: #/(ask|tell) (\p{L}+)( to \p{L}[^.!?\n]*[.!]?)/#),
                  old.1.lowercased() == new.1, possibleName(old.2), possibleName(new.2),
                  old.2.lowercased() != new.2.lowercased() else { return nil }
            return candidate == text || (!new.3.contains(reference) && candidate == "\(old.1) \(new.2)\(new.3)")
        }
        if let old = left.wholeMatch(of: #/(?i)((?:then |please )?run (?:the )?(?:linter|tests|checks) )on the (?:whole|entire) (?:repo|repository|project)/#),
           right.wholeMatch(of: #/(?i)only on the (?:changed|modified|staged) files[.!]?/#) != nil {
            return candidate == text || candidate == String(old.1) + right
        }
        if let old = left.wholeMatch(of: #/(?i)((?:let's |please )?meet on )(\w+) at (\w+)/#),
           let new = right.wholeMatch(of: #/(?i)(\w+) at (\w+)([.!]?)/#),
           SpokenRepairs.weekdays.contains(old.2.lowercased()), SpokenRepairs.weekdays.contains(new.1.lowercased()),
           let first = ValidationGate.openingNumber([old.3.lowercased()]), (1...12).contains(first.value),
           let last = ValidationGate.openingNumber([new.2.lowercased()]), (1...12).contains(last.value) {
            return candidate == text || candidate == String(old.1) + right || candidate == "\(old.1)\(new.1) at \(last.value)\(new.3)"
        }
        if let old = left.wholeMatch(of: #/((?:Send|Forward) the (?:invoice|report|document|draft) to )(\p{L}+)/#),
           let new = right.wholeMatch(of: #/(send|forward) it to (\p{L}+),?( and copy [^.!?\n]+[.!]?)/#),
           old.1.lowercased().hasPrefix(new.1), possibleName(old.2), possibleName(new.2),
           old.2.lowercased() != new.2.lowercased() {
            return candidate == text || (!new.3.contains(reference) && candidate == "\(old.1)\(new.2)\(new.3)")
        }
        return nil
    }

    /// Compare before optional voice/style edits. A punctuation change alone
    /// can't justify moving “not” to a different verb or dropping a condition.
    static func accepts(_ written: String, heard: String, questionContinues: Bool, rules: [ReplacementEngine.Rule]) -> Bool {
        let places = ["hundred": 2, "thousand": 3, "million": 6, "billion": 9, "trillion": 12, "crore": 7, "lakh": 5]
        let metric = ["milligram": "mg", "gram": "g", "kilogram": "kg", "microgram": "mcg",
                      "milliliter": "ml", "millilitre": "ml", "liter": "l", "litre": "l",
                      "millimeter": "mm", "millimetre": "mm", "centimeter": "cm", "centimetre": "cm",
                      "kilometer": "km", "kilometre": "km"]
        let amountUnits = Set(["dollar", "dollars", "pound", "pounds", "euro", "euros", "rupee", "rupees", "yen", "percent", "lb"]).union(metric.values)
        let measureUnits: Set<String> = ["second", "minute", "hour", "day", "week", "month", "year", "cup", "mile", "tablet", "capsule", "meter", "foot", "inch", "ounce", "gallon"]
        let aliases = ["sec": "second", "min": "minute", "hr": "hour", "mi": "mile", "m": "meter", "metre": "meter", "ft": "foot", "feet": "foot", "oz": "ounce", "inches": "inch"]
        let rawTokens = heard.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let scaled = Set(rawTokens.indices.dropFirst().compactMap { i -> String? in
            guard places[rawTokens[i - 1]] != nil else { return nil }
            let unit = rawTokens[i], singular = unit.hasSuffix("s") ? String(unit.dropLast()) : unit
            return aliases[unit] != nil || aliases[singular] != nil || measureUnits.contains(singular)
                || metric[singular] != nil || metric.values.contains(unit) ? unit : nil
        })
        if !scaled.isEmpty {
            let proposed = written.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            guard rawTokens.filter(scaled.contains) == proposed.filter(scaled.contains) else { return false }
        }
        // Keep the letter with its value when comparing “B twelve” to
        // “B12”. A missing letter or a different vitamin isn't equivalent.
        let identifiers = Set([heard, written].flatMap { text in
            text.matches(of: #/\b([A-Za-z]+)(?=\d+(?![\p{L}\d]))|\b[B-HJ-Z]\b/#).map { $0.0.lowercased() }
        }).subtracting(["usd", "eur", "gbp", "inr", "jpy"])
        var ambiguousScale = false
        var unquantifiedMetric = false
        let durationNouns: Set<String> = ["timer", "delay", "pause", "break", "interval", "wait", "clip", "video", "recording", "timeout", "duration"]
        func words(_ text: String, preserveTense: Bool = false) -> [String] {
            // Keep the unit and value. “Fifty dollars” and “$50” compare
            // alike, but neither “50” nor “$15” means the same thing.
            // Resolve explicit weight cues before expanding £ to “pounds”.
            var weight = false
            let measured = text.lowercased().replacing(#/\bweights? of (?:(?!(?:pay|costs?|prices?|fees?|worth|charges?|pounds?|dollars?|sterling)\b)[\p{L}'’-]+ ){1,6}?(?:is|was|are|were)(?:n['’]t)?\b|\p{L}+|[£$€¥₹!?;\n]|\.(?!\d)|,(?!\d|\s*(?:not|and|or|but)\b)/#) { match in
                let word = String(match.0)
                if word.hasPrefix("weight of ") || word.hasPrefix("weights of ") { weight = true; return word }
                switch word {
                case "weigh", "weighs", "weighed", "weighing", "weight", "weights": weight = true
                case "lb", "lbs": weight = true; return "lb"
                case "pound", "pounds": return weight ? "lb" : word
                // Keep linked measurements but not unrelated nouns such as
                // “weight training fee” or “an item worth fifty pounds”.
                case "s", "is", "isn", "t", "are", "aren", "was", "wasn", "were", "weren", "of", "a",
                     "will", "would", "may", "might", "can", "could", "should", "must", "has", "have", "had", "be", "been",
                     "little", "bit", "slightly", "almost", "barely", "somewhere", "close", "up", "down",
                     "and", "or", "not", "but", "to", "in", "at", "between", "from", "than", "less", "more", "over", "under",
                     "about", "approximately", "roughly", "nearly", "exactly", "around", "only", "just", "point", "half", "quarter", "quarters",
                     "hundred", "thousand", "million", "billion", "trillion", "lakh", "crore": break
                default: if weight && ValidationGate.openingNumber([word]) == nil { weight = false }
                }
                return word
            }
            let units = ["$": "dollar", "€": "euro", "£": "pound", "₹": "rupee", "¥": "yen",
                         "usd": "dollar", "eur": "euro", "gbp": "pound", "inr": "rupee", "jpy": "yen"]
            let signed = measured
                // Only a complete dial string, never a quantity followed by
                // a noun (“text one five-dollar coupon”), can join digits.
                .replacing(#/\b(dial|(?:call|text|reach|contact)(?: me| us)?(?: at| on)?|(?:phone |mobile |cell )?number is) (\+?(?:\(?\d+\)?|zero|one|two|three|four|five|six|seven|eight|nine)(?:[ –-](?:\(?\d+\)?|zero|one|two|three|four|five|six|seven|eight|nine)){0,14})(?=$|[.!?](?:\s|$)|,? (?:please|now|today|tomorrow|in|if|when|for|after|before|to|and|from)\b)/#) { match in
                    let groups = match.2.split { " ()+–-".contains($0) }
                    let mapped = groups.map { group in
                        group.first?.isNumber == true ? String(group) : ValidationGate.openingNumber([String(group)]).map { String($0.value) } ?? ""
                    }
                    let digits = mapped.joined()
                    guard (3...15).contains(digits.count) else { return String(match.0) }
                    // A range or a quantity must never compare equal to a
                    // phone. Preserve the kind as well as all leading zeros.
                    let widths = mapped.map(\.count)
                    let explicit = match.1 == "dial" || match.1.hasSuffix(" at") || match.1.hasSuffix(" on") || match.1.hasSuffix("number is")
                    let grouped = [[3, 4], [3, 3, 4], [1, 3, 3, 4]].contains(widths)
                    let compact = mapped.count == 1 && (explicit || [7, 10, 11].contains(digits.count))
                    let complete = match.0.base[match.range.upperBound...].prefixMatch(of: #/(?:$|[.!?]|,? (?:please|now|today|tomorrow)\b)/#) != nil
                    guard explicit || complete && (match.1 == "call" || match.1 == "text"),
                          grouped || widths.allSatisfy({ $0 == 1 }) || compact else {
                        if mapped.count == 2, groups[0].first?.isNumber == true, groups[1].first?.isLetter == true {
                            return String(match.1) + " " + mapped.joined(separator: " ")
                        }
                        return String(match.0)
                    }
                    return String(match.1) + " phone" + digits
                }
                .replacing(#/\b([a-z]+)(?=\d+(?![\p{L}\d]))/#) { match in
                    identifiers.contains(String(match.1)) ? String(match.1) + " " : String(match.0)
                }
                .replacing(#/(\d)(\p{L}+)\b/#) { match in
                    amountUnits.contains(String(match.2)) ? String(match.1) + " " + match.2 : String(match.0)
                }
                .replacing(#/([$€£₹¥])\h+(?=\d|\.\d)/#) { String($0.1) }
                .replacing(#/(\d(?:%| ([a-z]+))?)\h*[-–]\h*(?=[$€£₹¥]?\d)/#) { match in
                    if let suffix = match.2 {
                        let unit = String(suffix)
                        guard amountUnits.contains(unit) || metric[unit.hasSuffix("s") ? String(unit.dropLast()) : unit] != nil else { return String(match.0) }
                    }
                    return String(match.1) + " to "
                }
                .replacing(#/([$€£₹¥]|\b(?:usd|eur|gbp|inr|jpy) ?)\s*[-−]\s*(?=\d|\.\d)/#) { " minus " + $0.1 }
            let expanded = signed.replacing(#/([$€£₹¥]?|\b(?:usd|eur|gbp|inr|jpy) ?)([0-9]+(?:(?:,[0-9]{2})+,[0-9]{3}|(?:,[0-9]{3})*)(?:\.[0-9]+)?|\.[0-9]+)( (?:hundred|million|billion|trillion|thousand|crore|lakh)\b)?(%?)/#) { match in
                let value = String(match.2).replacingOccurrences(of: ",", with: "")
                let amount = (value.hasPrefix(".") ? "0" : "") + value + String(match.3 ?? "")
                guard let unit = units[match.1.trimmingCharacters(in: .whitespaces)] else { return amount + (match.4.isEmpty ? "" : " percent") }
                return amount + " " + unit + (amount == "1" || unit == "yen" ? "" : "s")
            }
            // Separate the fractional part before parsing cardinals: the
            // five in “one point five million” isn't five million.
            let normalized = expanded.replacing(#/^(?:(?:um+|uh+)[,.… ]+)+/#, with: "").replacingOccurrences(of: "’", with: "'")
                .replacing(#/(^|[^\p{L}\p{N}])-\s*(?=\d)/#) { String($0.1) + " minus " }
                .replacing(#/−\s*(?=\d)/#, with: " minus ")
                .replacing(#/\b(?:can't|cannot)\b/#, with: "can not")
                .replacing(#/\bwon't\b/#, with: "will not")
                .replacing(#/\bshan't\b/#, with: "shall not")
                .replacing(#/\bi'm\b/#, with: "i am")
                .replacing(#/\b(we|they|you)'re\b/#) { String($0.1) + " are" }
                .replacing(#/\b(i|we|they|you)'ve\b/#) { String($0.1) + " have" }
                .replacing(#/\b(i|we|they|you|he|she|it)'ll\b/#) { String($0.1) + " will" }
                .replacing(#/\b(he|she|it|that|there)'s(?= not\b)/#) { preserveTense ? String($0.0) : String($0.1) + " is" }
                .replacing(#/\b(is|are|was|were|do|does|did|have|has|had|would|could|should|must|need|might)n't\b/#) { String($0.1) + " not" }
                .replacing(#/(\d)\.(?=\d)/#) { String($0.1) + " point " }
                .replacing(#/\b(?:indian (?=rupees?\b)|japanese (?=yen\b)|(?:british|u\.? ?k\.?) (?=pounds?\b)|(?:american|u\.? ?s\.?) (?=dollars?\b))/#, with: "")
                .replacing(#/\bper[ -]cent\b/#, with: "percent")
                // Keep a second measure separate in “a cup and a half teaspoon”.
                .replacing(#/\b(an?|one|two|three|four|five|six|seven|eight|nine|ten|\d+) ([a-z]+) and (a half|a quarter|three quarters)(?=$|[.,;!?\n]| of (?!an? |one ))/#) { match in
                    let unit = String(match.2)
                    let singular = unit.hasSuffix("s") ? String(unit.dropLast()) : unit
                    guard measureUnits.contains(singular) || metric[singular] != nil else { return String(match.0) }
                    let whole = match.1 == "a" || match.1 == "an" ? "one" : String(match.1)
                    return "\(whole) and \(match.3) \(unit)"
                }
                // Use the existing decimal parser, keeping the whole part in
                // “one and a half” but not the article in “half a million”.
                .replacing(#/\b(and[ -])?(?:(?:a|one)[ -])?(half|quarter|three[ -]quarters)\b(?! (?:past|to)\b)(?: of\b)?(?: an?\b)?/#) { match in
                    // Require a measure or a mixed number. “Half Moon Bay”,
                    // “French Quarter” and “the second half” are not quantities.
                    let prefix = match.0.base[..<match.range.lowerBound].suffix(32)
                    let mixed = match.1 != nil && prefix.firstMatch(of: #/\b([a-z0-9]+)[ -]$/#).map {
                        ValidationGate.openingNumber([String($0.1)]) != nil
                    } == true
                    if !mixed {
                        guard let next = match.0.base[match.range.upperBound...].prefixMatch(of: #/[ -]([a-z]+)\b/#) else { return String(match.0) }
                        let unit = String(next.1), singular = unit.hasSuffix("s") ? String(unit.dropLast()) : unit
                        guard places[unit] != nil || amountUnits.contains(unit) || measureUnits.contains(singular)
                            || metric[singular] != nil || aliases[unit] != nil || unit == "dozen" else { return String(match.0) }
                    }
                    let digits = match.2 == "half" ? "5" : (match.2 == "quarter" ? "25" : "75")
                    return (mixed ? "point " : (match.1 == nil ? "zero point " : "and zero point ")) + digits
                }
                // Resolve fractions first, then articles, then shorten units.
                // “Half a liter” isn't “half one liter”; “an L” is a letter.
                .replacing(#/\ban? ([a-z]+)\b/#) { match in
                    let unit = String(match.1)
                    guard metric[unit] != nil || (unit.count > 1 && metric.values.contains(unit)) ||
                          (measureUnits.contains(unit) && unit != "second") ||
                          ["trillion", "crore", "lakh", "dollar", "pound", "euro", "eurocent", "rupee", "yen", "lb", "cent", "penny", "paisa", "metre", "dozen"].contains(unit) else { return String(match.0) }
                    return "one " + unit
                }
                .replacing(#/\b[a-z]+\b/#) { match in
                    let unit = String(match.0)
                    guard let alias = metric[unit.hasSuffix("s") ? String(unit.dropLast()) : unit] else { return unit }
                    // “Gram is ready” can name a person anywhere in a dictation.
                    // Articles and fractions already end in a number here.
                    let prefix = match.0.base[..<match.range.lowerBound].suffix(32)
                    if let value = prefix.firstMatch(of: #/\b([a-z]+|\d+)\h+$/#),
                       ValidationGate.openingNumber([String(value.1)]) != nil || places[String(value.1)] != nil {
                        return alias
                    }
                    unquantifiedMetric = true
                    return unit
                }
                .replacing(#/\beuro[ -]?cents?\b/#, with: "eurocent")
            // Expand the shared unit before cardinals absorb “and” and
            // before “cents” becomes dollars. Never infer a bare dollar
            // from an ambiguous scale such as “one to two million”.
            // Test each separator independently. The first “and” in
            // “between one hundred and fifty and two hundred” is internal.
            func endpoint(_ parts: ArraySlice<String>) -> Decimal? {
                if let cardinal = ValidationGate.openingNumber(Array(parts), extendedScales: true), cardinal.count == parts.count {
                    return Decimal(cardinal.value)
                }
                var number = parts
                var factor: Decimal = 1
                if let scale = number.last, let shift = places[scale] {
                    factor = pow(Decimal(10), shift)
                    number = number.dropLast()
                }
                let whole = number.prefix { $0 != "point" }
                guard let parsed = ValidationGate.openingNumber(Array(whole)), parsed.count == whole.count else { return nil }
                var value = Decimal(parsed.value)
                if whole.count < number.count {
                    let digits = number.dropFirst(whole.count + 1)
                    guard !digits.isEmpty else { return nil }
                    var place: Decimal = 1
                    for digit in digits {
                        guard let part = ValidationGate.openingNumber([digit]), part.value < 10 || digit.allSatisfy(\.isNumber) else { return nil }
                        place /= pow(Decimal(10), digit.allSatisfy(\.isNumber) ? digit.count : 1)
                        value += Decimal(part.value) * place
                    }
                }
                return value * factor
            }
            var rangeEnd = normalized.startIndex
            let ranged = normalized.replacing(#/ (to|and) /#) { match in
                guard match.range.lowerBound >= rangeEnd else { return String(match.0) }
                let right = normalized[match.range.upperBound...].prefix(120)
                guard let end = right.prefixMatch(of: #/([a-z0-9]+(?:[ -][a-z0-9]+){0,15}?) (dollars?|euros?|pounds?|rupees?|yen|percent|lb|cents?|eurocent|penny|pence|paisa|paise|usd|eur|gbp|inr|jpy|mg|g|kg|mcg|ml|l|mm|cm|km)\b/#) else { return String(match.0) }
                let last = end.1.split { $0 == " " || $0 == "-" }.map(String.init)
                guard endpoint(last[...]) != nil else { return String(match.0) }
                let prefix = normalized[..<match.range.lowerBound].suffix(120)
                let line = prefix.lastIndex(where: \.isNewline).map { prefix[prefix.index(after: $0)...] } ?? prefix
                let left = line.split { !$0.isLetter && !$0.isNumber }.map(String.init)
                let first: ArraySlice<String>
                if match.1 == "and" {
                    guard let between = left.lastIndex(of: "between") else { return String(match.0) }
                    first = left[(between + 1)...]
                } else {
                    guard let start = left.indices.suffix(16).first(where: { endpoint(left[$0...]) != nil }) else { return String(match.0) }
                    first = left[start...]
                }
                guard let lower = endpoint(first) else { return String(match.0) }
                // Leave “two dollars fifty” together for the minor-unit
                // parser below. The fifty isn't another dollar amount.
                let start = first.startIndex
                if start >= 2, (10...99).contains(lower), (places[left[start - 2]] ?? 0) < 3,
                   line.contains(#/ (?:dollars?|pounds?|euros?|rupees?) [a-z0-9]+(?:[ -][a-z]+)?$/#),
                   left[..<(start - 1)].indices.suffix(16).contains(where: { endpoint(left[$0..<(start - 1)]) != nil }) {
                    return String(match.0)
                }
                // A second “and” inside “one thousand and fifty” belongs
                // to the upper endpoint. It cannot start another range.
                rangeEnd = end.range.upperBound
                // “Two hundred thousand” can share its thousand; the
                // hundred in “two thousand five hundred” is only a remainder.
                if let scale = last.last, let rank = places[scale],
                   !last.dropLast().contains(where: { (places[$0] ?? 0) >= rank }),
                   let coefficient = endpoint(last.dropLast()), lower < coefficient {
                    ambiguousScale = true
                    return String(match.0)
                }
                return " \(end.2)\(match.0)"
            }
            // Keep message boundaries without losing context across a label
            // such as “Weight: fifty pounds”. Clock colons are removed first.
            let slices = preserveTense ? ranged.matches(of: #/[\p{L}\p{N}']+|:/#).map { $0.0 }
                : ranged.split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            let tokens = slices.map(String.init)
            var result: [String] = []
            var index = 0
            while index < tokens.count {
                if index > 0, identifiers.contains(tokens[index - 1]), tokens[index].contains(#/^0\d+$/#),
                   index + 1 == tokens.count || tokens[index + 1] != "point" {
                    result.append(tokens[index])
                    index += 1
                    continue
                }
                // A bounded lookahead keeps long dictations linear.
                var window = tokens[index...].prefix(24).prefix { $0 != "point" }
                // “Second” would make the number parser decline the whole
                // cardinal as a possible ordinal. A timer supplies the unit.
                if let end = window.firstIndex(of: "second"), end + 1 < tokens.count,
                   durationNouns.contains(tokens[end + 1]) { window = window[..<end] }
                let digits = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
                let fractionOnly = tokens[index] == "point" && index + 1 < tokens.count
                    && (digits.contains(tokens[index + 1]) || tokens[index + 1].allSatisfy(\.isNumber))
                if let number = fractionOnly ? (value: 0, count: 0) : ValidationGate.openingNumber(Array(window), extendedScales: true) {
                    var value = String(number.value)
                    let start = index
                    index += number.count
                    if index + 1 < tokens.count, tokens[index] == "point" {
                        var fraction = ""
                        var end = index + 1
                        while end < tokens.count {
                            if let digit = digits.firstIndex(of: tokens[end]) { fraction += String(digit) }
                            else if tokens[end].allSatisfy(\.isNumber) { fraction += tokens[end] }
                            else { break }
                            end += 1
                        }
                        if !fraction.isEmpty { value += "." + fraction; index = end }
                    }
                    // In “one to two dozen” the lower endpoint may share the unit.
                    if index < tokens.count, tokens[index] == "dozen", index > 0,
                       start == 0 || !["to", "through", "and", "or"].contains(tokens[start - 1]),
                       ranged[slices[index - 1].endIndex..<slices[index].startIndex].contains(#/^[ -]+$/#),
                       value.count < 30, let coefficient = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) {
                        value = NSDecimalNumber(decimal: coefficient * 12).stringValue
                        index += 1
                    }
                    // Infer minor units only directly after a whole amount.
                    // Neither “in euros 50” nor “two euros. Fifty” qualifies.
                    if !value.contains("."), index > 0, index + 1 < tokens.count, (places[tokens[index - 1]] ?? 0) < 3,
                       let match = ranged[slices[index - 1].endIndex...].prefixMatch(of: #/ (dollars?|pounds?|euros?|rupees?) ([a-z0-9]+(?:[ -][a-z]+)??)(?=$|[.,!?;\n]| (?:for|each|per|to|and|please|today|tomorrow|more|less)\b)/#) {
                        let parts = match.2.split { $0 == " " || $0 == "-" }.map(String.init)
                        if let minor = ValidationGate.openingNumber(parts), minor.count == parts.count,
                           (10...99).contains(minor.value) {
                            result += [value + "." + String(minor.value), String(match.1)]
                            index += 1 + parts.count
                            continue
                        }
                    }
                    result.append(value)
                } else {
                    // Don't equate an imperative opener with a completion
                    // report ("Delete the file" vs "Deleted the file").
                    let word = tokens[index]
                    // A trailing code (“50 USD”) also follows spoken numbers.
                    if let unit = units[word], let last = result.last, last.first?.isNumber == true || places[last] != nil {
                        result.append(unit + (last == "1" || unit == "yen" ? "" : "s"))
                        index += 1
                        continue
                    }
                    // Combine minor units before comparing either scope or
                    // amounts. This never adds a currency to the insertion.
                    if ["cent", "cents", "eurocent", "penny", "pence", "paisa", "paise"].contains(word),
                       let last = result.last, let count = Int(last), count >= 0 {
                        result.removeLast()
                        let units: [String]
                        switch word {
                        case "cent", "cents": units = ["dollars", "euros"]
                        case "eurocent": units = ["euros"]
                        case "penny", "pence": units = ["pounds"]
                        default: units = ["rupees"]
                        }
                        let minor = count % 100
                        var unit = units[0], major = String(count / 100)
                        let end = result.count - (result.last == "and" ? 1 : 0)
                        if count < 100, end >= 2, let paired = units.first(where: { result[end - 1] == $0 || result[end - 1] == String($0.dropLast()) }),
                           Int(result[end - 2]) != nil {
                            major = result[end - 2]
                            unit = paired
                            result.removeSubrange((end - 2)...)
                        }
                        result += [major + "." + (minor < 10 ? "0" : "") + String(minor), unit]
                        index += 1
                        continue
                    }
                    result.append(index == 0 || preserveTense ? word : (actionForms[word] ?? word))
                    index += 1
                }
            }
            return result.indices.map { i in
                let token = result[i]
                if token == "negative", i + 1 < result.count, result[i + 1].first?.isNumber == true {
                    return "minus"
                } else if amountUnits.contains(token), token.hasSuffix("s"), i > 0,
                          result[i - 1].first?.isNumber == true || places[result[i - 1]] != nil {
                    return String(token.dropLast())
                }
                return token
            }
        }
        // Ignore layout on both sides before checking clause breaks, not
        // just when comparing the words. Keep the writer's actual layout.
        let listMarker = #/(?m)^[ \t]*(?:\d+[.)]|\[\d+\]|[-*•])[ \t]+/#
        let numbered = heard.matches(of: listMarker).map { $0.0.filter(\.isNumber) }.filter { !$0.isEmpty }
        if !numbered.isEmpty, numbered != written.matches(of: listMarker).map({ $0.0.filter(\.isNumber) }).filter({ !$0.isEmpty }) { return false }
        let input = heard.trimmingCharacters(in: .whitespacesAndNewlines).replacing(listMarker, with: "")
        // Follow Tidy's order: resolve correction cues before removing false starts.
        var recipients: [String: Set<String>] = [:]
        var withdrawn = Set<String>()
        let correction = correcting(input) { action, names, replacement in
            recipients[action, default: []].insert(replacement)
            withdrawn.formUnion(names)
        }
        let marked = Tidy.renderingMarks(correction, language: "en")
        let fluent = Hesitations.removing(from: marked)
        let resolved = SpokenRepairs.correcting(fluent)
        let corrected = SpokenDisfluencies.removing(from: resolved)
        let output = written.trimmingCharacters(in: .whitespacesAndNewlines).replacing(listMarker, with: "")
        if !literal(input), ValidationGate.keepsNameCorrection(output, transcript: input, rules: rules) { return true }
        if !literal(input), let change = input.wholeMatch(of: #/(?i)meet on (\w+)[.,] not (\w+), (\w+)\.?/#),
           change.1.lowercased() == change.2.lowercased(), SpokenRepairs.weekdays.contains(change.1.lowercased()),
           SpokenRepairs.weekdays.contains(change.3.lowercased()) {
            return output.lowercased() == input.lowercased() || output.lowercased().replacing(#/\.$/#, with: "") == "meet on " + change.3.lowercased()
        }
        let years = Set([input, output].flatMap { text in text.matches(of: #/\b(?:19|20)\d\d\b/#).map { String($0.0) } })
        let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        // Convert only a matching clock. “I am” and “the PM” aren't
        // clocks, and a second appointment can use a different format.
        let clockReading = #/\b(?:[01]?\d|2[0-3]):[0-5]\d(?: [ap]m)?\b|\b(?:0?[1-9]|1[0-2]) [ap]m\b/#
        func clockKey(_ reading: Substring) -> Int {
            let parts = reading.split { $0 == ":" || $0 == " " }
            var hour = Int(parts[0]) ?? 0
            if reading.last == "m" { hour = hour % 12 + (reading.hasSuffix("pm") ? 12 : 0) }
            return hour * 60 + (parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
        }
        func readings(_ text: String) -> [Int: [Substring]] {
            Dictionary(grouping: spokenClocks(text).matches(of: clockReading).map { $0.0 }, by: clockKey)
        }
        let originalClocks = readings(corrected), proposedClocks = readings(output)
        func cardinal(_ token: String) -> Bool {
            token.first?.isNumber == true && token.allSatisfy { $0.isNumber || $0 == "." }
        }
        func numericContent(_ content: [String]) -> [String] {
            content.indices.compactMap { i in
                let token = content[i]
                if cardinal(token) {
                    return decimal(token, shift: i + 1 < content.count ? places[content[i + 1]] ?? 0 : 0)
                }
                if places[token] != nil, i > 0, cardinal(content[i - 1]) { return nil }
                return token
            }
        }
        // Only the writer can propose dropping a whole instruction. Require
        // two complete, affirmative frames and exactly the spoken replacement,
        // before folding verbs ("archive" must not match "archived").
        let marker = #/(?i)[,.]? (?:no,? wait|i mean|(?:no,? )?scratch that|(?:actually,? )?never mind|actually)[,.]? /#
        if !literal(input), let cue = input.firstMatch(of: marker) {
            let before = input[..<cue.range.lowerBound]
            let after = input[cue.range.upperBound...]
            let task = #/(?i)(?:delete|archive|save|open|close|send|share|forward|attach|review) (?:the |this |that |my )?(?:file|folder|document|report|invoice|message|email|draft|attachment|it)/#
            func instruction(_ clause: Substring) -> Bool? {
                if clause.wholeMatch(of: task) != nil { return true }
                if clause.wholeMatch(of: #/(?i)send it (?:today|tomorrow|tonight)/#) != nil { return true }
                guard let contact = clause.wholeMatch(of: #/(?i:call|email|text|message|ask|notify|invite|send it to) (\p{L}+(?:[-'’]\p{L}+)*)/#) else { return nil }
                return possibleName(contact.1)
            }
            func plain(_ text: Substring) -> String {
                let body = text.last == "." || text.last == "!" ? text.dropLast() : text
                return body.lowercased().replacingOccurrences(of: "’", with: "'")
            }
            let replacement = after.last == "." || after.last == "!" ? after.dropLast() : after
            let candidate = plain(output[...])
            // Punctuation around the cue may change without deleting it.
            func retained() -> Bool {
                guard let match = output.firstMatch(of: marker) else { return false }
                return plain(output[..<match.range.lowerBound]) == plain(before)
                    && plain(output[match.range.upperBound...]) == plain(after)
                    && match.0.filter(\.isLetter).lowercased() == cue.0.filter(\.isLetter).lowercased()
            }
            if let left = instruction(before), let right = instruction(replacement) {
                if retained() { return true }
                guard left, right, !plain(after).contains(#/\bit\b/#) || plain(before).contains(#/\bit\b/#) else { return false }
                return candidate == plain(after)
            }
            // An extended restart can still depend on the first object
            // (“email her manager”, “archive it today”). Leave established
            // recipient and polarity repairs to their existing checks.
            if correction == input, instruction(before) != nil {
                if retained() { return true }
                guard let kept = output.firstMatch(of: marker),
                      plain(output[..<kept.range.lowerBound]) == plain(before),
                      kept.0.filter(\.isLetter).lowercased() == cue.0.filter(\.isLetter).lowercased() else { return false }
                // Keep tense, stops and message boundaries. Numeric spelling
                // and the optional comma before “please” can change.
                func tail(_ text: Substring) -> [String] {
                    let body = text.last == "." || text.last == "!" ? text.dropLast() : text
                    let withoutFiller = String(body).replacing(#/(?i), (?=(?:uh+|um+), )/#, with: " ")
                    let marked = datesAndTimes(Hesitations.removing(from: withoutFiller))
                        .replacing(#/(\d):(?=\d)/#) { String($0.1) + " " }
                        .replacing(#/,(?= please\b)/#, with: "")
                        .replacing(#/[!?;\n]|[.,](?!\d)/#) { " boundary\($0.0.utf8.first ?? 0) " }
                    return numericContent(words(marked, preserveTense: true)).map { token in
                        ValidationGate.openingNumber([token]).map { String($0.value) } ?? token
                    }
                }
                guard tail(after) == tail(output[kept.range.upperBound...]) else { return false }
            }
            // A change in digit width is safe for an hour, not a room or
            // account number. Don't allow a new meridiem or a completion.
            func hour(_ text: Substring) -> String? {
                let word = text.split(separator: ":")[0]
                guard let value = ValidationGate.openingNumber([word.lowercased()])?.value,
                      (1...23).contains(value) else { return nil }
                return String(value) + (text.hasSuffix(":00") && (word.first == "0" || value > 12) ? ":00" : "")
            }
            let clock = #/(?i)((?:meet|start|finish|arrive|leave|call) at) (\w+(?::00)?)/#
            let answerHour = #/(\w+(?::00)?)/#
            if let time = before.wholeMatch(of: clock), let original = hour(time.2),
               let fixed = replacement.wholeMatch(of: answerHour), let final = hour(fixed.1) {
                if let kept = candidate.firstMatch(of: marker),
                   let first = candidate[..<kept.range.lowerBound].wholeMatch(of: clock),
                   let second = candidate[kept.range.upperBound...].wholeMatch(of: answerHour) {
                    return first.1.lowercased() == time.1.lowercased() && hour(first.2) == original && hour(second.1) == final
                        && kept.0.filter(\.isLetter).lowercased() == cue.0.filter(\.isLetter).lowercased()
                }
                guard let proposed = candidate.wholeMatch(of: clock) else { return false }
                return proposed.1.lowercased() == time.1.lowercased() && hour(proposed.2) == final
            }
        }
        let questions = SpokenRepairs.askingQuestions(corrected)
        // The remainder of this sentence can already supply its final mark.
        let fieldEndsQuestion = questionContinues && questions.hasSuffix("?") && !output.contains(#/[.!?…][”’"']*$/#)
        if questions.hasSuffix("?") && !output.hasSuffix("?") && !fieldEndsQuestion { return false }
        if questions.filter({ $0 == "?" }).count > output.filter({ $0 == "?" }).count + (fieldEndsQuestion ? 1 : 0) { return false }

        // Compare each occurrence, so joining a fragment never buys a
        // second break after “not” or moves another condition across a stop.
        let negative = #/(?i)\b(?:no|not|never|cannot|\w+n['’]t)\b([.!?](?:\s|$)|\n|$)?/#
        for (old, new) in zip(corrected.matches(of: negative), output.matches(of: negative)) {
            if old.1 == nil && new.1 != nil {
                // “No, thanks” already separates the reply. “No changes” doesn't.
                guard old.range.lowerBound == corrected.startIndex, new.range.lowerBound == output.startIndex,
                      corrected.contains(#/(?i)^no, (?:thanks(?:[.!](?:\s|$)|$)|i (?:think|believe) )/#),
                      output.contains(#/(?i)^no\. (?:thanks(?:[.!](?:\s|$)|$)|i (?:think|believe) )/#) else { return false }
            }
        }
        let condition = #/(?i)(^|[.!?]\s+|\n\s*)?\b(?:if|until|unless|only when)\b/#
        func hasRequest(_ tail: Substring) -> Bool {
            let clause = tail.prefix { !".!?\n".contains($0) }
            if clause.contains(#/(?i),\s*(?!(?:please|thanks|thank you)\s*$)\w/#) { return true }
            // Without a comma require a predicate before the imperative.
            // “Until I get the check” and “until I can check” end in a
            // noun and an auxiliary complement, respectively.
            return clause.contains(#/(?i)\s\w+\s+(?!(?:can|could|may|might|should|would|will|must|shall|to|not|they|we|you|i|the|a|an|this|that|my|your|his|her|our|their|its|these|those|no|any|some)\b)\w+\s+(?:call|send|tell|use|show|notify|give|let|please(?=\s+\w)|do|wait|ship|check)\b/#)
        }
        for (old, new) in zip(corrected.matches(of: condition), output.matches(of: condition)) {
            let ledRequest = old.1 != nil && hasRequest(corrected[old.range.upperBound...])
            let leadsRequest = new.1 != nil && hasRequest(output[new.range.upperBound...])
            if ledRequest && !leadsRequest { return false }
            if old.1 == nil && new.1 != nil && !leadsRequest { return false }
        }

        // Keep the stop in “5 PM. Tomorrow we ship.” Only a dotted
        // abbreviation before a continuation loses its final dot.
        func spokenClocks(_ text: String) -> String {
            return text.replacing(#/(\d)(?=[aApP]\.? ?[mM]\b)/#) { String($0.1) + " " }
                .replacing(#/\b([aApP])\. ?[mM]\.(?=,| [a-z])/#) { String($0.1) + "m" }
                .lowercased().replacingOccurrences(of: "’", with: "'")
                .replacing(#/\b([ap])\.? ?m\b/#) { String($0.1) + "m" }
                .replacing(#/\bnoon\b/#, with: "12 pm")
                .replacing(#/\bmidnight\b/#, with: "12 am")
                // A clock names the minutes first in “ten past five”. A
                // bare “five to ten” can be a range, so require a time cue.
                .replacing(#/\b(?:a )?(half|quarter|twenty[ -](?:one|two|three|four|five|six|seven|eight|nine)|[a-z0-9]+) (past|to) ([a-z0-9]+)\b( [ap]m\b)?/#) { match in
                    let clockTail = match.0.base[match.range.upperBound...].prefixMatch(of: #/(?:$|[,.!?;\n]| (?:am|pm|today|tomorrow|tonight|please|on|this|in the)\b)/#) != nil
                    let prefix = match.0.base[..<match.range.lowerBound].suffix(48)
                    guard clockTail, match.4 != nil || prefix.contains(#/\b(?:at|by|around) $/#) && (match.2 == "past" || match.1 == "quarter" || prefix.contains(#/\b(?:meet|arrive|leave|call|start|finish|return|ready|back|there) (?:at|by|around) $/#)),
                          let hour = ValidationGate.openingNumber([String(match.3)])?.value, (1...12).contains(hour) else { return String(match.0) }
                    let parts = match.1.split { $0 == " " || $0 == "-" }.map(String.init)
                    let minutes = match.1 == "half" ? 30 : match.1 == "quarter" ? 15 : ValidationGate.openingNumber(parts)?.value ?? 0
                    guard (1...30).contains(minutes) else { return String(match.0) }
                    let past = match.2 == "past"
                    var period = String(match.4 ?? "")
                    if !past, hour == 12, !period.isEmpty { period = period == " am" ? " pm" : " am" }
                    let minute = past ? minutes : 60 - minutes
                    return "\(past ? hour : hour == 1 ? 12 : hour - 1):\(minute < 10 ? "0" : "")\(minute)\(period)"
                }
                .replacing(#/\b(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)(?:[ -]([a-z]+(?:[ -](?:one|two|three|four|five|six|seven|eight|nine))?))? ([ap]m)\b/#) { match in
                    guard let hour = ValidationGate.openingNumber([String(match.1)]) else { return String(match.0) }
                    guard let minutes = match.2 else { return "\(hour.value) \(match.3)" }
                    let parts = minutes.split { $0 == " " || $0 == "-" }.map(String.init)
                    guard let minute = ValidationGate.openingNumber(parts), minute.count == parts.count, (10...59).contains(minute.value) else { return String(match.0) }
                    return "\(hour.value):\(minute.value) \(match.3)"
                }
        }
        func datesAndTimes(_ text: String) -> String {
            var occurrences: [Int: Int] = [:]
            let duration = #/\b(?:timer|duration|countdown|elapsed|stopwatch|timestamp|runtime|skip|seek|rewind|video|audio|recording|clip|playback|track|podcast)\b/#
            let timedMedia = text.lowercased().contains(duration)
            return spokenClocks(text)
                // Match only the fractions understood in speech, beside a
                // measurement. Leave dates, nested fractions and ratios alone.
                .replacing(#/\b(1\/2|1\/4|3\/4) ([a-z]+)\b/#) { match in
                    let unit = String(match.2)
                    let singular = unit.hasSuffix("s") ? String(unit.dropLast()) : unit
                    guard !match.0.base[..<match.range.lowerBound].suffix(12).contains(#/[\d\/.]\h*$/#),
                          measureUnits.contains(singular) || aliases[unit] != nil || metric[singular] != nil || metric.values.contains(unit) else { return String(match.0) }
                    let value = match.1 == "1/2" ? "0.5" : match.1 == "1/4" ? "0.25" : "0.75"
                    return value + " " + unit
                }
                .replacing(#/\b(jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec)\b\.?/#) { match in
                    guard match.0.base[match.range.upperBound...].contains(#/^ (?:the )?\d/#) ||
                          match.0.base[..<match.range.lowerBound].suffix(16).contains(#/\d(?:st|nd|rd|th)? (?:of )?$/#),
                          let month = months.first(where: { $0.hasPrefix(match.1) }) else { return String(match.0) }
                    return month
                }
                // A day above twelve fixes the order. Don't guess the locale
                // for “4/5” or turn a fraction into a date outside a date cue.
                .replacing(#/\b((?:meet|meeting|appointment|schedule|scheduled) on) (\d{1,2})\/(\d{1,2})\b(?=$|[.,!?;\n]| (?:at|and|or|please|instead)\b)/#) { match in
                    guard let first = Int(match.2), let second = Int(match.3),
                          (1...12).contains(min(first, second)), (13...31).contains(max(first, second)) else { return String(match.0) }
                    return "\(match.1) \(months[min(first, second) - 1]) \(max(first, second))"
                }
                .replacing(#/\b(?:the )?((?:(?:twenty|thirty)[ -])?[a-z]+) of ([a-z]+)\b/#) { match in
                    let parts = match.1.split { $0 == " " || $0 == "-" }
                    guard months.contains(String(match.2)), let last = parts.last,
                          let value = ValidationGate.ordinalValue(String(last)),
                          parts.count == 1 ? value <= 31 : value < 10 && (parts.first == "twenty" || value == 1) else { return String(match.0) }
                    return "\(match.2) \(match.1)"
                }
                .replacing(#/\b(?:the )?(\d{1,2}(?:st|nd|rd|th)?) (?:of )?(january|february|march|april|may|june|july|august|september|october|november|december)\b/#) { "\($0.2) \($0.1)" }
                .replacing(#/\b([a-z]+) the (?=\w)/#) { months.contains(String($0.1)) ? String($0.1) + " " : String($0.0) }
                // Don't supply a period for a bare hour. Only compare a
                // complete 24-hour clock against an explicit AM/PM reading.
                .replacing(clockReading) { match in
                    let key = clockKey(match.0)
                    let occurrence = occurrences[key, default: 0]
                    occurrences[key] = occurrence + 1
                    let prefix = match.0.base[..<match.range.lowerBound].suffix(64)
                    guard let original = originalClocks[key], let proposed = proposedClocks[key],
                          occurrence < original.count, occurrence < proposed.count else { return String(match.0) }
                    if original[occurrence].last != "m", proposed[occurrence].last != "m" {
                        // Both clocks explicitly show minutes, so a padding
                        // change is safe even when the minutes are zero.
                        return match.0.count == 5 && match.0.first == "0" ? String(match.0.dropFirst()) : String(match.0)
                    }
                    guard match.0.count == 5, match.0.contains(":"), let hour = Int(match.0.prefix(2)),
                          !timedMedia,
                          prefix.isEmpty || prefix.contains(#/(?:[.!?;,:–—\n-]\h*|\b(?:at|by|around|before|after|until|from|to|and|or|is|was|for|between|since|till) )$/#) else { return String(match.0) }
                    return "\(hour % 12 == 0 ? 12 : hour % 12):\(match.0.suffix(2)) " + (hour < 12 ? "am" : "pm")
                }
                .replacing(#/\b0([1-9])(?=(?::\d\d)? [ap]m\b)/#) { String($0.1) }
                .replacing(#/\b([1-9]|1[0-2]):00\b/#) { timedMedia ? String($0.0) : String($0.1) }
                .replacing(#/\b0(\d)(?=:\d\d\b)/#) { String($0.1) }
                .replacing(#/\b(nineteen|twenty) ([a-z]+(?:[ -](?:one|two|three|four|five|six|seven|eight|nine))?)\b/#) { match in
                    let parts = match.2.split { $0 == " " || $0 == "-" }.map(String.init)
                    let prefix = match.0.base[..<match.range.lowerBound].suffix(48)
                    let date = prefix.firstMatch(of: #/\b([a-z]+) (?:the )?(?:(?:twenty|thirty)[ -])?([a-z0-9]+),? $/#)
                    let afterDay = date.map { months.contains(String($0.1)) &&
                        (ValidationGate.ordinalValue(String($0.2)) != nil || $0.2.contains(#/^\d{1,2}(?:st|nd|rd|th)?$/#)) } ?? false
                    guard let year = ValidationGate.openingNumber(parts), year.count == parts.count,
                          (10...99).contains(year.value),
                          afterDay || prefix.contains(#/\b(?:in|by|before|after|until|from|to|since|year|during|through|of) $/#) || prefix.isEmpty,
                          match.0.base[match.range.upperBound...].prefixMatch(of: #/(?:$|[.,;!?\n]| (?:to|through|until|and|or)\b)/#) != nil else { return String(match.0) }
                    let digits = (match.1 == "twenty" ? "20" : "19") + String(year.value)
                    return years.contains(digits) ? digits : String(match.0)
                }
        }
        // Decline ambiguous edits before normalization can turn a recipient
        // into a unit or month, or a ratio into a clock reading.
        let direct = #/\b(?i:send|forward|give|assign|deliver|transfer|copy|write)\h+(?!(?i:the|a|an|it|this|that|my|your|our|their|to|with|out|back|up|down|period|comma|full stop|new line)\b)(?:\p{Lu}\p{L}*|\p{L}+(?= (?:the|a|an|on|my|your|our|their)\b))/#
        let ambiguousName = #/(?i)\b(?:call|ask|email|text|tell|invite|notify|send|pay|remind|message|ping|to) (?:jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec|gram|milligram|kilogram|microgram|litre|liter|millilitre|milliliter|kilometer|kilometre|millimeter|millimetre|centimeter|centimetre)\b/#
        let task = #/(?i)^(?:please )?(?:submit|fix|upload|write|give|assign|deliver|transfer|push|revert|restart|print|sign|build|test|add the)\b/#
        if corrected.contains(task) || corrected.contains(direct) || output.contains(direct) || corrected.contains(ambiguousName) || corrected.contains(#/(?i)\bratio\b/#) {
            guard corrected.lowercased() == output.lowercased() else { return false }
        }
        let original = datesAndTimes(corrected), proposal = datesAndTimes(output)
        // Tokenization loses the slash in a fraction or ambiguous numeric date.
        let slash = #/\d+(?:\h*\/\h*\d+)+/#
        guard original.matches(of: slash).map({ $0.0 }) == proposal.matches(of: slash).map({ $0.0 }) else { return false }
        let source = words(original)
        let answer = words(proposal)
        if unquantifiedMetric && corrected.lowercased() != output.lowercased() { return false }
        if ambiguousScale && source != answer { return false }
        // Preserve name punctuation before words() folds hyphens and verbs.
        // Only the corrected action/name pairs identify recipients. Later
        // uses of “call” as a noun or “add” for money aren't corrections.
        if !recipients.isEmpty {
            func contacts(_ text: String) -> [[String]] {
                let normalized = datesAndTimes(text)
                let tokens = normalized.matches(of: #/\p{L}+(?:[-']\p{L}+)*|\p{N}+|[.!?,;\n]/#).map { String($0.0) }
                // Keep the other instructions too. A verb list alone misses
                // “Archive the report” and “Email Maya” becoming “Email Jo”.
                // Allow present-tense agreement, never “Asked Jo” → “Ask Jo”.
                let contactForms = ["texts": "text", "tells": "tell", "pings": "ping", "reminds": "remind",
                                    "forwards": "forward", "messages": "message", "asks": "ask", "notifies": "notify",
                                    "invites": "invite", "adds": "add"]
                // Check adjacency before stripping stops: the “it” in
                // “Send it. Emails are late” does not govern “Emails”.
                let agreed = normalized.replacing(#/\b(he|she|it|they|we|you|i)\h+([a-z]+s)\b/#) { match in
                    let verb = String(match.2)
                    guard !withdrawn.contains(verb), let base = contactForms[verb] ?? actionForms[verb] else { return String(match.0) }
                    return String(match.1) + " " + base
                }
                // A message boundary is meaningful in either direction:
                // “Text Jo: pay” is not “Text Jo. Pay”. Ignore clock colons.
                let message = agreed.replacing(#/(\d):(?=\d)/#) { String($0.1) + " " }
                    // “Jo’s late” can expand to “Jo is late”. “Jo’s sent”
                    // can mean “Jo has sent”, so keep the contraction.
                    .replacing(#/'s(?= (?:not )?(?:late|ready|available|due)\b)/#, with: " is")
                let mentions = numericContent(words(message, preserveTense: true)).map { token in
                    if withdrawn.contains(token) { return token }
                    if token == "are" { return "is" }
                    return ValidationGate.openingNumber([token]).map { String($0.value) } ?? token
                }
                // A following day must stay on the same side of the stop,
                // even for another instruction after the corrected one.
                let calendar = SpokenRepairs.weekdays.union(["morning", "afternoon", "evening", "night", "day", "week", "weekend",
                    "month", "quarter", "year", "january", "february", "march", "april", "may", "june", "july", "august",
                    "september", "october", "november", "december"])
                // Compare the phrase opener, independent of how its value
                // was formatted (“by five-thirty”, “around $1,000”).
                let openers: Set<String> = ["at", "around", "on", "in", "by", "before", "after", "until", "from",
                                            "with", "without", "via", "using", "for", "about", "regarding"]
                let scheduleBreaks = tokens.indices.filter { i in
                    if openers.contains(tokens[i]) { return true }
                    if tokens[i] == "half", i + 1 < tokens.count, ["past", "to"].contains(tokens[i + 1]) { return true }
                    guard calendar.contains(tokens[i]) else { return false }
                    if tokens[i] == "quarter", let unit = tokens[(i + 1)...].prefix(3).first(where: { $0 != "of" && $0 != "a" }),
                       amountUnits.contains(unit) || places[unit] != nil { return false }
                    if tokens[i] == "may", i > 0, ["i", "we", "you", "they", "he", "she", "it"].contains(tokens[i - 1]) { return false }
                    return true
                }.map { i in
                    var start = i
                    while start > 0 && (openers.contains(tokens[start - 1]) ||
                        ["next", "this", "last", "early", "late", "the", "a", "following"].contains(tokens[start - 1])) {
                        start -= 1
                    }
                    return start > 0 && [".", "!", "?", ";", "\n"].contains(tokens[start - 1]) ? "new" : "same"
                }
                var result = [mentions, scheduleBreaks]
                let lastWord = tokens.lastIndex { $0.first?.isLetter == true || $0.first?.isNumber == true }
                for i in tokens.indices.dropLast() where recipients[tokens[i]]?.contains(tokens[i + 1]) == true {
                    var name = Array(tokens[i...i + 1])
                    var end = i + 2
                    while end < tokens.count {
                        // A prefix title introduces the name. After a suffix
                        // like Jr. the period can end the instruction.
                        let previous = tokens[end - 1]
                        let title = ["mr", "mrs", "ms", "dr", "st", "prof", "sgt", "capt", "gen", "col", "lt", "rev", "hon"].contains(previous)
                        if tokens[end] == "," || (tokens[end] == "." && (previous.count == 1 || title)) {
                            end += 1
                            if end < tokens.count {
                                let opener = tokens[end].prefix { $0 != "'" }
                                if tokens[end] == "cannot" || (end + 1 < tokens.count && tokens[end + 1] == "not" &&
                                    ["can", "could", "will", "would", "shall", "should", "may", "might", "must", "need",
                                     "is", "are", "was", "were", "have", "has", "had", "does", "did"].contains(tokens[end])) { break }
                                if tokens[end].hasSuffix("n't") || ["i", "he", "she", "it", "they", "we", "you", "there",
                                    "send", "tell", "give", "show", "do", "let", "pay", "check"].contains(String(opener)) { break }
                            }
                        }
                        guard end < tokens.count, tokens[end].first?.isLetter == true else { break }
                        let word = tokens[end]
                        if tokens[end...].starts(with: ["as", "well", "as"]) {
                            name.append("and")
                            end += 3
                            continue
                        }
                        if nameEnds.contains(word) || timing.contains(word) || recipients[word] != nil { break }
                        if word.split(separator: "-").allSatisfy({ ValidationGate.openingNumber([String($0)]) != nil }) { break }
                        name.append(word)
                        end += 1
                    }
                    // A completed instruction cannot gain another clause.
                    if let lastWord, end > lastWord { name.append(".") }
                    // Keep the schedule attached to this recipient. Read the
                    // hour separately: “five thirty” is two numbers, not 35.
                    while end < tokens.count {
                        let word = tokens[end]
                        if word == "please" || word == "," {
                            end += 1
                            continue
                        } else if timing.contains(word) {
                            name.append(word)
                        } else if let number = ValidationGate.openingNumber(word.split(separator: "-").map(String.init)) {
                            var value = number.value
                            if (20...50).contains(value), value % 10 == 0, end + 1 < tokens.count,
                               let ones = ValidationGate.openingNumber([tokens[end + 1]]), (1...9).contains(ones.value) {
                                value += ones.value
                                end += 1
                            }
                            name.append(String(value))
                        } else { break }
                        end += 1
                    }
                    result.append(name)
                }
                return result
            }
            let expected = contacts(corrected)
            let actual = contacts(output)
            guard expected.count > 2, expected.dropFirst() == actual.dropFirst() else { return false }
            guard keepsContactWords(expected[0], actual[0]) else { return false }
        }
        func keepsContactWords(_ expected: [String], _ writtenWords: [String]) -> Bool {
            // Only allow insertions. Keep the independently checked names
            // and schedules exact, and never skip an object or conjunction.
            var remaining = expected[...]
            // Lowercasing for comparison must not turn “send Bill” into
            // “send the bill”. Keep possible names out of article repairs.
            let capitalized = Set(corrected.replacingOccurrences(of: "’", with: "'")
                .matches(of: #/[\p{L}']+/#).flatMap { match -> [String] in
                    guard match.0.contains(where: \.isUppercase) else { return [] }
                    let name = match.0.lowercased()
                    return name.hasSuffix("'s") ? [name, String(name.dropLast(2))] : [name]
                })
            for (i, word) in writtenWords.enumerated() {
                if remaining.first == word { remaining = remaining.dropFirst(); continue }
                guard i > 0, let next = remaining.first, i + 1 < writtenWords.count,
                      writtenWords[i + 1] == next else { return false }
                if word == "is", ["due", "ready", "late", "available", "complete", "missing", "pending"].contains(next) { continue }
                if ["a", "an", "the"].contains(word), ["send", "attach", "forward", "check", "review", "share"].contains(writtenWords[i - 1]),
                   !capitalized.contains(next), !withdrawn.contains(next), !timing.contains(next), next.first?.isLetter == true { continue }
                return false
            }
            return remaining.isEmpty
        }
        if source.first == "please", source.count > 1,
           original.split(whereSeparator: { !$0.isLetter }).prefix(2) != proposal.split(whereSeparator: { !$0.isLetter }).prefix(2) { return false }
        if source == answer { return true }
        let reordered = source.count == answer.count && source.sorted() == answer.sorted()
        if reordered {
            // Question inversion moves an auxiliary, not the people involved.
            let auxiliaries: Set<String> = ["am", "is", "are", "was", "were", "do", "does", "did", "has", "have", "had", "will", "can", "could", "would", "should"]
            guard questions.contains("?"), source.filter(auxiliaries.contains) == answer.filter(auxiliaries.contains),
                  source.filter({ !auxiliaries.contains($0) }) == answer.filter({ !auxiliaries.contains($0) }) else { return false }
        }
        // Compare each operator against the words that survive on either
        // side. Spelling, grammar and time formatting elsewhere are free to
        // change. A moved “not” crosses a shared word even with new fillers.
        let shared = Set(source).intersection(answer)
        if shared.isEmpty && (questions.contains("?") || source.count > 1 && source.contains(where: { $0.first?.isLetter == true })) { return false }
        let replies: Set<String> = ["done", "completed", "sure"]
        if answer.filter(replies.contains) != source.filter(replies.contains) { return false }
        if source.starts(with: ["no"]) != answer.starts(with: ["no"]) { return false }
        let markers: Set<String> = ["no", "not", "never", "unless", "until", "if", "only", "without", "neither", "nor"]
        func scope(_ tokens: [String]) -> [String] {
            var previous = ""
            var prior = ""
            var result: [String] = []
            var needsNext = false
            for (index, token) in tokens.enumerated() {
                if markers.contains(token) || token.hasSuffix("n't") {
                    // “Can't” can expand to “cannot”, not to “will not”.
                    let auxiliary = index > 0 ? tokens[index - 1] : ""
                    let agreement = ["does": "do", "is": "are", "am": "are", "was": "were", "has": "have"]
                    let family = agreement[auxiliary] ?? auxiliary
                    // Keep unresolved contractions intact: ’d can mean had or would.
                    if (token == "never" && auxiliary.hasSuffix("'s")) || (["not", "never"].contains(token) && auxiliary.hasSuffix("'d")) {
                        result.append(auxiliary)
                    } else if ["not", "never"].contains(token), ["can", "will", "would", "could", "should", "must", "might", "may", "need", "shall", "do", "did", "are", "were", "have", "had"].contains(family) {
                        result.append(shared.contains(auxiliary) ? prior : previous)
                        // “The file not ready” permits a present linking verb.
                        // Never discard the passive marker in “is never paid”.
                        if token != "not" || family != "are" { result.append(family) }
                    } else { result.append(previous) }
                    result.append(token)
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
                    prior = previous
                    previous = token
                }
            }
            return result
        }
        guard scope(source) == scope(answer) else { return false }
        // Explicit amounts matter in affirmative statements too.
        func decimal(_ number: String, shift: Int) -> String {
            var value = number
            if shift > 0 {
                // Shift the decimal point without rounding large amounts.
                let parts = value.components(separatedBy: ".")
                let fraction = parts.count == 2 ? parts[1] : ""
                let whole = (parts[0] + (fraction + String(repeating: "0", count: shift)).prefix(shift)).drop { $0 == "0" }
                value = (whole.isEmpty ? "0" : String(whole)) + "." + fraction.dropFirst(shift)
            }
            guard value.contains(".") else { return value }
            while value.last == "0" { value.removeLast() }
            if value.last == "." { value.removeLast() }
            return value
        }
        func amounts(_ tokens: [String]) -> [[String]] {
            return tokens.indices.dropFirst().compactMap { i in
                guard amountUnits.contains(tokens[i]) else { return nil }
                let shift = places[tokens[i - 1]] ?? 0
                let start = i - (shift > 0 ? 2 : 1)
                guard start >= 0 else { return nil }
                let unit = tokens[i]
                if !cardinal(tokens[start]) { return shift > 0 ? [tokens[i - 1], unit] : nil }
                let sign = start > 0 && ["minus", "negative"].contains(tokens[start - 1]) ? "-" : ""
                return [sign + decimal(tokens[start], shift: shift), unit.hasSuffix("s") ? String(unit.dropLast()) : unit]
            }
        }
        if amounts(source) != amounts(answer) { return false }
        // Compare standalone values too, keeping AM/PM with their hour.
        func durationSecond(_ tokens: [String], at i: Int) -> Bool {
            guard i > 0, tokens[i] == "second" else { return false }
            if cardinal(tokens[i - 1]) { return true }
            guard let value = ValidationGate.openingNumber([tokens[i - 1]])?.value else { return false }
            return !(20...90).contains(value) || value % 10 != 0 || (i > 1 && ["a", "an"].contains(tokens[i - 2]))
                || (i + 1 < tokens.count && durationNouns.contains(tokens[i + 1]))
        }
        func numbers(_ tokens: [String], keepingWords: Bool = false) -> [String] {
            func ordinal(at i: Int) -> Int? {
                guard i < tokens.count, !durationSecond(tokens, at: i) else { return nil }
                return ValidationGate.ordinalValue(tokens[i])
            }
            return tokens.indices.compactMap { i in
                let token = tokens[i]
                if places[token] != nil {
                    // A scale after an ordinal or another scale was not
                    // consumed by the numeric parser. Never silently drop it.
                    return i > 0 && cardinal(tokens[i - 1]) ? nil : token
                }
                if token.contains(#/^phone\d+$/#) { return token }
                if months.contains(token), i + 1 < tokens.count,
                   ordinal(at: i + 1) != nil || tokens[i + 1].first?.isNumber == true || ValidationGate.openingNumber([tokens[i + 1]]) != nil {
                    return token
                }
                if let ordinal = ordinal(at: i) {
                    if ordinal < 10, i > 0, let tens = ValidationGate.openingNumber([tokens[i - 1]])?.value,
                       (20...90).contains(tens), tens % 10 == 0 { return "ordinal\(tens + ordinal)" }
                    return "ordinal\(ordinal)"
                }
                if let ordinal = token.wholeMatch(of: #/(\d+)(?:st|nd|rd|th)/#) { return "ordinal" + ordinal.1 }
                let value: String
                if token.first?.isNumber == true { value = token }
                else if let part = ValidationGate.openingNumber([token]) { value = String(part.value) }
                else { return keepingWords ? token : nil }
                let sign = i > 0 && ["minus", "negative"].contains(tokens[i - 1]) ? "-" : ""
                let next = i + 1 < tokens.count ? tokens[i + 1] : ""
                if let unit = ordinal(at: i + 1), unit < 10, let tens = Int(value),
                   (20...90).contains(tens), tens % 10 == 0 { return nil }
                if i > 0, months.contains(tokens[i - 1]), let day = Int(value), (1...31).contains(day), sign.isEmpty,
                   !amountUnits.contains(next), places[next] == nil, next != "am", next != "pm" { return "ordinal\(day)" }
                let period = next == "am" || next == "pm" ? next : ""
                let label = i > 0 && identifiers.contains(tokens[i - 1]) ? tokens[i - 1] : ""
                return label + sign + decimal(value, shift: places[next] ?? 0) + period
            }
        }
        if numbers(source) != numbers(answer) { return false }
        let calendar = SpokenRepairs.weekdays.union(months)
        if source.filter(calendar.contains) != answer.filter(calendar.contains) { return false }
        func measure(_ tokens: [String], at i: Int) -> (value: String, unit: String)? {
            guard i > 0 else { return nil }
            let word = tokens[i].hasSuffix("s") ? String(tokens[i].dropLast()) : tokens[i]
            let unit = aliases[tokens[i]] ?? aliases[word] ?? word
            guard measureUnits.contains(unit) else { return nil }
            let shift = places[tokens[i - 1]] ?? 0
            let start = i - (shift > 0 ? 2 : 1)
            guard start >= 0 else { return nil }
            let previous = tokens[start]
            if cardinal(previous) { return (decimal(previous, shift: shift), unit) }
            guard let number = ValidationGate.openingNumber([previous]),
                  unit != "second" || durationSecond(tokens, at: i) else { return nil }
            return (decimal(String(number.value), shift: shift), unit)
        }
        // Keep the object of a contact instruction even when there was no
        // correction. Compare normalized words, not just capitalized names.
        let contact = #/\b(?:call|email|text|message|ask|notify|invite|reach|contact|tell|remind|ping|cc|bcc|pay|(?:send|forward|share|reply|give|assign|deliver|transfer|copy|write)\b[^.!?;\n]*?\b(?:to|with))\h+(?!(?:period|comma|full stop|new line)\b)\p{L}/#
        if recipients.isEmpty, !reordered, original.contains(contact) || proposal.contains(contact) {
            var spelled = corrected
            for note in PromptV1.spelledWords(corrected).reversed() {
                if let replacement = note.spelled { spelled.replaceSubrange(note.span, with: replacement) }
            }
            func expandedContact(_ text: String) -> [String] {
                // Only fold the article at a sentence boundary, never after
                // a recipient verb ("Call Bill" and "Call the bill").
                let status = text.replacing(#/(^|[.!?\n]\s*)the (?=(?:report|invoice|file|document|attachment) (?:is )?(?:ready|late|due|available|missing|pending|complete)\b)/#) { String($0.1) }
                let tokens = words(status.replacing(#/'s(?= (?:not )?(?:late|ready|available|due)\b)/#, with: " is"))
                let normalized = tokens.indices.map { i in
                    measure(tokens, at: i)?.unit ?? (tokens[i] == "are" ? "is" : tokens[i])
                }
                return numbers(normalized, keepingWords: true)
            }
            let left = expandedContact(spelled == corrected ? original : datesAndTimes(spelled)), right = expandedContact(proposal)
            if left.count != right.count {
                guard keepsContactWords(left, right) else { return false }
            } else {
                for (a, b) in zip(left, right) where a != b {
                    guard spelled == corrected,
                          a.count >= 4, b.count >= 4, a.allSatisfy(\.isLetter), b.allSatisfy(\.isLetter),
                          SoundAlikeSpelling.editDistance(a, b, limit: 1) != nil,
                          SoundAlikeSpelling.folded(a) == SoundAlikeSpelling.folded(b),
                          !SoundAlikeSpelling.differsByVowelLength(a, b) else { return false }
                }
            }
        }
        // Keep a measurement attached to its value. Don't interpret the
        // ordinal in “the second video” as a duration.
        func measures(_ tokens: [String]) -> [[String]] {
            return tokens.indices.dropFirst().compactMap { i in
                measure(tokens, at: i).map { [$0.value, $0.unit] }
            }
        }
        if measures(source) != measures(answer) { return false }
        func unresolvedScales(_ tokens: [String]) -> [String] {
            tokens.indices.dropFirst().compactMap { i in
                guard places[tokens[i - 1]] != nil, measure(tokens, at: i) == nil else { return nil }
                let word = tokens[i].hasSuffix("s") ? String(tokens[i].dropLast()) : tokens[i]
                return measureUnits.contains(word) || aliases[tokens[i]] != nil || aliases[word] != nil ? tokens[i - 1] + " " + tokens[i] : nil
            }
        }
        if unresolvedScales(source) != unresolvedScales(answer) { return false }
        // A completion report is not a transcription of an imperative.
        if let first = source.first, actionForms[first] == first || imperatives.contains(first),
           answer.first != first { return false }
        if let first = answer.first, first != source.first, !reordered,
           first == "i" || first == "i've" || first == "we" || first.hasSuffix("ed") { return false }
        return true
    }
}
