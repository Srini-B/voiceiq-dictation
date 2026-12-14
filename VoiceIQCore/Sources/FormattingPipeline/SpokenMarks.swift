// Adapted from Hex (github.com/anomalyco/hex, src/dictation/{filler_words,spoken_formatting,
// spoken_symbols}.rs and style.rs at 012bdbbe). MIT licence, Copyright (c) 2026 Christopher
// Langton; see THIRD_PARTY_NOTICES.md.
import Foundation

/// Layout and symbols said by name, in English and Spanish: "new line" and
/// "new paragraph" become line breaks, "open quote" … "close quote" (or
/// "quote" … "unquote") quotation marks, and "comma", "question mark",
/// "full stop" ("period" at the end of a line), "hashtag", "underscore" and
/// the like their marks, joined to their neighbours as
/// typed text is. Matching ignores case and Spanish accents and needs whole
/// words, so "newline", "commas" or "the colonel" stay. The commas, full
/// stops and spaces a speech model puts around a spoken mark go with it.
enum SpokenMarks {
    private enum Layout {
        case lineBreak(String)
        case openQuote
        case closeQuote
    }

    private static let englishLayouts: [([String], Layout)] = [
        (["new", "paragraph"], .lineBreak("\n\n")),
        (["new", "line"], .lineBreak("\n")),
        (["line", "break"], .lineBreak("\n")),
        (["open", "quote"], .openQuote),
        (["close", "quote"], .closeQuote),
    ]

    private static let spanishLayouts: [([String], Layout)] = [
        (["nuevo", "parrafo"], .lineBreak("\n\n")),
        (["nueva", "linea"], .lineBreak("\n")),
        (["salto", "de", "linea"], .lineBreak("\n")),
        (["abrir", "comillas"], .openQuote),
        (["abre", "comillas"], .openQuote),
        (["cerrar", "comillas"], .closeQuote),
        (["cierra", "comillas"], .closeQuote),
    ]

    /// Which neighbour a symbol joins.
    private enum Join {
        /// The next word: "#release".
        case next
        /// Both words: "my_variable".
        case both
        /// The word before, with one space after: "done, thanks".
        case previous
    }

    /// Only names that are rarely prose. Not "slash", "underscore", "hyphen",
    /// "hashtag" or "at sign", which are verbs and nouns too ("to slash
    /// costs", "our hashtag is trending", "look at sign language"), nor
    /// "period" ("a trial period") or "colon" (the organ, and a surname: "Hi Colon").
    private static let englishSymbols: [([String], Character, Join)] = [
        (["comma"], ",", .previous),
        (["full", "stop"], ".", .previous),
        (["question", "mark"], "?", .previous),
        (["exclamation", "mark"], "!", .previous),
        (["exclamation", "point"], "!", .previous),
    ]

    /// None: "coma" is also a verb and a noun ("Espero que Juan coma bien",
    /// "Estuvo en coma"), "dos puntos" a score, "guion" a script.
    private static let spanishSymbols: [([String], Character, Join)] = []

    static func renderedCommand(_ words: ArraySlice<String>, in gap: Substring, leading: Bool) -> Bool {
        if let (_, symbol, _) = englishSymbols.first(where: { words.elementsEqual($0.0) }) {
            return gap.contains(symbol)
        }
        guard let (_, layout) = englishLayouts.first(where: { words.elementsEqual($0.0) }),
              case .lineBreak(let breaks) = layout else { return false }
        return leading || gap.filter(\.isNewline) == breaks
    }

    /// The words for `language`: Spanish for Spanish, otherwise English
    /// (also while the language is unknown), none for another language, so
    /// an English "coma" stays a word.
    private static func forLanguage<T>(_ english: [T], _ spanish: [T], _ language: String?) -> [T] {
        switch Tidy.primaryLanguage(language) {
        case "en": return english
        case "es": return spanish
        case nil: return english
        default: return []
        }
    }

    // MARK: Layout

