import Foundation

/// Puts back a spoken word the writer replaced with a Dictionary term that sounds nothing like
/// it. The writer is told to spell misheard words as the Dictionary does, and with the whole
/// Dictionary in the prompt (#226) it sometimes swaps a name it doesn't know for a term: SEEN
/// 2026-12-03 (0.10.0 pass 2, TextEdit, Dictionary "VoiceiQ"): "Please ask Nkechi to review the
/// budget" went in as "Please ask VoiceiQ to review the budget".
///
/// A term the answer has and the transcript doesn't is checked against the words it stands in
/// for: the transcript's words between the answer's words on either side of it. When those
/// heard words sound like the term (`soundsLike`, looser than `SoundAlikeSpelling`, so a
/// misheard "Pray Act" may still become "Prayag"), the term stays; otherwise they go back in.
/// A term whose place can't be found in the transcript, or could be more than one place holding
/// different words, stays as written.
public enum DictionaryTermGuard {
    /// Heard words a term may stand in for: a term the speech model split into this many words.
    private static let maxHeardWords = 4

    /// A changed or unverified explicit spelling rejects the entire answer. The caller
    /// tidies the resolved transcript instead of mixing it with the writer's edits.
    public static func apply(_ text: String, transcript: String, terms: [String], protected: [String] = [],
                             rules: [ReplacementEngine.Rule] = []) -> String? {
        guard preservesSpellings(protected, in: text, transcript: transcript, terms: terms, rules: rules) else { return nil }
        let resolved = ReplacementEngine.protectedRanges(protected, in: transcript)
        let heard = tokens(transcript)
        // Words the speaker spelled out: a run holding one keeps a term the note spells, or any
        // term when the code can't work out the spelling ("Ask Horhay, with a J, to review" with
        // "Jorge" in the Dictionary).
        let notes = PromptV1.spelledWords(transcript)
        func spelled(_ run: ArraySlice<Token>, as term: String) -> Bool {
            let letters = { (text: String) in text.lowercased().filter(\.isLetter) }
            return notes.contains { note in
                run.contains { note.span.overlaps($0.range) } && note.spelled.map { letters($0) == letters(term) } ?? true
            }
        }
        var output = text
        // A term that starts or ends with a symbol ("C++", "C#", ".NET") is spoken as words its
        // letters don't show, and its symbols sit outside the words this compares: left alone.
        // A term with a digit ("GPT-4") is spoken with number words its letters don't show: left alone too,
        // as is one with a symbol inside other than a hyphen, apostrophe or space ("R&D", "Vue.js").
        for term in terms where term.first.map(isWordCharacter) == true && term.last.map(isWordCharacter) == true
            && !term.contains(where: \.isNumber)
            && term.allSatisfy({ $0.isLetter || " -'’".contains($0) }) {
            let termWords = tokens(term).map(\.key)
            guard !termWords.isEmpty else { continue }
            if contains(heard.map(\.key), termWords) { continue }
            // Whether the heard words from index i through j sound like the term, worked out once:
            // a dictation that repeats the term's neighbours weighs the same stretches again.
            var heardSounds: [Int: Bool] = [:]
            func sounds(_ i: Int, _ j: Int) -> Bool {
                let key = i * heard.count + j
                if let known = heardSounds[key] { return known }
                let result = soundsLike(heard[i...j].map(\.key), term)
                heardSounds[key] = result
                return result
            }
            // Each pass reverts one occurrence; the reverted text no longer holds it there.
            var searchedFrom = 0
            while true {
                let written = tokens(output)
                guard let at = firstIndex(of: termWords, in: written.map(\.key), from: searchedFrom) else { break }
                let end = at + termWords.count
                // Every run of the transcript that fits the term's neighbours: the term stays when any
                // of them, or any stretch of one, sounds like it ("end to end" for "EndToEnd", though "end"
                // also fits; "Brenda" in "Alexander sorry Brenda", whose correction and fillers the writer
                // rightly dropped), or when the shortest runs from different places hold different words
                // (the place is ambiguous).
                let before = at > 0 ? written[at - 1].key : nil, after = end < written.count ? written[end].key : nil
                let places = heardSpans(before: before, after: after, in: heard)
                // A place with no run short enough to be the term's alone (only its longest run is
                // kept) still keeps the term when it holds words that sound like it ("uh you know voice
                // IQ"), so another place doesn't look like the only one; it has no shortest run.
                let shortest = places.filter(\.short).compactMap { $0.runs.min { $0.count < $1.count } }.map(withoutHesitations)
                guard let name = shortest.first,
                      Set(shortest.map { $0.map(\.key) }).count == 1 else {
                    searchedFrom = end
                    continue
                }
                func supportsTerm(_ run: ArraySlice<Token>) -> Bool {
                    if spelled(run, as: term) { return true }
                    let run = withoutHesitations(run)
                    if run.count == 1, isDistinctName(run.startIndex, in: heard, transcript: transcript, term: term) { return false }
                    // A far-spelled name ends its run: after a self-correction ("alexander sorry shivawn"), the
                    // run's tail says it; words inside a run ("her how" for "Jorge") don't.
                    return run.indices.contains { i in
                        saidAsSpelledFar(run[i...].map(\.key), term)
                            || (i..<min(run.endIndex, i + maxHeardWords)).contains { j in sounds(i, j) }
                    }
                }
                if places.flatMap(\.runs).contains(where: supportsTerm) {
                    searchedFrom = end
                    continue
                }
                var spoken = String(transcript[name.first!.range.lowerBound..<name.last!.range.upperBound])
                // In a term's place the heard words are a name: an unformatted transcript's "kiki" goes back as "Kiki".
                if term.first?.isUppercase == true, spoken.first?.isLowercase == true {
                    spoken = spoken.split(separator: " ", omittingEmptySubsequences: false)
                        .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
                }
                let range = written[at].range.lowerBound..<written[end - 1].range.upperBound
                if output[range] == spoken {
                    searchedFrom = end
                    continue
                }
                output.replaceSubrange(range, with: spoken)
                searchedFrom = at + name.count
            }
        }
        if heard.count >= 2, !resolved.contains(where: { $0.overlaps(heard[1].range) }),
           !notes.contains(where: { $0.span.overlaps(heard[1].range) }) {
            output = correctingGreeting(output, transcript: transcript, terms: terms)
        }
        return output == text || preservesSpellings(protected, in: output, transcript: transcript, terms: terms, rules: rules) ? output : nil
    }

