import Foundation

/// English fixes a speech model leaves for the writer, made only where the
/// words themselves leave no doubt, so a dictation never loses what was
/// meant: a spoken self-correction keeps only the correction, and a question
/// the model left unpunctuated gets its question mark.
enum SpokenRepairs {
    private struct Token {
        var word: String
        var bare: String { SpokenRepairs.bare(word) }
    }

    // MARK: Self-corrections

    /// Cues that may introduce a correction. Each is also plain speech ("It's
    /// fine, I mean, it's not great"), so a correction is repaired only when
    /// it swaps like for like and nothing else.
    private static let cues: [[String]] = [
        ["no", "wait"], ["wait", "no"], ["i", "mean"], ["i", "meant"], ["make", "that"], ["or", "rather"],
    ]
    private static let cueStarts: Set<String> = Set(cues.compactMap(\.first))
    private static let weekdays: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "tonight",
        "yesterday",
    ]
    /// Words that may follow a corrected number: "15,000, I mean, 50,000 dollars".
    fileprivate static let units: Set<String> = [
        "dollars", "euros", "pounds", "rupees", "percent", "people", "minutes", "hours", "days", "weeks", "months",
        "years", "am", "pm", "a.m", "p.m",
    ]
    /// Words a number names a thing after: "flight 101", "room 12".
    fileprivate static let labels: Set<String> = [
        "flight", "room", "gate", "platform", "bus", "train", "route", "seat", "page", "chapter", "line", "order",
        "ticket", "table", "number", "no", "apartment", "suite", "floor", "level", "terminal", "track", "exit",
        "version", "case", "item", "step", "row", "unit", "bay", "lane", "channel", "extension", "invoice", "account",
    ]

    /// `text` with each like-for-like spoken self-correction resolved: a day
    /// for a day or a number for a number (not names: "I met John, I mean,
    /// Seriously." has a capital that is no name), where the
    /// correction is all that is left of the sentence. "Meet on Tuesday, no
    /// wait, Wednesday." → "Meet on Wednesday."; "The budget is 15,000, I
    /// mean, 50,000 dollars." → "The budget is 50,000 dollars." Anything else
    /// stays as said, cue included: without a model, "We met on Friday, I
    /// mean, Monday works too" or "Scratch that, send it to Sarah" cannot be
    /// resolved without risking a word the speaker meant.
    static func correcting(_ text: String) -> String {
        // A quotation may span lines: its state carries from one to the next.
        var quote = Quote()
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let corrected = correctingLine(String(line), quote: quote)
            quote.read(String(line))
            return corrected
        }.joined(separator: "\n")
    }

    /// Which quotation marks are open.
    fileprivate struct Quote {
        var straight = false
        var curly = 0
        var single = false
        var isOpen: Bool { straight || curly > 0 || single }

        mutating func read(_ text: some StringProtocol) {
            for i in text.indices {
                switch text[i] {
                case "‘": single = true
                case "’":
                    if text[text.index(after: i)...].first?.isLetter != true { single = false }
                case "\"": straight.toggle()
                case "“", "«": curly += 1
                case "”", "»": curly = max(0, curly - 1)
                default: break
                }
            }
        }
    }

    private static func correctingLine(_ line: String, quote: Quote) -> String {
        // Empty words keep runs of spaces: Type "a  b" into the field.
        var tokens = line.split(separator: " ", omittingEmptySubsequences: false).map { Token(word: String($0)) }
        var index = 0
        while index < tokens.count {
            // A cut-off before a repeated word ("Tuesday- not Tuesday, Wednesday")
            // marks a pause. Keep the words: the fallback can't infer the replacement.
            if index > 0, index + 1 < tokens.count,
               let mark = tokens[index - 1].word.last, "-—".contains(mark), tokens[index].word.lowercased() == "not" {
                let word = String(tokens[index - 1].word.dropLast())
                if word.last?.isLetter == true, tokens[index + 1].word.lowercased() == word.lowercased() + ",",
                   !insideQuote(tokens, before: index, from: quote) {
                    tokens[index - 1].word = word + ","
                }
            }
            // Most words open no cue; only then is the quotation state read, so
            // a long dictation stays linear. Inside a quotation a cue is reported speech.
            if !cueStarts.contains(tokens[index].bare) || insideQuote(tokens, before: index, from: quote) {
                index += 1
                continue
            }
            if let end = match(cues, in: tokens, at: index), index > 0, tokens[index - 1].word.hasSuffix(","),
               end + 1 < tokens.count, let start = swappedStart(tokens, cue: index, correction: end + 1) {
                tokens.removeSubrange(start...end)
                index = start
                continue
            }
            index += 1
        }
        return tokens.map(\.word).joined(separator: " ")
    }

    /// Where the words a like-for-like correction replaces start, or nil.
    /// The correction must end its sentence: one or two words of the same
    /// kind ("Jon Smyth"), or a number and its unit.
    private static func swappedStart(_ tokens: [Token], cue: Int, correction: Int) -> Int? {
        let stop = tokens[correction...].firstIndex { endsSentence($0.word) } ?? tokens.count - 1
        let fixed = Array(tokens[correction...stop])
        guard fixed.count <= 2, let kind = kind(fixed[0].word, opensClause: false), kind != .name else { return nil }
        if fixed.count == 2 {
            let second = fixed[1]
            guard self.kind(second.word, opensClause: false) == kind || (kind == .number && units.contains(second.bare))
            else { return nil }
        }
        // The words replaced: the run of the same kind right before the cue,
        // inside its sentence ("Tuesday," or "John Smith,").
        var start = cue
        while start > 0, !endsSentence(tokens[start - 1].word), cue - start < 2,
              self.kind(tokens[start - 1].word, opensClause: start - 1 == 0 || endsSentence(tokens[start - 2].word)) == kind {
            start -= 1
        }
        // "Gate 12, I mean, 12 PM": the same number restated is no correction.
        guard start < cue, tokens[start..<cue].map(\.bare) != [fixed[0].bare] else { return nil }
        // One number for one of as many digits: "Call 555 1234, I mean, 5" and
        // "Room 101, I mean, 2" fix a digit, not the number.
        if kind == .number {
            let digits = { (word: String) in word.filter(\.isNumber).count }
            guard start == cue - 1, digits(tokens[start].word) == digits(fixed[0].word),
                  start == 0 || self.kind(tokens[start - 1].word, opensClause: false) != .number else { return nil }
            // "Flight 101, I mean, 102 minutes": a unit after a number that names
            // something may be a second fact ("flight 101, 102 minutes long").
            if fixed.count == 2, start > 0, labels.contains(tokens[start - 1].bare) { return nil }
        }
        return start
    }

    private enum Kind { case number, day, name }

    private static func kind(_ word: String, opensClause: Bool) -> Kind? {
        let bare = bare(word)
        // Digits only: "iOS 17, I mean, M2" names a model, not a number.
        if bare.contains(where: \.isNumber) { return bare.contains(where: \.isLetter) ? nil : .number }
        if weekdays.contains(bare) { return .day }
        // A capital that opens a sentence says nothing about a name, nor does "I".
        guard bare != "i", !bare.hasPrefix("i'") else { return nil }
        return !opensClause && word.first?.isUppercase == true ? .name : nil
    }

    /// The index of the last word of the cue phrase starting at `index`.
    /// Words inside a cue may carry a comma ("no, wait").
    private static func match(_ cues: [[String]], in tokens: [Token], at index: Int) -> Int? {
        for cue in cues where index + cue.count <= tokens.count {
            let words = tokens[index..<index + cue.count]
            guard zip(words, cue).allSatisfy({ $0.bare == $1 }),
                  !words.contains(where: { $0.word.contains(where: { "\"“”«»".contains($0) }) }) else { continue }
            let inner = words.dropLast().allSatisfy { !$0.word.hasSuffix(".") && !$0.word.hasSuffix("?") }
            // The cue is set off: "Tuesday, no wait, Wednesday".
            if inner, words.last?.word.hasSuffix(",") == true { return index + cue.count - 1 }
        }
        return nil
    }

    /// Whether a quotation opened before `index` is still open there.
    private static func insideQuote(_ tokens: [Token], before index: Int, from quote: Quote) -> Bool {
        var quote = quote
        for token in tokens[..<index] { quote.read(token.word) }
        return quote.isOpen
    }

    private static func endsSentence(_ word: String) -> Bool { word.last.map { ".!?".contains($0) } ?? false }

    // MARK: Questions

    private static let auxiliaries: Set<String> = [
        "can", "could", "would", "will", "should", "shall", "do", "does", "did", "is", "are", "was", "were", "have",
        "has", "had", "may", "might", "must", "isn't", "aren't", "don't", "doesn't", "didn't", "can't", "won't",
        "wouldn't", "couldn't", "shouldn't",
    ]
    private static let subjects: Set<String> = [
        "i", "you", "we", "they", "he", "she", "it", "this", "that", "there", "these", "those", "anyone", "someone",
    ]
    private static func opensNounPhrase(_ word: String) -> Bool {
        determiners.contains(word) || subjects.contains(word) || objectPronouns.contains(word)
    }

    /// "what time is it", "how long is the call": a noun (or "long", "much")
    /// after the question word. "What matters is…" and "What happened is…"
    /// have a verb there and state something.
    private static func asksAbout(_ questionWord: String, _ word: String) -> Bool {
        if questionWord == "how" { return ["long", "much", "many", "far", "often", "old", "soon", "big", "late"].contains(word) }
        return !subjects.contains(word) && !word.hasSuffix("s") && !word.hasSuffix("ed")
    }

    private static let questionWords: Set<String> = ["what", "why", "how", "where", "when", "who", "which", "whose"]
    /// Question words that can take a noun before their verb ("what time is it",
    /// "how long is it"); "when Sam is free" is a clause, not a question.
    private static let nounQuestionWords: Set<String> = ["what", "which", "whose", "how"]
    private static let determiners: Set<String> = [
        "the", "a", "an", "my", "your", "his", "our", "their", "its", "this", "that", "these", "those",
    ]
    private static let objectPronouns: Set<String> = ["me", "him", "her", "us", "them"]

    /// `text` with a question mark on each line's last sentence when the
    /// model left it without a final mark and it asks: an auxiliary before
    /// its subject ("can you send it") or a question word before one ("when
    /// is the call"). "When I get home, call me" stays.
    static func askingQuestions(_ text: String) -> String {
        // A line inside a quotation is literal: The password is "red\ncan you help\nblue".
        let quoted = TidyText.quoteMask(Array(text))
        var offset = 0
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            defer { offset += line.count + 1 }
            if offset > 0, quoted[offset - 1] { return String(line) }
            let line = String(line)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let last = trimmed.last, last.isLetter || last.isNumber,
                  // A quotation hides where the sentence starts: He said "Hello. How are you" and left.
                  !trimmed.contains(where: { "\"“”«»".contains($0) }) else { return line }
            // The last sentence: after a mark followed by a space, so "1.2" splits nothing.
            let sentence = trimmed.ranges(of: #/[.!?]\s/#).last.map { String(trimmed[$0.upperBound...]) } ?? trimmed
            let words = sentence.split(separator: " ").map { bare(String($0)) }.filter { !$0.isEmpty }
            // "Should you need help, call me": an inverted condition, not a question.
            if let first = words.first, ["should", "had", "were"].contains(first), sentence.contains(",") { return line }
            guard words.count >= 2, asks(words) else { return line }
            return trimmed + "?"
        }.joined(separator: "\n")
    }

    private static func asks(_ words: [String]) -> Bool {
        // "do you", but "do it now" and "have this ready by noon" are instructions.
        if words[0] == "do" || words[0] == "have" { return ["i", "you", "we", "they"].contains(words[1]) }
        // Not "May you…" (a wish) or "Don't you worry" (an instruction).
        if auxiliaries.contains(words[0]), words[0] != "may", !words[0].hasSuffix("n't") { return subjects.contains(words[1]) }
        // "when is the call", "what time is it", but not "where it is" or
        // "What was promised never arrived".
        if questionWords.contains(words[0]) {
            return (auxiliaries.contains(words[1]) && (words.count == 2 || opensNounPhrase(words[2])))
                || (nounQuestionWords.contains(words[0]) && words.count > 2 && auxiliaries.contains(words[2])
                    && asksAbout(words[0], words[1]))
        }
        // "what's the plan", "where're they", "who's coming"; but "What's left
        // goes in the trash" and "What's worse, we missed it" are statements.
        guard let apostrophe = words[0].firstIndex(of: "'") else { return false }
        let next = words[1]
        return questionWords.contains(String(words[0][..<apostrophe])) && !words.dropFirst().contains(where: auxiliaries.contains)
            && (determiners.contains(next) || subjects.contains(next) || objectPronouns.contains(next) || words.count <= 2)
    }

    /// Lowercased, without the punctuation around it.
    private static func bare(_ word: String) -> String {
        word.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols)).lowercased()
            .replacingOccurrences(of: "’", with: "'")
    }
}