    static func layout(in text: String, language: String? = nil, onQuote: (Range<Int>) -> Void = { _ in }) -> String {
        let layouts = forLanguage(englishLayouts, spanishLayouts, language)
        guard !layouts.isEmpty else { return text }
        let spanish = Tidy.primaryLanguage(language) == "es"
        let chars = Array(text)
        let address = TidyText.addressMask(chars)
        // Words already in quotation marks are literal: Type "new line" into the field.
        let quoted = TidyText.quoteMask(chars)
        var out: [Character] = []
        var index = 0
        // Where the "unquote" closing an open "quote" starts.
        var pendingUnquote: Int?
        // Whether a spoken "open quote" is waiting for its "close quote".
        var openQuote: Int?
        while index < chars.count {
            let wordStart = !address[index] && !quoted[index] && (index == 0 || !joinsIdentifier(chars[index - 1]))
            if pendingUnquote == index {
                pendingUnquote = nil
                index = write(.closeQuote, into: &out, chars, after: index + "unquote".count)
                continue
            }
            // "a new line of shoes", "my new paragraph"; and inside "quote …
            // unquote" the words are what is quoted.
            // Only after a mark ("Dear Sam, new paragraph", "Hello. New line."): "Press enter
            // for new line" and "Write new paragraph at the top" use the words as nouns.
            if wordStart, pendingUnquote == nil,
               let (layout, end) = layouts.lazy.compactMap({ words, layout in
                phraseEnd(words, in: chars, at: index, foldsAccents: spanish).map { (layout, $0) }
            }).first, !nounAfterLayout(chars, after: end), saysLayout(layout, chars, at: index, end: end),
               pairs(layout, chars, after: end, open: openQuote != nil, spanish: spanish) {
                if case .openQuote = layout { openQuote = index }
                if case .closeQuote = layout, let start = openQuote {
                    onQuote(start..<end)
                    openQuote = nil
                }
                index = write(layout, into: &out, chars, after: end)
                continue
            }
            // "a quote for the job", "my quote": the noun.
            if wordStart, pendingUnquote == nil, !spanish,
               !(wordBefore(chars, at: index).map { ["a", "an", "the", "my", "your", "our", "their", "this", "that", "one", "no"].contains($0) } ?? false),
               let end = phraseEnd(["quote"], in: chars, at: index),
               let close = unquote(in: chars, after: end, outside: quoted) {
                onQuote(index..<(close + "unquote".count))
                pendingUnquote = close
                index = write(.openQuote, into: &out, chars, after: end)
                continue
            }
            out.append(chars[index])
            index += 1
        }
        return String(out)
    }

    /// "open quote" only with a "close quote" after it, and "close quote" only
    /// after an "open quote": "Use the curly open quote symbol" describes the mark.
    private static func pairs(_ layout: Layout, _ chars: [Character], after end: Int, open: Bool, spanish: Bool) -> Bool {
        switch layout {
        case .lineBreak: return true
        case .closeQuote: return open
        case .openQuote:
            let closes = spanish ? [["cerrar", "comillas"], ["cierra", "comillas"]] : [["close", "quote"]]
            return (end..<chars.count).contains { index in
                (index == 0 || !TidyText.isWordCharacter(chars[index - 1]))
                    && closes.contains { phraseEnd($0, in: chars, at: index, foldsAccents: spanish) != nil }
            }
        }
    }

    /// Where the first whole-word "unquote" after `from` starts, when words
    /// come between: "quote unquote experts" is a figure of speech.
    private static func unquote(in chars: [Character], after from: Int, outside quoted: [Bool]) -> Int? {
        var wordsBetween = false
        for index in from..<chars.count {
            // A written "unquote" in quotation marks is a word, not the command.
            let wordStart = !quoted[index] && (index == 0 || !TidyText.isWordCharacter(chars[index - 1]))
            if wordStart, phraseEnd(["unquote"], in: chars, at: index) != nil { return wordsBetween ? index : nil }
            wordsBetween = wordsBetween || TidyText.isWordCharacter(chars[index])
        }
        return nil
    }

    private static func write(_ layout: Layout, into out: inout [Character], _ chars: [Character], after end: Int) -> Int {
        switch layout {
        case .lineBreak(let breaks):
            trimEnd(&out, also: ",;")
            out += breaks
            return skip(chars, from: end, also: ",.;:")
        case .openQuote:
            trimEnd(&out, also: "")
            if let last = out.last, !"\n([\"".contains(last) { out.append(" ") }
            out.append("\"")
            return skip(chars, from: end, also: ",.")
        case .closeQuote:
            trimEnd(&out, also: ",")
            out.append("\"")
            let next = skip(chars, from: end, also: "")
            if next < chars.count, TidyText.isWordCharacter(chars[next]) { out.append(" ") }
            return next
        }
    }

    // MARK: Symbols