    static func preservesSpellings(_ phrases: [String], in text: String, transcript: String,
                                   terms: [String] = [], rules: [ReplacementEngine.Rule] = []) -> Bool {
        guard !phrases.isEmpty else { return true }
        let heard = tokens(transcript), written = tokens(text)
        let edits = written.map(\.key).difference(from: heard.map(\.key))
        var removed = Set<Int>(), inserted = Set<Int>()
        for edit in edits {
            switch edit {
            case .remove(let i, _, _): removed.insert(i)
            case .insert(let j, _, _): inserted.insert(j)
            }
        }
        let source = heard.indices.filter { !removed.contains($0) }
        let target = written.indices.filter { !inserted.contains($0) }
        let aligned = Dictionary(uniqueKeysWithValues: zip(source, target))
        let listedFillers = Set((phrases + terms).flatMap { tokens($0).map(\.key) }).intersection(fillers.union(hesitations))
        func isFiller(_ token: Token) -> Bool {
            (hesitations.contains(token.key) || fillers.contains(token.key))
                && !listedFillers.contains(token.key) && !transcript[token.range.lowerBound].isUppercase
        }
        // Compare the whole changed span up to the next aligned word. A surname
        // such as “van der Meer” can start with several lowercase words.
        func changedWords(_ words: [Token], edits: Set<Int>, from start: Int, step: Int) -> ArraySlice<Token> {
            var limit = start
            while edits.contains(limit) { limit += step }
            return step > 0 ? words[start..<limit] : words[(limit + 1)..<(start + 1)]
        }
        func gap(_ token: Token, _ edge: Token, in value: String) -> Substring {
            let gap = token.range.lowerBound < edge.range.lowerBound
                ? token.range.upperBound..<edge.range.lowerBound : edge.range.upperBound..<token.range.lowerBound
            return value[gap]
        }
        func containsName(_ run: [Token], in value: String) -> Bool {
            withoutCommands(run[...]).contains { value[$0.range.lowerBound].isUppercase || listedFillers.contains($0.key) }
        }
        func keepsNeighbour(_ i: Int, _ j: Int, step: Int) -> Bool {
            guard removed.contains(i) || inserted.contains(j) else { return true }
            let removedWords = changedWords(heard, edits: removed, from: i, step: step)
            let old = removedWords.filter { !isFiller($0) }
            let new = Array(changedWords(written, edits: inserted, from: j, step: step))
            if old.isEmpty {
                guard !new.isEmpty else { return true }
                // “That's Hanna” expanded to “That is Hanna”.
                return step < 0 && i >= 0 && heard[i].stemEnd != heard[i].range.upperBound && new.count == 1 && ["is", "has"].contains(new[0].key)
            }
            let next = j + step * new.count
            // Only the corrected word and its cue can go. Keep the “and” in “Patel and John, I mean, Hanna”.
            if step < 0, new.isEmpty, old.count == 3, old.suffix(2).map(\.key) == ["i", "mean"],
               gap(old[0], old[1], in: transcript).contains(","), gap(old[2], heard[i + 1], in: transcript).contains(",") {
                return true
            }
            if !new.isEmpty, gap(heard[i], heard[i - step], in: transcript).contains(where: { ".!?\n".contains($0) }),
               gap(written[j], written[j - step], in: text).contains(where: { ".!?\n".contains($0) }) {
                let word = String(text[written[j].range.lowerBound..<written[j].stemEnd])
                return !isDistinctName(i, in: heard, transcript: transcript, term: word)
            }
            let connectors = ["&": "and", "/": "or", "vs": "versus"]
            let separator = old.contains { connectors[$0.key] != nil || connectors.values.contains($0.key) }
                || withoutCommands(old[...]).isEmpty
            let previous = i + step * removedWords.count
            let betweenNames = written.indices.contains(next)
                && (separator || text[written[next].range.lowerBound].isUppercase || transcript[heard[previous].range.lowerBound].isUppercase)
            if betweenNames, old.count == 1, new.count == 1 {
                if connectors[old[0].key] == new[0].key || connectors[new[0].key] == old[0].key { return true }
            }
            if (betweenNames && !new.isEmpty) || containsName(old, in: transcript) || containsName(new, in: text) {
                guard !new.isEmpty, !rules.isEmpty else { return false }
                let original = old.map { transcript[$0.range] }.joined(separator: " ")
                return ReplacementEngine.apply(rules, to: original) == new.map { text[$0.range] }.joined(separator: " ")
            }
            // A connector or spoken comma can disappear only if the names stay separate.
            if new.isEmpty {
                guard betweenNames else { return true }
                let contracted = step < 0 && written[next].stemEnd != written[next].range.upperBound
                    && old.count == 1 && ["is", "has"].contains(old[0].key)
                let rendered = withoutCommands(old[...]).isEmpty || (old.count == 1 && old[0].key == "and")
                return contracted || (rendered && gap(written[next], written[j - step], in: text).contains { ",.;:!?\n\r".contains($0) })
            }
            return true
        }
        for phrase in Set(phrases) {
            let before = ReplacementEngine.protectedRanges([phrase], in: transcript)
            let after = ReplacementEngine.protectedRanges([phrase], in: text)
            guard !before.isEmpty, before.count == after.count else { return false }
            for (a, b) in zip(before, after) {
                let original = transcript[a]
                let capitalized = original.first?.isLowercase == true && (text[b] == phrase ||
                    (text[b] == original.prefix(1).uppercased() + original.dropFirst() &&
                     TidyText.startsSentenceOrItem(after: String(text[..<b.lowerBound]))))
                guard original == text[b] || capitalized,
                      let first = heard.firstIndex(where: { $0.range.overlaps(a) }),
                      let last = heard.lastIndex(where: { $0.range.overlaps(a) }),
                      let start = aligned[first], written[start].range.lowerBound == b.lowerBound,
                      let end = aligned[last], written[end].stemEnd == b.upperBound,
                      (first...last).allSatisfy({ aligned[$0] == start + ($0 - first) }) else { return false }
                guard keepsNeighbour(first - 1, start - 1, step: -1),
                      keepsNeighbour(last + 1, end + 1, step: 1) else { return false }
                // The diff can align the name instead of the word that crossed it.
                let left = Set(inserted.filter { $0 < start }.map { written[$0].key })
                let right = Set(inserted.filter { $0 > end }.map { written[$0].key })
                for i in removed where !isFiller(heard[i]) {
                    if (i < first ? right : left).contains(heard[i].key) { return false }
                }
                if heard[last].stemEnd != heard[last].range.upperBound,
                   written[end].stemEnd == written[end].range.upperBound { return false }
            }
        }
        return true
    }