/// Resolve spoken corrections without seeing a field or a writer answer.
enum TakebackResolver {
    private enum Cue { case firm, alone, aside, lead, negation }

    struct ResolvedTranscript {
        var text: String
        var withdrawn: [[String]] = []
        var retainedTerms: [String] = []
        var preserveContent = false
    }

    static func resolve(_ raw: String, terms: [String] = []) -> ResolvedTranscript {
        var result = ResolvedTranscript(text: raw)
        // Each edit consumes a marker. Read the new clause before resolving
        // the next one, so "Priya, I mean Arun, I mean Devika" has one target.
        while takeback(&result, terms: terms) {}
        return result
    }

    private static func takeback(_ result: inout ResolvedTranscript, terms: [String]) -> Bool {
        let text = result.text
        let tokens = ValidationGate.tokens(text)
        guard tokens.dropFirst().contains(where: { $0.startsClause && correctionOpeners.contains($0.word) }) else { return false }
        let notes = PromptV1.spelledWords(text)
        let spoken = tokens.filter { token in
            !notes.contains { $0.span.contains(token.original.startIndex) && $0.span.lowerBound != token.original.startIndex }
        }
        let said = spoken.map(\.word)
        var names = Set(spoken.indices.filter { spoken[$0].isName })
        for i in spoken.indices where i > 0 && spoken[i].capitalized && !spoken[i].startsClause &&
            ValidationGate.months.contains(said[i]) && recipientVerbs.contains(said[i - 1]) {
            names.insert(i)
        }
        var dictionary: [Int: (start: Int, term: String)] = [:]
        for term in terms.sorted(by: { $0.count > $1.count }) where !term.isEmpty {
            for range in ReplacementEngine.protectedRanges([term], in: text) {
                let indices = spoken.indices.filter { range.contains(spoken[$0].original.startIndex) }
                guard let first = indices.first, let last = indices.last else { continue }
                names.formUnion(indices)
                if dictionary[last] == nil { dictionary[last] = (first, term) }
            }
        }
        func negates(_ local: ArraySlice<String>, at: Int, until next: Int) -> Bool {
            var phrase = said[(at + 1)..<next]
            // "The Blue one" refers to "Blue Room", but "room one" after
            // "room five" names a different room. Resolve this before digits.
            for i in phrase.indices where phrase[i] == "one" {
                guard ValidationGate.openingNumber(Array(phrase[i...]))?.count == 1 else { continue }
                let beforeOne = phrase[..<i]
                guard let previous = beforeOne.last, !ValidationGate.numberLike(previous),
                      ["this", "that", "the"].contains(previous) || (beforeOne.dropLast().last == "the" &&
                        !zip(local, local.dropFirst()).contains { $0 == previous && ValidationGate.numberLike($1) }),
                      i + 1 == next || articlesAndPrepositions.contains(said[i + 1]) || courtesies.contains(said[i + 1]) else { continue }
                phrase[i] = "it"
            }
            func quantities(_ words: ArraySlice<String>) -> [String] {
                let values = words.indices.map { i in
                    String(spoken[i].numberPrefix).replacingOccurrences(of: "−", with: "-") + words[i]
                }
                return ValidationGate.withDigits(values[...])
            }
            let negated = quantities(phrase).filter { !articlesAndPrepositions.contains($0) && !courtesies.contains($0) }
            guard !negated.isEmpty else { return false }
            let earlier = quantities(local).filter { !articlesAndPrepositions.contains($0) }
            // "That one" can stand for an omitted noun phrase. Each explicit
            // part on either side must still occur in order in this clause.
            var rest = earlier[...]
            for part in negated.split(whereSeparator: { ["this", "that", "it"].contains($0) }) {
                guard let start = rest.indices.first(where: { rest[$0...].starts(with: part) }) else { return false }
                rest = rest[(start + part.count)...]
            }
            return true
        }

        var quote = SpokenRepairs.Quote()
        var cursor = text.startIndex
        for at in spoken.indices where at > 0 && spoken[at].startsClause {
            guard let (phrase, cue) = corrections.first(where: { said[at...].starts(with: $0.0) }) else { continue }
            let marker = spoken[at].original.startIndex
            quote.read(text[cursor..<marker])
            cursor = marker
            guard !quote.isOpen else { continue }
            var next = at + phrase.count
            let inside = spoken[(at + 1)..<next]
            guard !inside.contains(where: \.startsSentence), commaInside.contains(phrase) || !inside.contains(where: \.startsClause) else { continue }
            if cue == .alone, next < said.count, !spoken[next].startsClause { continue }
            var end = at
            var start = spoken[..<end].lastIndex(where: \.startsClause) ?? 0
            let whole = cue == .firm || cue == .alone
            while start > 0, end == start + 1, chained.contains(said[start]),
                  !spoken[start].startsSentence || scratches.contains(phrase) || cue == .alone {
                end = start
                start = spoken[..<end].lastIndex(where: \.startsClause) ?? 0
            }
            if let note = notes.last(where: { $0.span.upperBound <= spoken[at].original.startIndex }),
               start > 0, note.span.contains(spoken[start - 1].original.startIndex), !spoken[start].startsSentence {
                start = spoken[..<start].lastIndex(where: \.startsClause) ?? 0
            }
            let clause = start..<end
            let previous = said[end - 1]
            if next == said.count {
                guard start > 0, !spoken[at].startsSentence, scratches.contains(phrase) || phrase == ["delete", "that"] || phrase == ["never", "mind"] else { continue }
                result.text = String(text[..<spoken[start].original.startIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                result.withdrawn.append(Array(said[clause]))
                result.preserveContent = true
                return true
            }
            if cue == .negation {
                guard let replacement = spoken[(at + 1)...].firstIndex(where: \.startsClause),
                      !spoken[replacement].startsSentence else { continue }
                next = replacement
            } else if !whole {
                guard !spoken[next].startsSentence, !spoken[at].startsSentence ||
                    (phrase == ["i", "mean"] && ValidationGate.calendarWords.contains(previous)) else { continue }
            }
            let cueEnd = next
            if said[next...].starts(with: ["i", "meant"]) { next += 2 }
            guard next < said.count else { continue }
            let stop = spoken[(next + 1)...].firstIndex(where: \.startsClause) ?? spoken.count
            let replacement = said[next..<stop]
            let item = replacement.drop(while: { $0 == "the" }).dropLast(replacement.last == "instead" ? 1 : 0)
            let name = (1...3).contains(item.count) && item.indices.allSatisfy(names.contains) && !item.contains(where: pronouns.contains)
            let amount = ValidationGate.openingNumber(Array(replacement)).flatMap { $0.count == replacement.count ? $0.value : nil }
            let label = collectiveRecipients.contains(Array(replacement)) || amount != nil
            let standalone = clause.count == 1 && spoken[start].capitalized && !ValidationGate.calendarWords.contains(previous)
            let targets = standalone ? [start] : clause.filter(names.contains)
            let calendar = isCalendar(replacement)
            let quantity = replacement.count == 2 && Int(said[next]) != nil && SpokenRepairs.units.contains(said[next + 1])
            var cut = end
            var tail = end
            let anchor = clause.last(where: { said[$0] == replacement.first && names.contains($0 + 1) })
                ?? clause.last(where: { said[$0] == replacement.first })
            if cue == .negation, cueEnd == at + 2, name, item.count == 1,
               let target = targets.first(where: { said[$0] == said[at + 1] }),
               !names.contains(target - 1), !names.contains(target + 1),
               targets.last(where: { said[$0] == said[at + 1] }) == target {
                cut = target
                tail = target + 1
            } else if whole && !name {
                cut = start
                if replacement.first == "only", let on = clause.last(where: { said[$0] == "on" }), replacement.dropFirst().first == "on" { cut = on }
            } else if quantity, !calendar, Int(previous) != nil,
                      end == start + 1 || (!SpokenRepairs.labels.contains(said[end - 2]) && !ValidationGate.numberLike(said[end - 2])) {
                cut = numberStart(said[clause])
            } else if calendar, isCalendar(said[(end - 1)..<end]) || ValidationGate.numberLike(previous) ||
                        said[clause].suffix(2).elementsEqual(["p", "m"]) || said[clause].suffix(2).elementsEqual(["a", "m"]) {
                let suffix = ValidationGate.numberLike(previous) ? 0 : (previous == "m" ? 2 : 1)
                cut = numberStart(said[clause].dropLast(suffix))
                if ["am", "pm", "m"].contains(previous), cut < end - suffix,
                   isUnqualifiedTime(spoken[next..<stop]) {
                    tail = end - suffix
                }
                if start == end - 1, start >= 2, previous.count == 4, Int(previous) != nil,
                   !spoken[start].startsSentence,
                   text[spoken[start - 1].original.endIndex..<spoken[start].original.startIndex].trimmingCharacters(in: .whitespaces) == ",",
                   let month = said[..<start].suffix(4).lastIndex(where: ValidationGate.months.contains),
                   !spoken[(month + 1)..<start].contains(where: \.startsClause), isDayOfMonth(said[(month + 1)..<start]) {
                    if replacement.contains(where: ValidationGate.calendarWords.contains) {
                        start = spoken[...month].lastIndex(where: \.startsClause) ?? 0
                        cut = month
                        if month > start, said[month - 1] == said[next], articlesAndPrepositions.contains(said[next]) { cut -= 1 }
                    } else if replacement.count != 1 || said[next].count != 4 || amount == nil { continue }
                } else if let anchor, articlesAndPrepositions.contains(said[anchor]), isCalendar(said[(anchor + 1)..<end]) {
                    cut = anchor
                } else if cut > start, isDayOfMonth(said[cut..<end]) {
                    let day = said[cut - 1] == "the" ? cut - 1 : cut
                    if day > start, ValidationGate.months.contains(said[day - 1]) {
                        if !isDayOfMonth(replacement) { cut = day - 1 }
                        else if replacement.first == "the" { cut = day }
                    }
                } else if cut > start, ["morning", "afternoon", "evening", "noon", "midnight"].contains(previous),
                          ValidationGate.calendarWords.contains(said[cut - 1]) {
                    cut -= 1
                }
                if ["today", "tomorrow", "yesterday", "tonight"].contains(said[next]) {
                    if cut > start, ["next", "last", "this", "the"].contains(said[cut - 1]) { cut -= 1 }
                    if cut > start, ["on", "at", "in"].contains(said[cut - 1]) { cut -= 1 }
                }
            } else if let anchor, articlesAndPrepositions.contains(said[anchor]),
                      let boundary = anchoredEnd(said, names: names, anchor: anchor, end: end, replacement: replacement,
                                                 negation: cue == .negation ? said[(at + 1)..<cueEnd] : nil) {
                cut = anchor
                tail = boundary
            } else if let target = targets.last, target == end - 1, name || label {
                cut = target
                if let entry = dictionary[target], entry.start >= start, entry.start < target {
                    let canonical = ValidationGate.tokens(entry.term)
                    if canonical.count > 1, name, item.count == 1, canonical.count == target - entry.start + 1,
                       !entry.term.contains("-") || canonical.count > 2 {
                        result.retainedTerms.append(String(entry.term[..<canonical[canonical.count - 2].original.endIndex]))
                    } else { cut = entry.start }
                } else if cut > start, ValidationGate.honorifics.contains(said[cut - 1]) {
                    cut -= 1
                } else if cut > start, names.contains(cut - 1) {
                    guard cut > start + 1, ["the", "on"].contains(said[cut - 2]) else { continue }
                    cut -= 1
                } else if cut == start + 1, spoken[start].startsSentence, spoken[start].capitalized,
                          name, item.count > 1, !recipientVerbs.contains(said[start]) {
                    // The first word could belong to the old name. Don't
                    // splice a full replacement onto a possible first name.
                    continue
                }
                if cut > start, said[cut - 1] == "the", replacement.first == "the" { cut -= 1 }
            } else if let target = targets.last, name, item.count == 1, targets.count == 1, cue != .negation {
                let ending = said[(target + 1)..<end]
                guard !ending.contains(where: personalPronouns.contains),
                      !ending.indices.contains(where: { i in collectiveRecipients.contains { ending[i...].starts(with: $0) } }) else { continue }
                cut = target
                tail = target + 1
            } else if let match = repeatedInstruction(said, clause: clause, replacement: replacement, names: names) {
                cut = dictionary[match]?.start ?? match
            }
            guard cut < end, cue != .negation || negates(said[cut..<tail], at: at, until: cueEnd) else { continue }
            if cut > start, said[cut - 1] == "point", ValidationGate.numberLike(said[cut]) { continue }
            if name, spoken[cut].startsSentence {
                result.retainedTerms.append(String(spoken[item.startIndex].original))
            }
            // Paired delimiters belong to the item. A bracket around the
            // whole correction, as in "(Priya, I mean Arun)", stays outside.
            func wrapped(_ range: Range<Int>) -> Range<String.Index> {
                var lower = spoken[range.lowerBound].numberPrefix.startIndex
                let last = spoken[range.upperBound - 1]
                var upper = last.original.endIndex
                if last.hasPercent { upper = text.index(after: upper) }
                while lower > text.startIndex, upper < text.endIndex {
                    var opening = text.index(before: lower)
                    var closing = upper
                    while opening > text.startIndex, text[opening].isWhitespace { opening = text.index(before: opening) }
                    while closing < text.endIndex, text[closing].isWhitespace { closing = text.index(after: closing) }
                    guard closing < text.endIndex, closingDelimiter[text[opening]] == text[closing] else { break }
                    lower = opening
                    upper = text.index(after: closing)
                }
                return lower..<upper
            }
            let old = wrapped(cut..<tail)
            let new = wrapped(next..<stop)
            var resolved = String(text[..<old.lowerBound])
            if tail < end {
                resolved += text[new]
                resolved += text[old.upperBound..<spoken[end - 1].original.endIndex]
                resolved += text[new.upperBound...]
            } else {
                // A quoted instruction may continue past the first clause.
                var replacementStart = new.lowerBound
                while replacementStart > spoken[next - 1].original.endIndex,
                      closingDelimiter[text[text.index(before: replacementStart)]] != nil {
                    replacementStart = text.index(before: replacementStart)
                }
                let currency = spoken[cut].currencySymbol
                let percent = spoken[tail - 1].hasPercent
                if !whole, currency != nil || percent, spoken[next].currencySymbol == nil, !quantity, !spoken[stop - 1].hasPercent {
                    let digits = text[spoken[next].original.startIndex..<spoken[stop - 1].original.endIndex]
                    let value: String
                    if digits.allSatisfy({ $0.isNumber || $0 == "," || $0 == "." }) { value = String(digits) }
                    else if let amount { value = String(amount) }
                    else { continue }
                    resolved += text[replacementStart..<spoken[next].original.startIndex]
                    if let currency { resolved.append(currency) }
                    resolved += value
                    if percent { resolved.append("%") }
                    resolved += text[spoken[stop - 1].original.endIndex...]
                } else {
                    resolved += text[replacementStart...]
                }
            }
            result.text = resolved
            result.withdrawn.append(Array(said[cut..<tail]))
            // Dropping a retained ending or changing a number can leave all
            // names intact. These edits also require the words in order.
            if tail < end || label || calendar || quantity { result.preserveContent = true }
            return true
        }
        return false
    }

    private static let closingDelimiter: [Character: Character] = [
        "(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "“": "”", "‘": "’", "«": "»"
    ]

    private static func isUnqualifiedTime(_ tokens: ArraySlice<ValidationGate.Token>) -> Bool {
        let time = tokens.dropFirst(tokens.first?.word == "at" ? 1 : 0)
        guard let hour = time.first, let value = ValidationGate.openingNumber([hour.word])?.value,
              (1...12).contains(value), time.allSatisfy({ $0.numberPrefix.isEmpty && !$0.hasPercent }) else { return false }
        let minutes = time.dropFirst()
        guard let first = minutes.first else { return true }
        let separator = hour.original.base[hour.original.endIndex..<first.original.startIndex]
        guard separator == ":" || separator.allSatisfy(\.isWhitespace),
              let number = ValidationGate.openingNumber(minutes.map(\.word)) else { return false }
        return number.count == minutes.count && (0...59).contains(number.value)
    }

    private static func numberStart(_ words: ArraySlice<String>) -> Int {
        var start = words.endIndex
        while start > words.startIndex, ValidationGate.numberLike(words[start - 1]) { start -= 1 }
        guard start < words.endIndex else { return start }
        var integerEnd = words.endIndex
        if start >= words.startIndex + 2, words[start - 1] == "point", ValidationGate.numberLike(words[start - 2]) {
            integerEnd = start - 1
            start = integerEnd
            while start > words.startIndex, ValidationGate.numberLike(words[start - 1]) { start -= 1 }
        }
        // Only join “and” within a cardinal, not between two amounts.
        var candidate = start
        while candidate > words.startIndex, words[candidate - 1] == "and" || words[candidate - 1] == "a" {
            candidate -= 1
            if words[candidate] == "and", candidate == words.startIndex || !ValidationGate.numberLike(words[candidate - 1]) { break }
            while candidate > words.startIndex, ValidationGate.numberLike(words[candidate - 1]) { candidate -= 1 }
            let integer = words[candidate..<integerEnd]
            if ValidationGate.openingNumber(Array(integer))?.count == integer.count { start = candidate }
            if words[candidate] == "a" { break }
        }
        if start > words.startIndex, ["minus", "negative", "plus", "positive"].contains(words[start - 1]),
           start == words.startIndex + 1 || !ValidationGate.numberLike(words[start - 2]) { start -= 1 }
        return start
    }

    private static func isDayOfMonth(_ phrase: ArraySlice<String>) -> Bool {
        let words = ValidationGate.withDigits(phrase.drop(while: { $0 == "the" }))
        return words.count == 1 && ValidationGate.dayOfMonth(words[0]) != nil
    }

    private static func isCalendar(_ phrase: ArraySlice<String>) -> Bool {
        let content = ValidationGate.withDigits(phrase).filter { !articlesAndPrepositions.contains($0) && $0 != "slot" }
        return !content.isEmpty && content.allSatisfy { ValidationGate.calendarWords.contains($0) || Int($0) != nil || $0.hasPrefix("ordinal") }
    }

    private static func anchoredEnd(_ said: [String], names: Set<Int>, anchor: Int, end: Int,
                                    replacement: ArraySlice<String>, negation: ArraySlice<String>?) -> Int? {
        let old = said[(anchor + 1)..<end].drop(while: { $0 == "the" })
        let new = replacement.dropFirst().drop(while: { $0 == "the" })
        guard !old.isEmpty, !new.isEmpty else { return nil }
        if isCalendar(old), isCalendar(new) { return end }
        let oldName = old.indices.prefix(while: names.contains)
        let newName = new.indices.prefix(while: names.contains)
        if oldName.isEmpty {
            guard negation != nil, old.count <= 2, new.count <= 2, !old.indices.contains(where: names.contains) else { return nil }
            return end
        }
        guard oldName.count <= 2 else { return nil }
        let boundary = old.startIndex + oldName.count
        if newName.isEmpty {
            guard oldName.count == 2, boundary == end, said[anchor...].starts(with: ["on", "the"]),
                  replacement.starts(with: ["on", "the"]), new.count == 1,
                  !new.contains(where: ValidationGate.calendarWords.contains), !new.contains(where: pronouns.contains), !new.indices.contains(where: names.contains) else { return nil }
            return end
        }
        let rest = new.dropFirst(newName.count)
        let ending = old[boundary...]
        let normalized = ValidationGate.withDigits(ending)
        let repeatsEnding = negation.map { ValidationGate.withDigits($0).suffix(normalized.count).elementsEqual(normalized) } ?? false
        if rest.isEmpty && !repeatsEnding { return boundary }
        guard rest.elementsEqual(ending) || (repeatsEnding && !ending.indices.contains(where: names.contains)) else { return nil }
        return end
    }

    private static func repeatedInstruction(_ said: [String], clause: Range<Int>, replacement: ArraySlice<String>, names: Set<Int>) -> Int? {
        let end = clause.upperBound
        let next = replacement.startIndex
        if replacement.count >= 2, said[clause.lowerBound] == replacement.first,
           clause.count == 3, ValidationGate.honorifics.contains(said[clause.lowerBound + 1]), names.contains(next + 1) { return clause.lowerBound }
        for start in clause {
            let old = said[start..<end]
            guard old.count >= 2 else { continue }
            let prefix = zip(old, replacement).prefix(while: ==).count
            if prefix >= 2, old.dropFirst(prefix).count <= 2, !old.dropFirst(prefix).isEmpty,
               old.dropFirst(prefix).indices.allSatisfy(names.contains), names.contains(next + prefix), next + prefix < replacement.endIndex { return start }
            guard replacement.count >= old.count else { continue }
            let differences = zip(old.indices, replacement.indices).filter { said[$0] != said[$1] }
            if old.count >= 4, old.count == replacement.count, old.dropFirst().dropLast().elementsEqual(replacement.dropFirst().dropLast()),
               names.contains(end - 1), names.contains(replacement.endIndex - 1), !names.contains(start), !names.contains(next) { return start }
            guard differences.count == 1, let (a, b) = differences.first,
                  names.contains(a) && names.contains(b) || ValidationGate.calendarWords.contains(said[a]) && ValidationGate.calendarWords.contains(said[b]) ||
                  (prefix >= 2 && old.last == replacement.last && !names.contains(a)) else { continue }
            return start
        }
        return nil
    }

    private static let correctionOpeners = Set(corrections.compactMap { $0.0.first })
    private static let recipientVerbs: Set<String> = ["ask", "call", "tell", "email", "message", "invite", "notify", "contact", "text", "send", "ping"]
    private static let personalPronouns: Set<String> = ["him", "her", "them", "us", "me", "you"]
    private static let pronouns = personalPronouns.union(["it", "that", "this"])
    private static let collectiveRecipients: Set<[String]> = [["everyone"], ["the", "team"], ["all", "of", "us"], ["the", "group"]]
    private static let articlesAndPrepositions: Set<String> = ["a", "an", "the", "on", "at", "in", "to", "of", "for"]

    private static let courtesies: Set<String> = ["please", "kindly", "thanks"]

    /// The cues still one cue with a comma inside ("No, wait, ask Jones").
    private static let commaInside: Set<[String]> = [["no", "wait"], ["wait", "no"]]

    /// The `firm` cues that reach past a sentence-opening cue word into the sentence before.
    private static let scratches: Set<[String]> = [["scratch", "that"], ["strike", "that"]]

    private static let corrections: [([String], Cue)] = [
        (["scratch", "that"], .firm), (["strike", "that"], .firm), (["on", "second", "thought"], .firm),
        (["no", "wait"], .alone), (["wait", "no"], .alone), (["actually", "no"], .alone),
        (["actually", "wait"], .alone), (["never", "mind"], .alone), (["start", "over"], .alone),
        (["delete", "that"], .alone), (["forget", "that"], .alone), (["i", "changed", "my", "mind"], .alone),
        (["changed", "my", "mind"], .alone),
        (["wait"], .aside), (["sorry"], .aside), (["i", "mean"], .aside), (["or", "rather"], .aside),
        (["make", "that"], .lead), (["no"], .lead), (["actually"], .lead), (["not"], .negation),
    ]

    /// Cue words that can open the clause of a following correction
    /// (", no, scratch that,"), so that correction reaches past them. STT-3.7
    /// sometimes writes "uh" as "oh" ("Mac Mini- oh, I mean on the MacBook").
    private static let chained: Set<String> = ["no", "actually", "sorry", "wait", "okay", "ok", "so", "oh"]
}