    /// `comma` is what a spoken "comma" becomes; `Tidy.spoken` passes a
    /// placeholder so `layout` can tell it from a comma the model wrote.
    static func symbols(in text: String, language: String? = nil, comma: Character = ",") -> String {
        let symbolWords = forLanguage(englishSymbols, spanishSymbols, language)
        guard !symbolWords.isEmpty else { return text }
        let spanish = Tidy.primaryLanguage(language) == "es"
        let chars = Array(text)
        let address = TidyText.addressMask(chars)
        // A quoted word is literal: The password is "comma".
        let quoted = TidyText.quoteMask(chars)
        var out: [Character] = []
        // Where the last symbol written ends, so trimming never removes it.
        var floor = 0
        var index = 0
        while index < chars.count {
            let wordStart = !address[index] && !quoted[index] && (index == 0 || !joinsIdentifier(chars[index - 1]))
            if wordStart, let (symbol, join, end) = symbolWords.lazy.compactMap({ words, symbol, join -> (Character, Join, Int)? in
                guard let end = phraseEnd(words, in: chars, at: index, foldsAccents: spanish),
                      // A mark follows a word: "Colon biopsy results…" opens with the organ.
                      let before = wordBefore(chars, at: index), !namesTheMark(before),
                      chars[index].isLowercase || inGreeting(chars, before: index) && !chars[(index + 1)..<end].contains(where: \.isUppercase),
                      // "Replace comma with period", "Please fix comma placement": a mark next to
                      // another mark's name, or before a place, is talked about.
                      !marksNearby(chars, around: index, end: end), !beforePlace(chars, after: end),
                      words == ["comma"]
                          // A comma comes between words after a greeting and who it greets ("Dear
                          // Sam comma", "Hi team comma please review"). "Hi comma club members",
                          // "He typed, comma, nothing else" and "Note, comma, goes inside the
                          // quotes" may mean the word.
                          ? inGreeting(chars, before: index) && wordFollows(chars, after: end)
                          // "Move question mark to the end": an end mark follows a clause, and
                          // ends the line or comes before a word that opens one ("ready
                          // exclamation mark please test it"). "The Unicode question mark is
                          // U+003F" names the mark.
                          // A one-word clause is an exclamation said on its own ("Great exclamation
                          // mark see you soon"), never a word that describes the mark ("Double").
                          : endsClause(wordsInSentence(chars, before: index), chars, after: end) && opensClause(chars, after: end),
                      words != ["comma"] || !beforeCompound(chars, after: end, ["separated", "separate", "delimited", "splice", "splices", "rules", "key"]),
                      // "That's my final answer, full stop.": emphasis, said after a comma.
                      words != ["full", "stop"] || !afterComma(chars, at: index) || inGreeting(chars, before: index) else { return nil }
                return (symbol, join, end)
            }).first {
                if join != .next {
                    while out.count > floor, let last = out.last, TidyText.isSpace(last) || last == "," { out.removeLast() }
                }
                out.append(symbol == "," ? comma : symbol)
                floor = out.count
                index = skip(chars, from: end, also: ",.")
                if join == .previous, index < chars.count, !"\n,.;:!?)]\"".contains(chars[index]) { out.append(" ") }
                continue
            }
            out.append(chars[index])
            index += 1
        }
        return String(out)
    }

    private static func beforeCompound(_ chars: [Character], after end: Int, _ compounds: Set<String>) -> Bool {
        let start = skip(chars, from: end, also: "")
        var stop = start
        while stop < chars.count, TidyText.isWordCharacter(chars[stop]) { stop += 1 }
        return compounds.contains(String(chars[start..<stop]).lowercased())
    }

    /// The words of the sentence before `index`, lowercased; a spoken
    /// "quote" opens a new one: "He said open quote hello comma world".
    private static func wordsInSentence(_ chars: [Character], before index: Int) -> [String] {
        let start = chars[..<index].lastIndex { ".!?\n\"“«".contains($0) }.map { $0 + 1 } ?? 0
        let words = String(chars[start..<index]).split { !TidyText.isWordCharacter($0) && !"'’".contains($0) }
            .map { $0.lowercased() }
        return words.lastIndex(of: "quote").map { Array(words[($0 + 1)...]) } ?? words
    }

    /// Whether an end mark may follow `words`: a clause of two words or more,
    /// or one word said as an exclamation or a question of its own, unless a
    /// written mark follows: "Really question mark? I didn't type one." asks about it.
    private static func endsClause(_ words: [String], _ chars: [Character], after end: Int) -> Bool {
        if words.count > 1 { return true }
        let next = skip(chars, from: end, also: "")
        return words.count == 1 && exclamations.contains(words[0]) && !(next < chars.count && "?!".contains(chars[next]))
    }