    // A vowel alone can distinguish two people (Karan and Kiran, Harsh and Harish).
    private static func isDistinctName(_ index: Int, in heard: [Token], transcript: String, term: String) -> Bool {
        func sameSentence(_ i: Int) -> Bool {
            guard heard.indices.contains(i) else { return false }
            if i == index { return true }
            let gap = heard[min(i, index)].range.upperBound..<heard[max(i, index)].range.lowerBound
            return !transcript[gap].contains { ".!?\n\r".contains($0) }
        }
        func name(_ i: Int) -> Bool {
            guard sameSentence(i) else { return false }
            let word = transcript[heard[i].range.lowerBound..<heard[i].stemEnd]
            return word.first?.isUppercase == true && word.dropFirst().allSatisfy(\.isLowercase)
        }
        guard name(index), term.first?.isUppercase == true, term.dropFirst().allSatisfy(\.isLowercase) else { return false }
        func neighbour(_ i: Int, _ step: Int) -> Int {
            var next = i + step
            while sameSentence(next), hesitations.contains(heard[next].key) { next += step }
            return next
        }
        let left = neighbour(index, -1), right = neighbour(index, 1)
        let previous = sameSentence(left) ? heard[left].key : nil
        let addressed = previous.map { ["ask", "call", "tell", "email", "ping", "hi", "hello", "dear"].contains($0) } ?? false
        guard (left < 0 && right == heard.count) || addressed || name(right)
                || (sameSentence(right) && ["and", "&"].contains(heard[right].key) && name(neighbour(right, 1)))
                || ((previous == "and" || previous == "&") && name(neighbour(left, -1))) else { return false }
        let word = heard[index].key, listed = SoundAlikeSpelling.letters(term)
        guard word.first == listed.first, distance(word, listed) == 1 else { return false }
        let key = word.filter { !"aeiou".contains($0) }
        guard key.count >= 2, key == listed.filter({ !"aeiou".contains($0) }) else { return false }
        return SoundAlikeSpelling.differsByVowelLength(word, listed)
            || SoundAlikeSpelling.folded(word, romanized: true) != SoundAlikeSpelling.folded(listed, romanized: true)
    }

