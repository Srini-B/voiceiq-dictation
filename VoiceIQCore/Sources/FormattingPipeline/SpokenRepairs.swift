import Foundation

/// English fixes a speech model leaves for the writer, made only where the
/// words themselves leave no doubt, so a dictation never loses what was
/// meant: a spoken self-correction keeps only the correction, and a question
/// the model left unpunctuated gets its question mark.
enum SpokenRepairs {
    private struct Token {
        var word: String
        let original: Substring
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
    private static let units: Set<String> = [
        "dollars", "euros", "pounds", "rupees", "percent", "people", "minutes", "hours", "days", "weeks", "months",
        "years", "am", "pm", "a.m", "p.m",
    ]
    /// Words a number names a thing after: "flight 101", "room 12".
    private static let labels: Set<String> = [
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
            let corrected = correctingLine(line, quote: quote)
            quote.read(line)
            return corrected
        }.joined(separator: "\n")
    }

    /// Which quotation marks are open.
    fileprivate struct Quote {
        var straight = false
        var curly = 0
        var single = false
        var straightSingle = false
        var isOpen: Bool { straight || curly > 0 || single || straightSingle }

        mutating func read(_ text: Substring) {
            func closesSingle(at i: String.Index) -> Bool {
                let after = text.base[text.base.index(after: i)...]
                if after.first?.isLetter == true { return false }
                // In 'the clients' request', the later closing mark belongs to the quotation.
                guard let previous = text[..<i].last, "sS".contains(previous), after.first?.isWhitespace == true else { return true }
                for j in after.indices where "'‘’".contains(after[j]) {
                    if after[..<j].last?.isWhitespace == true { return true }
                    if after[after.index(after: j)...].first?.isLetter != true { return false }
                }
                return true
            }
            for i in text.indices {
                switch text[i] {
                case "‘": single = true
                case "’":
                    if single && closesSingle(at: i) { single = false }
                case "'":
                    // An apostrophe in don't or clients' cannot open a quotation.
                    if straightSingle {
                        if closesSingle(at: i) { straightSingle = false }
                    } else if let previous = text[..<i].last {
                        straightSingle = !previous.isLetter && !previous.isNumber
                    } else {
                        straightSingle = true
                    }
                case "\"": straight.toggle()
                case "“", "«": curly += 1
                case "”", "»": curly = max(0, curly - 1)
                default: break
                }
            }
        }
    }