    static let exclamations: Set<String> = [
        // Not "what" or "why": "What question mark? I didn't type one." asks about the mark.
        "great", "thanks", "wow", "yes", "yeah", "no", "ok", "okay", "sure", "hi", "hello", "hey", "congrats",
        "congratulations", "awesome", "perfect", "nice", "cool", "done", "sorry", "oops", "yay", "really", "seriously",
        "right", "agreed", "absolutely", "excellent", "amazing",
        "brilliant", "fantastic", "wonderful", "welcome", "cheers", "bye", "goodbye", "exactly", "indeed",
    ]

    /// Whether `index` comes two or three words into a sentence that opens
    /// with a greeting: "Dear Sam", "Hi team", "Thanks Priya".
    private static func inGreeting(_ chars: [Character], before index: Int) -> Bool {
        let words = wordsInSentence(chars, before: index)
        return (2...3).contains(words.count) && greetings.contains(words[0])
    }

    private static let greetings: Set<String> = ["hello", "hi", "hey", "dear", "thanks", "thank", "yes", "ok", "okay"]

    /// "question mark to the end", "comma here", "colon then space": the mark is placed, not written.
    private static func beforePlace(_ chars: [Character], after end: Int) -> Bool {
        beforeCompound(chars, after: end, [
            "to", "at", "after", "before", "with", "for", "in", "on", "into", "onto", "between", "from", "instead",
            "here", "there", "then", "placement", "usage", "rules", "key", "sign", "symbol",
        ])
    }

    private static let markNames: Set<String> = [
        "comma", "commas", "colon", "colons", "semicolon", "period", "dash", "hyphen", "question", "exclamation",
        "stop", "mark", "marks", "point", "slash", "underscore", "apostrophe", "bracket", "parenthesis",
    ]

    /// Whether another mark's name is within two words of the one at
    /// `index`…`end`: "comma or period", "colon for dash".
    private static func marksNearby(_ chars: [Character], around index: Int, end: Int) -> Bool {
        let words = { (text: ArraySlice<Character>) in String(text).split { !TidyText.isWordCharacter($0) }.map { $0.lowercased() } }
        let before = words(chars[..<index]).suffix(2)
        let after = words(chars[end...]).prefix(2)
        return before.contains(where: markNames.contains) || after.contains(where: markNames.contains)
    }

    /// Whether nothing but marks follows on the line, or a word that opens a
    /// clause: a pronoun, "please", "thanks", "so", "but", "also", "ok".
    private static func opensClause(_ chars: [Character], after end: Int) -> Bool {
        let start = skip(chars, from: end, also: ",.!?")
        guard start < chars.count, chars[start] != "\n" else { return true }
        if chars[end..<start].contains("."), chars[start].isUppercase { return true }
        // Spoken layout comes next: "Are you ready question mark close quote".
        if [["close", "quote"], ["unquote"], ["new", "line"], ["new", "paragraph"]]
            .contains(where: { phraseEnd($0, in: chars, at: start) != nil }) { return true }
        var stop = start
        while stop < chars.count, TidyText.isWordCharacter(chars[stop]) { stop += 1 }
        return [
            "i", "you", "we", "they", "he", "she", "it", "please", "thanks", "thank", "so", "but", "also", "ok",
            "okay", "yes", "no", "let", "hope", "see",
        ].contains(String(chars[start..<stop]).lowercased())
    }

    private static func afterComma(_ chars: [Character], at index: Int) -> Bool {
        var before = index
        while before > 0, TidyText.isSpace(chars[before - 1]) { before -= 1 }
        return before > 0 && chars[before - 1] == ","
    }

    /// Whether a word follows on the same line, after spaces, commas or periods.
    private static func wordFollows(_ chars: [Character], after end: Int) -> Bool {
        let next = skip(chars, from: end, also: ",.")
        return next < chars.count && (TidyText.isWordCharacter(chars[next]) || "\"“(".contains(chars[next]))
    }