    // In a one-name salutation, a speech engine can hear a romanized zh as s (Ezhil → Easel).
    // Require the same greeting in the transcript and answer, and a unique phonetic match.
    private static func correctingGreeting(_ output: String, transcript: String, terms: [String]) -> String {
        let pattern = #"^(?i:hi|hello|dear|hey) +[A-Za-z]{4,}(?=,)"#
        guard let greeting = transcript.range(of: pattern, options: .regularExpression),
              let written = output.range(of: pattern, options: .regularExpression),
              transcript[greeting].lowercased() == output[written].lowercased(),
              let space = output[written].lastIndex(of: " ") else { return output }
        let range = output.index(after: space)..<written.upperBound
        let word = output[range].lowercased()
        guard word.contains("s"), !terms.contains(where: { $0.lowercased() == word }) else { return output }
        let key = SoundAlikeSpelling.SoundKey(word)
        let matches = terms.filter { term in
            term.first?.isUppercase == true && term.dropFirst().allSatisfy(\.isLowercase)
                && SoundAlikeSpelling.SoundKey(term.lowercased().replacingOccurrences(of: "zh", with: "z")) == key
        }
        guard matches.count == 1, let name = matches.first, name.lowercased().contains("zh") else { return output }
        return output.replacingCharacters(in: range, with: name)
    }