    private static func correctingLine(_ line: Substring, quote: Quote) -> String {
        // Empty words keep runs of spaces: Type "a  b" into the field.
        var tokens = line.split(separator: " ", omittingEmptySubsequences: false).map { Token(word: String($0), original: $0) }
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
        for token in tokens[..<index] { quote.read(token.original) }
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
    private static let markers = [["i", "mean"], ["no", "wait"], ["sorry"], ["actually"], ["not"]]
    private static let groups: Set<[String]> = [["everyone"], ["the", "team"], ["all", "of", "us"], ["the", "group"]]
    private static let clauseLeadIns: Set<String> = [
        "ask", "send", "tell", "email", "call", "message", "ping", "text", "invite", "remind", "meet",
        "forward", "ignore", "note", "thank", "thanks", "hi", "hello", "hey", "dear"
    ]
    private static let leadWords: Set<String> = [
        "and", "or", "nor", "but", "yet", "so", "plus", "for", "to", "from", "with", "at", "on", "in", "by", "about",
        "not", "before", "after", "without", "over", "under", "between", "into", "onto", "through", "during", "until",
        "since", "against", "except", "than", "then", "only", "also", "even", "just", "never", "mind", "wait", "versus",
        "vs", "maybe", "skip", "review",
        "ask", "call", "tell", "email", "message", "invite", "notify", "contact", "text", "send", "ping", "remind",
        "choose", "select", "pick", "assign", "appoint", "nominate", "prefer", "keep", "remove", "exclude", "replace",
        "use", "open", "test", "check", "tag", "meet", "add", "book", "include", "cc", "copy", "hi", "hey", "hello",
        "the", "a", "an", "dear", "thanks", "thank"
    ]
    private static let surnameParticles: Set<String> = [
        "van", "von", "de", "del", "da", "di", "al", "la", "las", "los", "der", "den", "dem"
    ]
    private static let pronouns: Set<String> = ["i", "you", "we", "he", "she", "it", "they", "me", "us", "him", "her", "them"]
    private static let asides = SpokenMarks.exclamations.union([
        "honestly", "frankly", "literally", "obviously", "anyway", "basically", "actually", "please", "well", "lol", "sir", "maam"
    ])
    static let excludedFromNames = leadWords.union(pronouns).union(asides)

    struct ResolvedTranscript {
        var text: String
        var withdrawn: [[String]] = []
        var retainedNames: [String] = []
        var retainedCommands: [String] = []
        var retainedTerms: [String] { retainedNames + retainedCommands }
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
        let words = tokens.map(\.word)
        let cues = tokens.indices.compactMap { i -> (Int, [String])? in
            guard i > 0, tokens[i].startsClause, !tokens[i].startsSentence,
                  let marker = markers.first(where: { words[i...].starts(with: $0) }) else { return nil }
            return (i, marker)
        }
        guard !cues.isEmpty else { return false }
        var spokenQuotes: [Range<Int>] = []
        if words.contains("quote") {
            _ = SpokenMarks.layout(in: text, language: "en") { spokenQuotes.append($0) }
        }
        let notes = PromptV1.spelledWords(text).map(\.span)
        let dictionary = ReplacementEngine.protectedRanges(terms.filter { !$0.isEmpty }, in: text)
        func spellingUnit(_ i: Int) -> Bool {
            if notes.contains(where: { $0.contains(tokens[i].original.startIndex) }) { return true }
            // A detached “two Bs” has no preceding word for the spelling parser.
            return i > 0 && words[i].count == 2 && words[i].last == "s"
                && ["two", "three", "2", "3", "double", "triple"].contains(words[i - 1])
        }
        func inferred(_ i: Int) -> Bool {
            guard tokens[i].capitalized, tokens[i].original.dropFirst().first?.isLowercase == true,
                  !excludedFromNames.contains(words[i]), !spellingUnit(i),
                  !dictionary.contains(where: { $0.contains(tokens[i].original.startIndex) }) else { return false }
            if words[i] == "may" { return i > 0 && ["ask", "call", "tell", "email", "invite"].contains(words[i - 1]) }
            return !ValidationGate.calendarWords.contains(words[i])
        }
        func opensClause(_ i: Int) -> Bool {
            guard i > 0 else { return true }
            let gap = text[tokens[i - 1].original.endIndex..<tokens[i].original.startIndex]
            return tokens[i].startsSentence || gap.contains { $0.isNewline || ":;—–([{\"“‘«".contains($0) }
                || gap.count > 1 && gap.last == "'"
        }
        // A pause after a cutoff is allowed, a connector inside a word isn't.
        func whole(_ range: Range<Int>) -> Bool {
            let start = tokens[range.lowerBound].original.startIndex
            if let left = text[..<start].last, !left.isWhitespace {
                guard closingDelimiter[left] != nil, text[..<start].dropLast().last?.isLetter != true else { return false }
            }
            let end = tokens[range.upperBound - 1].original.endIndex
            let tail = text[end...]
            if tail.first.map("'’‐‑-_.".contains) == true, tail.dropFirst().first?.isLetter == true { return false }
            let listed = terms.contains(String(text[start..<end]))
            for i in range.dropFirst() {
                let gap = text[tokens[i - 1].original.endIndex..<tokens[i].original.startIndex]
                if gap.last == "." {
                    guard listed, tokens[i - 1].original.count == 1, tokens[i].original.count == 1 else { return false }
                } else if !listed && gap.contains(where: "'’‐‑-_/".contains) { return false }
            }
            return true
        }
        // A Dictionary entry is indivisible. Never extend it with adjacent capitals.
        func nameEnding(at end: Int) -> Range<Int>? {
            let last = end - 1
            let matches = dictionary.filter { $0.contains(tokens[last].original.startIndex) }
            if let match = matches.min(by: { $0.lowerBound < $1.lowerBound }) {
                guard terms.contains(String(text[match])), matches.allSatisfy({ $0.upperBound == tokens[last].original.endIndex }),
                      let start = tokens.firstIndex(where: { $0.original.startIndex == match.lowerBound }),
                      start < last || !excludedFromNames.contains(words[last]), !(start..<end).contains(where: spellingUnit) else { return nil }
                return start..<end
            }
            guard inferred(last) else { return nil }
            var start = last
            while start > 0, !tokens[start].startsClause, !opensClause(start),
                  !opensClause(start - 1) || tokens[start - 1].title != nil, inferred(start - 1) { start -= 1 }
            if start < last, tokens[start..<end].contains(where: { $0.original.dropFirst().contains(where: \.isUppercase) }) { return nil }
            return start..<end
        }
        func wrapped(_ range: Range<Int>) -> Range<String.Index> {
            var lower = tokens[range.lowerBound].numberPrefix.startIndex
            var upper = tokens[range.upperBound - 1].original.endIndex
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
        for (cue, marker) in cues {
            guard let name = nameEnding(at: cue), words[cue - 1].count > 1 else { continue }
            let start = name.lowerBound
            guard !tokens[start].followsInitial, tokens[start].precedingPeriod != .abbreviation,
                  !tokens[name].contains(where: { $0.period == .abbreviation }), whole(name) else { continue }
            if start > 0, !tokens[start].startsClause, !opensClause(start) {
                if surnameParticles.contains(words[start - 1]) || ValidationGate.honorifics.contains(words[start - 1]) { continue }
                if dictionary.contains(where: { $0.contains(tokens[start - 1].original.startIndex) }) { continue }
                if tokens[start - 1].capitalized, !opensClause(start - 1) { continue }
            }
            var next = cue + marker.count
            if words[cue] == "not" {
                guard let split = tokens[next...].firstIndex(where: \.startsClause),
                      words[next..<split].elementsEqual(words[start..<cue]) else { continue }
                next = split
            }
            guard next < tokens.count, !tokens[cue...next].contains(where: \.startsSentence) else { continue }
            let clauseEnd = tokens[(next + 1)...].firstIndex(where: \.startsClause) ?? tokens.count
            let replacement = Array(words[next..<clauseEnd])
            let label = groups.contains(replacement) || ValidationGate.openingNumber(replacement)?.count == replacement.count
            var end = clauseEnd
            // In “Ask Priya, I mean Arun to review it”, the instruction belongs to the command.
            if start > 0, ["ask", "tell", "invite", "remind"].contains(words[start - 1]),
               let to = words[(next + 1)..<clauseEnd].firstIndex(of: "to"), to + 1 < clauseEnd,
               tokens[to].original == "to", tokens[to + 1].original.first?.isLowercase == true,
               text[tokens[to - 1].original.endIndex..<tokens[to].original.startIndex].allSatisfy(\.isWhitespace) {
                end = to
            }
            guard label || nameEnding(at: end) == next..<end && whole(next..<end) else { continue }
            guard !tokens[next..<end].contains(where: { $0.period == .abbreviation }) else { continue }
            // Tokenization skips hesitations. Don't cross one, a quotation or a line break.
            guard (start..<(end - 1)).allSatisfy({ i in
                let token = tokens[i + 1]
                let numeric = i + 1 == next && token.original.first?.isNumber == true
                let boundary = numeric ? token.numberPrefix.startIndex : token.original.startIndex
                let gap = text[tokens[i].original.endIndex..<boundary]
                if numeric, token.currencySymbol != nil || gap.contains(where: { ".-".contains($0) }) { return false }
                return gap.allSatisfy {
                    $0.isWhitespace && !$0.isNewline || ",.-–—()[]{}\"“”‘’«»'".contains($0)
                }
            }) else { continue }
            let keepTitle = name.count > 1 && tokens[start].title != nil && tokens[next].title == nil
            if keepTitle && (label || dictionary.contains(where: { $0.contains(tokens[start].original.startIndex) })) { continue }
            let removed = (keepTitle ? start + 1 : start)..<cue
            let old = wrapped(removed), new = wrapped(next..<end)
            // Paired wrappers belong to the names. A delimiter left in the cue
            // could expose quoted words to the next correction pass.
            guard !text[old.upperBound..<new.lowerBound].contains(where: {
                closingDelimiter[$0] != nil || closingDelimiter.values.contains($0)
            }) else { continue }
            if let previous = text[..<old.lowerBound].last, TidyText.isWordCharacter(previous),
               TidyText.isWordCharacter(text[new.lowerBound]) { continue }
            var quote = SpokenRepairs.Quote()
            quote.read(text[..<old.lowerBound])
            guard !quote.isOpen else { continue }
            if !spokenQuotes.isEmpty {
                let edit = text.distance(from: text.startIndex, to: old.lowerBound)..<text.distance(from: text.startIndex, to: new.upperBound)
                if spokenQuotes.contains(where: { $0.overlaps(edit) }) { continue }
            }
            if start > 0, !tokens[start].startsClause, !opensClause(start), tokens[start - 1].capitalized,
               !clauseLeadIns.contains(words[start - 1]) {
                result.retainedNames.append(String(tokens[start - 1].original))
                continue
            }
            // Sentence capitalization alone cannot establish a name. Verify each
            // edit against its input before allowing another cue to consume it.
            let original = tokens.map(\.original)
            let target = text[original[start].startIndex..<original[cue - 1].endIndex]
            guard terms.contains(String(target)) || (keepTitle || !opensClause(start)) && name.allSatisfy(inferred) else {
                result.retainedNames.append(String(target))
                continue
            }
            let candidate = text.replacingCharacters(in: old.lowerBound..<new.lowerBound, with: "")
            guard ValidationGate.tokens(candidate).map(\.original) == Array(original[..<removed.lowerBound]) + original[next...] else { continue }
            result.withdrawn.append(Array(words[removed]))
            if start > 0, opensClause(start - 1), tokens[start - 1].capitalized {
                let opener = String(original[start - 1])
                if !opensClause(start), !tokens[start].startsClause, clauseLeadIns.contains(words[start - 1]) {
                    result.retainedCommands.append(opener)
                } else {
                    result.retainedNames.append(opener)
                }
            }
            if opensClause(start) && !label {
                result.retainedNames.append(String(text[tokens[next].original.startIndex..<tokens[end - 1].original.endIndex]))
            }
            let shortCommand = start == 1 && leadWords.contains(words[0]) && end == tokens.count
            result.preserveContent = result.preserveContent || keepTitle || label || shortCommand || end < clauseEnd
            result.text = candidate
            return true
        }
        return false
    }

    private static let closingDelimiter: [Character: Character] = [
        "(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "“": "”", "‘": "’", "«": "»"
    ]
}