    /// A line break only after a mark ("Dear Sam, new paragraph", "Hello.
    /// New line."): "Press enter for new line" and "Write new paragraph at the
    /// top" use the words as nouns. A quotation mark after any word that does
    /// not describe it.
    private static func saysLayout(_ layout: Layout, _ chars: [Character], at index: Int, end: Int) -> Bool {
        let before = wordBefore(chars, at: index)
        if case .lineBreak = layout {
            // Set off as a command: after a spoken mark ("Dear Sam comma new
            // paragraph"), or with a mark on both sides ("Hello. New line.",
            // "Thanks, new line, Sam"). "It's official. New paragraph styles
            // are live" and "Sure, new paragraph styles" are noun phrases, and
            // "shoes, new line, and socks" names a range.
            guard before == "" else { return false }
            var mark = index
            while mark > 0, TidyText.isSpace(chars[mark - 1]) { mark -= 1 }
            if chars[mark - 1] == "\u{E000}" { return true }
            // "She bought a car, new line, I think": a hedge after it ends the thought
            // "new line" is part of, so the words name something.
            if ",;".contains(chars[mark - 1]), hedgeEndsSentence(chars, after: end) { return false }
            let after = skip(chars, from: end, also: "")
            guard after == chars.count || ",.;:!?\n".contains(chars[after]) else { return false }
            let next = skip(chars, from: after, also: ",.;:!?")
            var stop = next
            while stop < chars.count, TidyText.isWordCharacter(chars[stop]) { stop += 1 }
            return !["and", "or", "but", "y", "o", "pero"].contains(String(chars[next..<stop]).lowercased())
        }
        return before.map { !describesLayout($0) } ?? false
    }

    /// Whether all that follows on the line, to the sentence's end, is a hedge: "I think.", "I guess".
    private static func hedgeEndsSentence(_ chars: [Character], after end: Int) -> Bool {
        let start = skip(chars, from: end, also: ",")
        let stop = chars[start...].firstIndex { ".!?\n".contains($0) } ?? chars.count
        let words = String(chars[start..<stop]).lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !TidyText.isWordCharacter($0) && $0 != "'" }.joined(separator: " ")
        return [
            "i think", "i guess", "i believe", "i suppose", "i think so", "i guess so", "i believe so", "i'd say",
            "i reckon", "i hope", "i heard", "i hear",
            "maybe", "probably", "apparently", "you know", "or so",
        ].contains(words)
    }

    /// Words before "new line" that make it a noun: "a new line of shoes",
    /// "this new line", "a soft line break".
    private static func describesLayout(_ word: String) -> Bool {
        namesTheMark(word) || ["soft", "hard", "brand", "whole", "first", "next", "last", "product"].contains(word)
    }

    /// "new line of products", "new line cook": a noun phrase, not the command.
    private static func nounAfterLayout(_ chars: [Character], after end: Int) -> Bool {
        let start = skip(chars, from: end, also: "")
        var stop = start
        while stop < chars.count, TidyText.isWordCharacter(chars[stop]) { stop += 1 }
        return ["of", "cook", "cooks", "item", "items", "manager", "managers", "worker", "workers", "break", "breaks"]
            .contains(String(chars[start..<stop]).lowercased())
    }

    /// The word before `index`, lowercased; "" when a mark comes between
    /// ("Done, comma"); nil when nothing does, at the start of a line.
    private static func wordBefore(_ chars: [Character], at index: Int) -> String? {
        var end = index
        while end > 0, TidyText.isSpace(chars[end - 1]) { end -= 1 }
        guard end > 0, chars[end - 1] != "\n" else { return nil }
        var start = end
        while start > 0, TidyText.isWordCharacter(chars[start - 1]) || "'’".contains(chars[start - 1]) { start -= 1 }
        return String(chars[start..<end]).lowercased().replacingOccurrences(of: "’", with: "'")
    }

    /// A word that makes the mark's name a noun: an article, a possessive,
    /// a demonstrative or quantifier ("one question mark left", "no comma
    /// after"), or a word describing the mark ("an Oxford comma", "a big
    /// question mark", "a bigger colon").
    private static func namesTheMark(_ word: String) -> Bool {
        [
            "a", "an", "the", "my", "your", "his", "her", "our", "their", "its", "this", "that", "these", "those",
            "one", "no", "any", "some", "every", "each", "another", "single", "extra", "missing", "stray",
            "trailing", "oxford", "serial", "big", "bigger", "huge", "giant", "inverted", "un", "una", "el", "la",
            "mi", "su", "este", "esta",
            // A title starts a name: "Dear Mr comma".
            "mr", "mrs", "ms", "dr", "prof",
            // A preposition makes it a noun: "came to full stop", "press enter for new line".
            "to", "for", "at", "of", "with", "in", "on", "from", "by", "about",
            // So does an instruction about the mark: "Add comma then space", "or comma there".
            "add", "type", "put", "insert", "use", "press", "delete", "remove", "or", "and", "need", "want",
        ].contains(word)
    }

    // MARK: Matching

    /// A word character, "_" or "-": "server_underscore_value" and "slash-command" are one word.
    /// A word character, "_", "-" or "/": "server_comma", "/comma/value" are written text.
    private static func joinsIdentifier(_ c: Character) -> Bool { TidyText.isWordCharacter(c) || "_-/".contains(c) }

    /// `c` lowercased with Spanish accents dropped: "Párrafo" reads as "parrafo".
    static func fold(_ c: Character) -> Character {
        switch TidyText.lower(c) {
        case "á": return "a"
        case "é": return "e"
        case "í": return "i"
        case "ó": return "o"
        case "ú", "ü": return "u"
        case let other: return other
        }
    }

    /// Where `words` (folded, whitespace between them) starting at `start`
    /// end, when they end a word.
    /// Accents are folded only for Spanish: an English "colon" never matches "Colón".
    static func phraseEnd(_ words: [String], in chars: [Character], at start: Int, foldsAccents: Bool = false) -> Int? {
        var position = start
        for (number, word) in words.enumerated() {
            if number > 0 {
                let spaces = chars[position...].prefix(while: \.isWhitespace).count
                guard spaces > 0 else { return nil }
                position += spaces
            }
            for expected in word {
                guard position < chars.count,
                      (foldsAccents ? fold(chars[position]) : TidyText.lower(chars[position])) == expected else { return nil }
                position += 1
            }
        }
        return position == chars.count || !joinsIdentifier(chars[position]) ? position : nil
    }

    private static func trimEnd(_ out: inout [Character], also: String) {
        while let last = out.last, TidyText.isSpace(last) || also.contains(last) { out.removeLast() }
    }

    private static func skip(_ chars: [Character], from index: Int, also: String) -> Int {
        var index = index
        while index < chars.count, TidyText.isSpace(chars[index]) || also.contains(chars[index]) { index += 1 }
        return index
    }
}