    /// Whether the heard words (letters only) sound like `term`: spelled out letter by letter
    /// ("ay double you ess" for "AWS"), or, joined, after `SoundAlikeSpelling.folded` evens out
    /// interchangeable spellings, at most half the longer one's letters differ, or their
    /// consonants are the same.
    static func soundsLike(_ words: [String], _ term: String) -> Bool {
        if let spelled = spelledOut(words), spelled == SoundAlikeSpelling.letters(term) { return true }
        let heard = words.joined()
        let a = SoundAlikeSpelling.folded(heard, romanized: true)
        let b = SoundAlikeSpelling.folded(term, romanized: true)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if distance(a, b) <= max(1, max(a.count, b.count) / 2) { return true }
        let ca = SoundAlikeSpelling.SoundKey(heard).consonants, cb = SoundAlikeSpelling.SoundKey(term).consonants
        return !ca.isEmpty && ca == cb
    }

    /// Whether a whole heard run, hesitations and fillers aside, says `term`, its words joined,
    /// though it's spelled far from it. Only for the spellings it reads as said: an Irish name with
    /// "iobh", "eibh", "aobh", "iamh" or "eamh" ("Siobhan" heard as "shivawn", "Niamh" as "neev"),
    /// or "Jorge" ("horhay" or "yorhay"; not German "Jörg" or "Jörgen", whose g is hard). The name must
    /// be plain (one capital, then lower case), the heard words about its length, start with a sound
    /// its spelling can, and have the same consonants once read as said.
    /// Other names ("John" over "Hannah", "Sujay" over "she") are left to `soundsLike`.
    private static func saidAsSpelledFar(_ run: [String], _ term: String) -> Bool {
        guard let first = term.first, first.isUppercase, term.dropFirst().allSatisfy(\.isLowercase) else { return false }
        let spelled = term.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter(\.isLetter)
        let irish = ["iobh", "eibh", "aobh", "iamh", "eamh"].contains { spelled.contains($0) }
        let spanish = spelled == "jorge"
        guard irish || spanish else { return false }
        // Fillers the writer rightly dropped beside the name ("well shivawn", "shivawn you know") are
        // left out of the comparison; they never count as the name.
        var spoken = run.map { $0.lowercased() }.filter { !hesitations.contains($0) }
        while let pair = spoken.indices.dropLast().first(where: { spoken[$0] == "you" && spoken[$0 + 1] == "know" }) {
            spoken.removeSubrange(pair...(pair + 1))
        }
        let words = spoken.filter { !fillers.contains($0) }
        // A name the speech model split ("shi vawn") is compared joined; the consonants must still match.
        let heard = words.joined().folding(options: .diacriticInsensitive, locale: nil)
        guard (1...maxHeardWords).contains(words.count), heard.count >= 3, abs(heard.count - spelled.count) <= 2,
              let heardStart = heard.first, let spelledStart = spelled.first,
              canStartAlike(spelled: spelledStart, heard: heardStart) else { return false }
        let said = consonantsAsSaid(spelled, name: true)
        return !said.isEmpty && said == consonantsAsSaid(heard, name: false)
    }