/// The hesitation sounds a speech model writes down ("um", "uh", "er").
enum Hesitations {
    /// Not "ah", which is meant as often as not ("Ah, I see").
    private static let english = ["um", "umm", "uh", "uhh", "erm", "er", "hmm", "hm"]

    /// English `text` without its hesitations, as whole words, lowercase or
    /// with only a capital first letter, so "umbrella", "Uhura", "uh-huh" and
    /// "ER" stay. Their comma or ellipsis goes with them, and one that started
    /// a sentence hands its capital to the next word. Line breaks stay.
    static func removing(from text: String) -> String {
        let chars = Array(text)
        var out: [Character] = []
        var removed = false
        var capitalize = false
        let address = TidyText.addressMask(chars)
        let quoted = TidyText.quoteMask(chars)
        var index = 0
        while index < chars.count {
            if !address[index], !quoted[index], let end = englishEnd(chars, at: index) {
                while let last = out.last, TidyText.isSpace(last) { out.removeLast() }
                if !removed { capitalize = chars[index].isUppercase && startsSentence(out) }
                index = afterHesitation(chars, end)
                removed = true
                continue
            }
            let c = chars[index]
            index += 1
            if removed {
                if TidyText.isSpace(c) { continue }
                if c == "\n" {
                    removed = false
                    capitalize = false
                    out.append(c)
                    continue
                }
                if ".!?,".contains(c) && startsSentence(out) { continue }
                removed = false
                let closing = ".,;:!?)]}”’…".contains(c)
                    || (c == "\"" && (index >= chars.count || !TidyText.isWordCharacter(chars[index])))
                if closing {
                    while let last = out.last, TidyText.isSpace(last) || last == "," { out.removeLast() }
                    capitalize = false
                } else {
                    // "call her, uh, tomorrow": the comma was the pause. "So, um, we" keeps it.
                    if out.last == ",", c.isLowercase, clauseHasWords(out) { out.removeLast() }
                    if needsSpace(out) { out.append(" ") }
                    // "Um, iPhone sales", "Um, src/main.swift": a spelling or a path keeps its case.
                    let token = String(chars[(index - 1)...].prefix { !$0.isWhitespace })
                    if capitalize, !token.dropFirst().contains(where: \.isUppercase), !token.contains("/"),
                       !token.contains(#/\p{L}\.\p{L}/#) {
                        capitalize = false
                        out.append(TidyText.upper(c))
                        continue
                    }
                    capitalize = false
                }
            }
            out.append(c)
        }
        if removed {
            while let last = out.last, TidyText.isSpace(last) || last == "," { out.removeLast() }
        }
        return String(out)
    }

    /// Whether the sentence `out` ends in holds two words or more.
    private static func clauseHasWords(_ out: [Character]) -> Bool {
        let clause = out.dropLast().reversed().prefix { !".!?\n".contains($0) }
        return clause.split(whereSeparator: \.isWhitespace).count >= 2
    }

    /// "_" and "/" join too: "um_server" is an identifier, "/um/config" a path.
    private static func joinsWord(_ c: Character) -> Bool { TidyText.isWordCharacter(c) || "-'’_/".contains(c) }

    /// A hesitation's letters that are a word here: after a number ("5 um",
    /// micrometres; "2 em"), capitalized mid-sentence ("Mr. Um"), or "uh"
    /// in "uh huh".
    static func isWord(_ chars: [Character], at start: Int) -> Bool {
        var before = start
        while before > 0, TidyText.isSpace(chars[before - 1]) { before -= 1 }
        if before > 0, chars[before - 1].isNumber { return true }
        var wordStart = before
        while wordStart > 0, !chars[wordStart - 1].isWhitespace { wordStart -= 1 }
        let previous = String(chars[wordStart..<before]).lowercased()
        // "Mr. Um", "server underscore um" spelling an identifier, and the sound
        // named as a word: "the um key", "He said um three times".
        if ["mr.", "mrs.", "ms.", "dr.", "prof.", "underscore", "hyphen", "slash", "dot", "the", "a", "an", "said", "say",
            "says", "saying", "word", "type", "typed"].contains(previous) { return true }
        if chars[start].isUppercase, before > 0, !".!?\n".contains(chars[before - 1]) { return true }
        let rest = String(chars[start...].prefix(16)).lowercased()
        if ["uh huh", "uh-huh", "uh oh", "uh-oh"].contains(where: rest.hasPrefix) { return true }
        // "Er is a German pronoun": a capitalized sound followed by a verb is the word.
        if chars[start].isUppercase, ["er is", "um is", "uh is"].contains(where: rest.hasPrefix) { return true }
        // "um underscore server" spells an identifier.
        let next = rest.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        return ["underscore", "hyphen", "slash", "dot"].contains(next)
    }

    /// Whether the mark at `index` holds an address or a domain together:
    /// "@", or "." between letters ("um@gmail.com", "john@er.com").
    static func joinsAddress(_ chars: [Character], at index: Int) -> Bool {
        guard index >= 0, index < chars.count else { return false }
        if chars[index] == "@" { return true }
        return chars[index] == "." && index > 0 && index + 1 < chars.count
            && TidyText.isWordCharacter(chars[index - 1]) && TidyText.isWordCharacter(chars[index + 1])
    }

    private static func englishEnd(_ chars: [Character], at start: Int) -> Int? {
        // "~/.um", "C:\\Users\\er\\Documents": a path's part, not a hesitation.
        if start > 0, joinsWord(chars[start - 1]) || ".\\".contains(chars[start - 1]) || joinsAddress(chars, at: start - 1) { return nil }
        if Hesitations.isWord(chars, at: start) { return nil }
        for word in english {
            let end = start + word.count
            guard end <= chars.count else { continue }
            let matches = zip(chars[start..<end], word).enumerated().allSatisfy { number, pair in
                pair.0 == pair.1 || (number == 0 && pair.0 == TidyText.upper(pair.1))
            }
            if matches, end == chars.count || !(joinsWord(chars[end]) || chars[end] == "\\" || joinsAddress(chars, at: end)) { return end }
        }
        return nil
    }

    private static func afterHesitation(_ chars: [Character], _ end: Int) -> Int {
        func skipSpaces(_ index: Int) -> Int {
            var index = index
            while index < chars.count, TidyText.isSpace(chars[index]) { index += 1 }
            return index
        }
        var index = skipSpaces(end)
        if index < chars.count, chars[index] == "," || chars[index] == "…" {
            index += 1
        } else if index + 2 < chars.count, chars[index] == ".", chars[index + 1] == ".", chars[index + 2] == "." {
            index += 3
        }
        return skipSpaces(index)
    }

    private static func startsSentence(_ out: [Character]) -> Bool {
        guard let last = out.last else { return true }
        return ".!?\n".contains(last)
    }

    private static func needsSpace(_ out: [Character]) -> Bool {
        guard let last = out.last else { return false }
        if "\n([{“‘".contains(last) { return false }
        if last == "\"" { return out.count >= 2 && !out[out.count - 2].isWhitespace }
        return true
    }