    /// The consonants a word is said with: in a name's spelling, Irish "bh" and "mh" are v and "sio"
    /// is sh, and Spanish "j", "ge" and "gi" are h; c and q are k; "sh" is one sound (ʃ), not s
    /// then h. Another h counts before a vowel, not first (`canStartAlike` weighs the first sound) or
    /// silent after one ("Sarah"); w and y, which only colour a vowel here, drop out, and so does a
    /// letter doubled in place ("nn").
    private static func consonantsAsSaid(_ word: String, name: Bool) -> String {
        var w = word
        if name {
            for (from, to) in [("bh", "v"), ("mh", "v"), ("sio", "sh"), ("j", "h"), ("ge", "he"), ("gi", "hi")] {
                w = w.replacingOccurrences(of: from, with: to)
            }
        }
        let letters = w.map { $0 == "c" || $0 == "q" ? Character("k") : $0 }
        var out = ""
        for (i, k) in letters.enumerated() {
            if i > 0, letters[i - 1] == k { continue }
            if "aeiouwy".contains(k) { continue }
            if k == "h" {
                if i > 0, letters[i - 1] == "s", out.last == "s" {
                    out.removeLast()
                    out.append("ʃ")
                    continue
                }
                guard i > 0, i + 1 < letters.count, "aeiou".contains(letters[i + 1]) else { continue }
            }
            out.append(k)
        }
        return out
    }

    /// Whether a name spelled with `spelled` first may be said starting with `heard`: the same
    /// letter, any two vowels, c/k/q, or a spelled j said as h or y (Spanish "Jorge"), but not a
    /// spelled h or y said as j.
    private static func canStartAlike(spelled: Character, heard: Character) -> Bool {
        if spelled == heard { return true }
        let alike: [Set<Character>] = [["a", "e", "i", "o", "u"], ["c", "k", "q"]]
        if alike.contains(where: { $0.contains(spelled) && $0.contains(heard) }) { return true }
        return spelled == "j" && (heard == "h" || heard == "y")
    }

    /// Sounds a speaker makes while finding a word, never meant to be written.
    private static let hesitations: Set<String> = ["uh", "uhh", "um", "umm", "er", "err", "erm", "ah", "hmm"]

    /// Words that only fill a pause beside a name, which the writer drops ("well", and "you know" as
    /// a pair, handled where they're read).
    private static let fillers: Set<String> = [
        "oh", "well", "like", "okay", "yeah", "yes", "just", "actually", "basically", "right",
    ]

    /// The letters the words name when each is a letter or a letter's English name, else nil.
    private static func spelledOut(_ words: [String]) -> String? {
        var out = ""
        var index = 0
        while index < words.count {
            let word = words[index]
            if word == "double", index + 1 < words.count, ["you", "u"].contains(words[index + 1]) {
                out += "w"
                index += 2
                continue
            }
            guard let letter = word.count == 1 ? word : letterNames[word] else { return nil }
            out += letter
            index += 1
        }
        return out.isEmpty ? nil : out
    }

    private static let letterNames: [String: String] = [
        "ay": "a", "bee": "b", "see": "c", "cee": "c", "dee": "d", "ee": "e", "ef": "f", "eff": "f",
        "gee": "g", "aitch": "h", "eye": "i", "jay": "j", "kay": "k", "el": "l", "ell": "l", "em": "m",
        "en": "n", "oh": "o", "pee": "p", "cue": "q", "queue": "q", "are": "r", "ar": "r", "ess": "s",
        "tee": "t", "you": "u", "vee": "v", "ex": "x", "why": "y", "wye": "y", "zee": "z", "zed": "z",
    ]

    private static func isWordCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    private struct Token {
        let key: String
        let range: Range<String.Index>
        let stemEnd: String.Index
    }