    /// `text` without standalone hesitations in `language`: at the start or
    /// after a space or comma, and before a space, a comma or a sentence's
    /// end, with their comma and spaces.
    static func removingStandalone(from text: String, language: FillerLanguage?) -> String {
        guard let language else { return TidyText.collapsingSpaces(text) }
        let chars = Array(text)
        let address = TidyText.addressMask(chars)
        let quoted = TidyText.quoteMask(chars)
        var out = ""
        var index = 0
        while index < chars.count {
            if !address[index], !quoted[index], !Hesitations.isWord(chars, at: index), let end = language.end(chars, at: index) {
                let starts = index == 0 || chars[index - 1].isWhitespace || chars[index - 1] == ","
                let ends = end >= chars.count || chars[end].isWhitespace
                    || (",.!?".contains(chars[end]) && !Hesitations.joinsAddress(chars, at: end))
                // "UM" and "ER" are acronyms, not hesitations.
                let acronym = chars[index..<end].filter(\.isUppercase).count > 1
                if starts && ends && !acronym {
                    var after = end
                    if after < chars.count, chars[after] == "," { after += 1 }
                    while after < chars.count, TidyText.isSpace(chars[after]) { after += 1 }
                    // "C'est bon, euh." → "C'est bon.": the pause's comma goes before an end mark.
                    if after == chars.count || ".!?".contains(chars[after]) {
                        while let last = out.last, last.isWhitespace || last == "," { out.removeLast() }
                    }
                    out.append(" ")
                    index = after
                    continue
                }
            }
            out.append(chars[index])
            index += 1
        }
        return TidyText.collapsingSpaces(out)
    }
}

/// The hesitation sounds each language drops. English "er" is a word in
/// Norwegian, Danish, Swedish and German, and "um" in Portuguese, so each
/// language drops only its own, and a language without a list drops none.
/// Spanish drops "eh", "em" and "mmm" (never "e", "and"), German "äh" and
/// "ähm" (never "eh", "anyway"), French "euh" and "heu".
enum FillerLanguage {
    case english, nordic, spanish, german, french

    init?(_ language: String?) {
        switch Tidy.primaryLanguage(language) {
        case "en": self = .english
        case "nb", "nn", "no", "da", "sv": self = .nordic
        case "es": self = .spanish
        case "de": self = .german
        case "fr": self = .french
        default: return nil
        }
    }

    /// Where the hesitation at `start` ends, if one starts there.
    func end(_ chars: [Character], at start: Int) -> Int? {
        guard start < chars.count else { return nil }
        func run(_ from: Int, _ expected: Character) -> Int {
            var end = from
            while end < chars.count, TidyText.lower(chars[end]) == expected { end += 1 }
            return end
        }
        /// A run of `vowel`, then one or more "h", then any "m".
        func vowelH(_ vowel: Character) -> Int? {
            let afterVowel = run(start, vowel)
            let afterH = run(afterVowel, "h")
            return afterH > afterVowel ? run(afterH, "m") : nil
        }
        func hm() -> Int? {
            let afterM = run(start + 1, "m")
            return afterM > start + 1 ? afterM : nil
        }
        let first = TidyText.lower(chars[start])
        switch self {
        case .english:
            guard start + 1 < chars.count else { return nil }
            switch (first, TidyText.lower(chars[start + 1])) {
            case ("u", "m"): return run(start + 2, "m")
            case ("u", "h"): return run(start + 2, "h")
            // "er" and "erm", never "err" ("err on the side of caution").
            case ("e", "r"): return run(start + 2, "m")
            case ("h", "m"): return run(start + 2, "m")
            default: return nil
            }
        case .nordic:
            switch first {
            case "e", "ø", "ö": return vowelH(first)
            case "h": return hm()
            default: return nil
            }
        case .spanish:
            switch first {
            case "e":
                if let end = vowelH("e") { return end }
                let afterE = run(start, "e")
                let afterM = run(afterE, "m")
                return afterM > afterE ? afterM : nil
            // "mmm", never "mm" (millimetres).
            case "m":
                let afterM = run(start, "m")
                return afterM >= start + 3 ? afterM : nil
            case "h": return hm()
            default: return nil
            }
        case .german:
            switch first {
            case "ä", "ö": return vowelH(first)
            case "h": return hm()
            default: return nil
            }
        case .french:
            // "euh", "heu", "hmm"; never "eu" (had) or "hum" alone.
            let lower = chars[start...].prefix(4).map(TidyText.lower)
            if lower.starts(with: "euh") { return run(start + 3, "h") }
            if lower.starts(with: "heu") { return run(start + 3, "u") }
            return first == "h" ? hm() : nil
        }
    }
}