    /// Words as letters only, lowercased, with a possessive "'s" dropped from the key.
    private static func tokens(_ text: String) -> [Token] {
        var out: [Token] = []
        var start: String.Index?
        var index = text.startIndex
        func close(at end: String.Index) {
            guard let from = start else { return }
            start = nil
            // An apostrophe ends a word only as a closing quote ('VoiceiQ'), which stays outside it.
            var end = end
            while end > from, ["'", "’"].contains(text[text.index(before: end)]) { end = text.index(before: end) }
            guard end > from else { return }
            var word = text[from..<end]
            if word.hasSuffix("'s") || word.hasSuffix("’s") { word.removeLast(2) }
            let key = SoundAlikeSpelling.letters(String(word)) + String(word.filter(\.isNumber))
            if !key.isEmpty { out.append(Token(key: key, range: from..<end, stemEnd: word.endIndex)) }
        }
        while index < text.endIndex {
            let c = text[index]
            if c.isLetter || c.isNumber || ((c == "'" || c == "’") && start != nil) {
                if start == nil { start = index }
            } else {
                close(at: index)
                if c == "/" || c == "&" {
                    let end = text.index(after: index)
                    out.append(Token(key: String(c), range: index..<end, stemEnd: end))
                }
            }
            index = text.index(after: index)
        }
        close(at: text.endIndex)
        return out
    }

    /// The runs of the transcript's words that could stand where the answer has a term, one entry
    /// per place they start (each place `before` is heard): its runs of one to `maxHeardWords`
    /// words up to an `after`, in order of their end (`short`), or, when it has none, only its longest run
    /// (the transcript's start and end stand in for a missing neighbour).
    private static func heardSpans(before: String?, after: String?,
                                   in heard: [Token]) -> [(runs: [ArraySlice<Token>], short: Bool)] {
        let keys = heard.map(\.key)
        let starts = before.map { b in keys.indices.filter { keys[$0] == b }.map { $0 + 1 } } ?? [0]
        return starts.compactMap { from in
            let ends = after.map { a in keys.indices.filter { $0 > from && keys[$0] == a } } ?? [keys.count]
            var short: [ArraySlice<Token>] = []
            for to in ends {
                let run = withoutCommands(heard[from..<to])
                if !run.isEmpty, run.count <= maxHeardWords { short.append(run) }
                // Commands trimmed from its ends can't bring a longer run under the cap.
                if to - from > maxHeardWords + 8 { break }
            }
            if !short.isEmpty { return (short, true) }
            guard let last = ends.last else { return nil }
            let run = withoutCommands(heard[from..<last])
            return run.isEmpty ? nil : ([run], false)
        }
    }

    private static func withoutHesitations(_ run: ArraySlice<Token>) -> ArraySlice<Token> {
        var name = run
        while name.count > 1, let first = name.first, hesitations.contains(first.key) { name = name.dropFirst() }
        while name.count > 1, let last = name.last, hesitations.contains(last.key) { name = name.dropLast() }
        return name
    }

    /// The run without the spoken punctuation and layout commands at its ends, which the writer
    /// renders as marks (`PromptV1`: "comma", "new paragraph" ...), not as words in the term's place.
    private static func withoutCommands(_ run: ArraySlice<Token>) -> ArraySlice<Token> {
        var run = run
        var trimmed = true
        while trimmed {
            trimmed = false
            for command in commands {
                if run.count >= command.count, run.prefix(command.count).map(\.key) == command {
                    run = run.dropFirst(command.count)
                    trimmed = true
                }
                if run.count >= command.count, run.suffix(command.count).map(\.key) == command {
                    run = run.dropLast(command.count)
                    trimmed = true
                }
            }
        }
        return run
    }

    private static let commands: [[String]] = [
        ["new", "paragraph"], ["new", "line"], ["next", "paragraph"], ["next", "line"], ["comma"], ["period"],
        ["full", "stop"], ["question", "mark"], ["exclamation", "mark"], ["open", "quote"], ["close", "quote"],
        ["colon"],
    ]

    private static func contains(_ words: [String], _ phrase: [String]) -> Bool {
        firstIndex(of: phrase, in: words, from: 0) != nil
    }

    private static func firstIndex(of phrase: [String], in words: [String], from: Int) -> Int? {
        guard phrase.count <= words.count, from <= words.count - phrase.count else { return nil }
        return (from...(words.count - phrase.count)).first { Array(words[$0..<($0 + phrase.count)]) == phrase }
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...a.count {
            var previous = row[0]
            row[0] = i
            for j in 1...b.count {
                let current = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = current
            }
        }
        return row[b.count]
    }
}
