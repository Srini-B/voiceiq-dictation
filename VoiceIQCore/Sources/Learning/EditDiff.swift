import Foundation

public struct LearnedCorrection: Equatable, Sendable {
    public let original: String
    public let replacement: String
    /// Which words of the original text `original` spans, by index, so two
    /// edits of the same word at different places stay apart.
    public let words: Range<Int>
    /// The replacement's first word begins a sentence, so its capital may
    /// not mark a name.
    public let startsSentence: Bool

    public init(original: String, replacement: String, words: Range<Int>, startsSentence: Bool = false) {
        self.original = original
        self.replacement = replacement
        self.words = words
        self.startsSentence = startsSentence
    }

    /// The replacement is written as a name: every word capitalized, and not
    /// only because one word starts a sentence ("Green is coming" is not a
    /// name; "Saran Raja works" is).
    public var nameLike: Bool {
        EditDiff.isNameLike(replacement) && (!startsSentence || replacement.contains(" "))
    }

    /// The same edit: same wording at the same place.
    public static func == (lhs: LearnedCorrection, rhs: LearnedCorrection) -> Bool {
        lhs.original == rhs.original && lhs.replacement == rhs.replacement && lhs.words == rhs.words
    }
}

/// How a dictation's current text differs from what was inserted.
public struct DictationEdits: Equatable, Sendable {
    /// The replacements that can teach a word.
    public var corrections: [LearnedCorrection] = []
    /// Every span of original words that is no longer as inserted, including
    /// spans no correction covers (too long, reworded, deleted).
    public var changed: [Range<Int>] = []
    /// Spans of original words removed with nothing typed in their place.
    public var deleted: [Range<Int>] = []
    /// What the user typed in place of each other changed span.
    public var replacedBy: [Range<Int>: [String]] = [:]
}

public enum LearningStep: Equatable, Sendable {
    /// A new word or phrase.
    case learn(LearnedCorrection)
    /// What the earlier corrections in `replacing` taught becomes this
    /// correction's replacement.
    case revise(replacing: [LearnedCorrection], with: LearnedCorrection)
    /// The user put the original words back or deleted the learned words:
    /// what this taught goes.
    case forget(LearnedCorrection)
}

public enum EditDiff {
    public struct Match: Equatable, Sendable {
        public let window: String
        public let range: Range<String.Index>

        public static func == (lhs: Match, rhs: Match) -> Bool {
            lhs.window == rhs.window
        }
    }

    private struct Word {
        let text: String
        let key: String
        let range: Range<String.Index>
    }

    private struct Candidate {
        let match: Match
        let start: Int
        let end: Int
        let edits: Int
    }

    /// Locates several inserted passages together so repeated wording is assigned
    /// in insertion order instead of every passage claiming the best exact match.
    public static func locateWindows(insertions: [String], in current: String) -> [Match?] {
        let fieldWords = words(in: current)
        guard !fieldWords.isEmpty else { return Array(repeating: nil, count: insertions.count) }
        let lists = insertions.map { candidates(for: $0, in: current, fieldWords: fieldWords) }
        var memo: [State: Result] = [:]

        func solve(_ index: Int, _ minimumStart: Int) -> Result {
            guard index < lists.count else { return Result(score: 0, choices: []) }
            let state = State(index: index, minimumStart: minimumStart)
            if let cached = memo[state] { return cached }
            var best = solve(index + 1, minimumStart).prepending(nil, score: -100)
            for candidate in lists[index] where candidate.start >= minimumStart {
                let quality = 1_000 - candidate.edits * 100 - abs(candidate.end - candidate.start)
                let result = solve(index + 1, candidate.end).prepending(candidate.match, score: quality)
                if result.score > best.score { best = result }
            }
            memo[state] = best
            return best
        }

        return solve(0, 0).choices
    }

    /// `earlier`: the corrections at the previous harvest. A fix to the same
    /// words may stray further from the transcript than one edit allows, as
    /// long as it reads as a respelling of what the earlier fix taught.
    /// `context`: the field text just before `replacement`, so its first word
    /// is judged as a sentence start the same way as the words inside it.
    /// `logRejected`: log an edit that isn't learned, for a window that
    /// changed since the last harvest, so a settled one isn't logged again.
    public static func edits(
        original: String, replacement: String, earlier: [LearnedCorrection] = [], context: String = "",
        logRejected: Bool = false
    ) -> DictationEdits {
        let before = words(in: original)
        let after = words(in: replacement)
        guard !before.isEmpty else { return DictationEdits() }
        guard !after.isEmpty else { return DictationEdits(changed: [before.indices], deleted: [before.indices]) }
        let matches = lcsPairs(before.map(\.text), after.map(\.text), caseSensitive: true)
        var output = DictationEdits()
        var previousBefore = -1
        var previousAfter = -1

        for pair in matches + [(before.count, after.count)] {
            let removed = before[(previousBefore + 1)..<pair.0]
            let added = after[(previousAfter + 1)..<pair.1]
            if !removed.isEmpty { output.changed.append((previousBefore + 1)..<pair.0) }
            if !removed.isEmpty, added.isEmpty { output.deleted.append((previousBefore + 1)..<pair.0) }
            if !removed.isEmpty, !added.isEmpty { output.replacedBy[(previousBefore + 1)..<pair.0] = added.map(\.text) }
            for (removedPart, addedPart) in pieces(removed, original, added, replacement)
            where (1...3).contains(removedPart.count) && (1...3).contains(addedPart.count) {
                let originalText = clean(removedPart.map(\.text).joined(separator: " "))
                let replacementText = clean(addedPart.map(\.text).joined(separator: " "))
                let span = removedPart.startIndex..<removedPart.endIndex
                let opensSentence = startsSentence(addedPart[addedPart.startIndex], in: replacement, after: context)
                let candidate = LearnedCorrection(
                    original: originalText, replacement: replacementText, words: span, startsSentence: opensSentence
                )
                // `valid` first: it caps both sides at 60 characters before
                // the quadratic distance runs.
                if valid(originalText), valid(replacementText), originalText != replacementText,
                   isLetterRespelling(originalText, replacementText)
                       // A learned word edited again must also sound like
                       // what it taught ("Shivon" → "Siobhan", not "Karan" →
                       // "Green").
                       || (candidate.nameLike && soundsAlike(originalText, replacementText)
                           && earlier.filter({ $0.words.overlaps(span) }).allSatisfy { soundsAlike($0.replacement, replacementText) })
                       || earlier.contains(where: {
                       $0.words == span && isLetterRespelling($0.replacement, replacementText)
                   }) {
                    output.corrections.append(candidate)
                } else if logRejected, valid(originalText), valid(replacementText), originalText != replacementText {
                    // Not a respelling or a sound-alike, such as a badly
                    // misheard name retyped ("Kiki" → "Nkechi", #263): such
                    // a name goes in the Dictionary by hand. A name for
                    // another name ("Raj" → "Priya") looks the same, so it
                    // isn't learned. The words stay out of the log.
                    Log.learning.debug("Not learned: a \(removedPart.count)-word edit to \(addedPart.count) word(s), neither a respelling nor a sound-alike\(candidate.nameLike ? "; a name goes in the Dictionary by hand" : "", privacy: .public)")
                }
            }
            previousBefore = pair.0
            previousAfter = pair.1
        }
        return output
    }

    /// What learning should do with `edits`, how a dictation now differs from
    /// its original text, given `earlier`, the corrections it carried at the
    /// previous harvest. Edits seen before are skipped. An edit over the
    /// same words as an earlier one revises what it taught, and so does one
    /// that adds a respelled neighbour to it, so "Wispr" then "Flow" typed a
    /// few seconds apart ends as the one phrase "Wispr Flow". An earlier edit
    /// is forgotten when the user took it back (`isUndone`) and no remaining
    /// correction teaches the same spelling.
    public static func steps(for edits: DictationEdits, after earlier: [LearnedCorrection]) -> [LearningStep] {
        let (corrections, undone, _) = sorted(edits, after: earlier)
        let changed: [LearningStep] = corrections.compactMap { correction in
            guard !earlier.contains(correction) else { return nil }
            let overlapped = earlier.filter { $0.words.overlaps(correction.words) }
            guard !overlapped.isEmpty else { return .learn(correction) }
            return .revise(replacing: overlapped, with: correction)
        }
        return changed + undone.map { .forget($0) }
    }

    /// The corrections to compare the next harvest with: the ones `steps`
    /// acted on, the leftovers of a phrase taken back, so a later harvest does
    /// not learn "Wispr" from "Wispr Flow" → "Wispr", plus earlier ones a
    /// longer or ignored edit now covers, so putting their words back later
    /// is still recognized.
    public static func history(after edits: DictationEdits, earlier: [LearnedCorrection]) -> [LearnedCorrection] {
        let (corrections, undone, leftovers) = sorted(edits, after: earlier)
        return corrections + leftovers + earlier.filter { edit in
            !corrections.contains { $0.words.overlaps(edit.words) }
                && edits.changed.contains { $0.overlaps(edit.words) }
                && !undone.contains(edit)
        }
    }

    /// The corrections to act on, the earlier ones the user took back, and
    /// the leftovers of those: a correction over words of a phrase taken back
    /// is part of that deletion ("Wispr Flow" → "Wispr"), not a new spelling.
    private static func sorted(
        _ edits: DictationEdits, after earlier: [LearnedCorrection]
    ) -> (corrections: [LearnedCorrection], undone: [LearnedCorrection], leftovers: [LearnedCorrection]) {
        let candidates = accepted(edits, after: earlier)
        let undone = earlier.filter { edit in
            isUndone(edit, in: edits)
                && !candidates.contains { $0.replacement.lowercased() == edit.replacement.lowercased() }
        }
        let isLeftover = { (correction: LearnedCorrection) in undone.contains { $0.words.overlaps(correction.words) } }
        return (candidates.filter { !isLeftover($0) }, undone, candidates.filter(isLeftover))
    }

    /// The user took the edit back: every change over its words since then
    /// is a deletion inside them. Nothing changed means the original words
    /// are back; deleting exactly the learned word, or one word of a learned
    /// phrase ("Wispr Flow" → "Flow" or "flowcast"), takes it back too.
    /// Deleting a whole sentence around it does not: that is rewriting, not a
    /// verdict on the word.
    private static func isUndone(_ edit: LearnedCorrection, in edits: DictationEdits) -> Bool {
        let taught = words(in: edit.replacement).map(\.text)
        return edits.changed.filter { $0.overlaps(edit.words) }.allSatisfy { span in
            if edits.deleted.contains(span) {
                return edit.words.lowerBound <= span.lowerBound && span.upperBound <= edit.words.upperBound
            }
            guard span == edit.words, let typed = edits.replacedBy[span], typed.count < taught.count else { return false }
            return (0...(taught.count - typed.count)).contains { Array(taught[$0..<($0 + typed.count)]) == typed }
        }
    }

    /// The corrections that may teach or revise a word. One that grows an
    /// earlier correction is kept only when the words it adds are capitalized
    /// like a name and are themselves a respelling, not a case change ("Wispr the" → "Wispr The") or other
    /// wording ("Wispr yesterday" → "Wispr today") next to a learned name.
    private static func accepted(_ edits: DictationEdits, after earlier: [LearnedCorrection]) -> [LearnedCorrection] {
        edits.corrections.compactMap { correction in
            let overlapped = earlier.filter { $0.words.overlaps(correction.words) }
            guard !overlapped.isEmpty, !overlapped.allSatisfy({ $0.words == correction.words }) else { return correction }
            guard overlapped.count == 1 else { return nil }
            let earlier = overlapped[0].words
            // Inside an earlier phrase: the user put back part of it.
            if earlier.lowerBound <= correction.words.lowerBound, correction.words.upperBound <= earlier.upperBound {
                return correction
            }
            return grown(overlapped[0], to: correction)
        }
    }

    private static let breaks = CharacterSet(charactersIn: ".!?;:,…\n\r")

    /// A changed run split into the pieces that can each be one correction.
    /// Words either side of a sentence or clause break are not one phrase
    /// ("whisper. He" → "Wispr. She" is two edits). Where the user added or
    /// removed a break, a run of as many words on each side is cut where the
    /// side with more breaks has them, and a removed break joins words only
    /// into a capitalized name
    /// ("whisper, flowcast" → "Wispr Flow", but not "Wispr he").
    private static func pieces(
        _ removed: ArraySlice<Word>, _ original: String,
        _ added: ArraySlice<Word>, _ replacement: String
    ) -> [(ArraySlice<Word>, ArraySlice<Word>)] {
        guard !removed.isEmpty, !added.isEmpty else { return [] }
        let removedParts = segments(removed, in: original)
        let addedParts = segments(added, in: replacement)
        if removedParts.count == addedParts.count { return Array(zip(removedParts, addedParts)) }
        if addedParts.count == 1, added.count > 1, added.allSatisfy({ $0.text.first?.isUppercase == true }) {
            return [(removed, added)]
        }
        guard removed.count == added.count else { return [] }
        // Cut both sides where the side with more breaks has them, so a full
        // stop added after "Wispr Flow" keeps the phrase whole.
        let lengths = (removedParts.count > addedParts.count ? removedParts : addedParts).map(\.count)
        var offset = 0
        return lengths.map { length in
            defer { offset += length }
            let r = removed.startIndex + offset
            let a = added.startIndex + offset
            return (removed[r..<(r + length)], added[a..<(a + length)])
        }
    }

    /// `run` split wherever the text between two of its words holds a break.
    private static func segments(_ run: ArraySlice<Word>, in text: String) -> [ArraySlice<Word>] {
        guard let first = run.indices.first else { return [] }
        var parts: [ArraySlice<Word>] = []
        var start = first
        for index in run.indices.dropFirst() {
            let gap = text[run[index - 1].range.upperBound..<run[index].range.lowerBound]
            if gap.unicodeScalars.contains(where: breaks.contains) {
                parts.append(run[start..<index])
                start = index
            }
        }
        parts.append(run[start..<run.endIndex])
        return parts
    }

    /// `correction` when the words it adds to `earlier` are a respelled name,
    /// or when it respells the wider span as no more words ("Supa base" →
    /// "Supabase");
    /// otherwise only its change to the words `earlier` covers, so a re-edit of
    /// a learned name still counts beside rewording that is ignored.
    private static func grown(_ earlier: LearnedCorrection, to correction: LearnedCorrection) -> LearnedCorrection? {
        let wider = correction.words
        let inner = earlier.words
        guard wider.lowerBound <= inner.lowerBound, inner.upperBound <= wider.upperBound else { return nil }
        let atStart = inner.lowerBound == wider.lowerBound
        guard atStart || inner.upperBound == wider.upperBound else { return nil }
        let original = words(in: correction.original).map(\.text)
        let replacement = words(in: correction.replacement).map(\.text)
        let taught = words(in: earlier.replacement).map(\.text)
        guard replacement.count > taught.count else {
            // One word respelling the wider span ("Supa base" → "Supabase").
            // Not a contraction ("whisper is" → "Wispr's"), and not the
            // learned word left alone beside a deletion.
            guard replacement.count == 1,
                  !correction.replacement.contains(where: { $0 == "'" || $0 == "’" }),
                  correction.replacement.lowercased() != earlier.replacement.lowercased(),
                  respellsAs(letters(earlier.replacement), letters(correction.replacement), atStart: atStart)
            else { return nil }
            // The letters added to the learned part must respell the words
            // merged into it ("base" in "Supabase"), not something else
            // ("Supabase with" → "SupabasePlus", "Wispr and" → "Wisprs").
            let merged = letters(correction.replacement)
            let learned = letters(earlier.replacement).count
            let rest = String(atStart ? merged.dropFirst(learned) : merged.dropLast(learned))
            let addedCount = wider.count - inner.count
            let addedOriginal = (atStart ? original.suffix(addedCount) : original.prefix(addedCount)).joined(separator: " ")
            guard rest.count >= 2, isLetterRespelling(addedOriginal, rest) else { return nil }
            return correction
        }
        let kept = (atStart ? replacement.prefix(taught.count) : replacement.suffix(taught.count)).joined(separator: " ")
        guard isLetterRespelling(earlier.replacement, kept) else { return nil }
        let addedCount = wider.count - inner.count
        let addedOriginal = (atStart ? original.suffix(addedCount) : original.prefix(addedCount)).joined(separator: " ")
        let addedWords = atStart ? replacement.dropFirst(taught.count) : replacement.dropLast(taught.count)
        let addedReplacement = addedWords.joined(separator: " ")
        if addedWords.allSatisfy({ $0.first?.isUppercase == true }),
           addedOriginal.lowercased() != addedReplacement.lowercased(),
           isLetterRespelling(addedOriginal, addedReplacement) {
            return correction
        }
        // Only when the added words line up one for one with the words they
        // replaced, so `kept` is really the learned part.
        guard addedWords.count == addedCount else { return nil }
        return LearnedCorrection(
            original: earlier.original, replacement: kept, words: inner, startsSentence: atStart && correction.startsSentence
        )
    }

    private static func letters(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The learned part kept as the start (or end) of the merged word:
    /// "Py" in "PyTorch", "Supa" in "Supabase".
    private static func respellsAs(_ learned: String, _ merged: String, atStart: Bool) -> Bool {
        !learned.isEmpty && (atStart ? merged.hasPrefix(learned) : merged.hasSuffix(learned))
    }

    /// Whether `replacement` could be the same words respelled rather than
    /// different wording, by letters alone. The iPhone keyboard's dictation
    /// learning uses the same bound.
    private static func isLetterRespelling(_ original: String, _ replacement: String) -> Bool {
        let a = Array(original.lowercased().filter { $0.isLetter || $0.isNumber })
        let b = Array(replacement.lowercased().filter { $0.isLetter || $0.isNumber })
        guard !a.isEmpty, !b.isEmpty else { return false }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = row
        }
        return previous[b.count] <= max(2, max(a.count, b.count) / 2)
    }

    /// Whether `word` begins a sentence: after `.`, `!`, `?`, `…`, `:` or a
    /// line break, after a list marker (`-`, `*`, `•`) that starts a line, or
    /// in a quotation opened after a comma (`He said, "Green…`), or at the
    /// start of the field. `context` is the text before `text`.
    private static func startsSentence(_ word: Word, in text: String, after context: String = "") -> Bool {
        let text = context + text[..<word.range.lowerBound]
        var index = text.endIndex
        var quoted = false
        var marker = false
        var spaced = false
        while index > text.startIndex {
            index = text.index(before: index)
            let character = text[index]
            if character.isNewline { return true }
            if character.isWhitespace { spaced = true; continue }
            // A quote opens the word's sentence only when it touches the word.
            if "\"“”'‘’([".contains(character) { quoted = quoted || (!spaced && "\"“'‘".contains(character)); continue }
            if !marker, "-*•".contains(character) { marker = true; continue }
            if marker { return false }
            return ".!?…:".contains(character) || (quoted && character == ",")
        }
        return true
    }

    /// Every word capitalized, as a name is written.
    static func isNameLike(_ text: String) -> Bool {
        let parts = words(in: text)
        return !parts.isEmpty && parts.allSatisfy { $0.text.first?.isUppercase == true }
    }

    /// Whether two spellings could be the same name heard by an English
    /// speech model: the same consonant skeleton, ignoring what Indian
    /// languages (Tamil above all) do not distinguish or English spells
    /// differently: vowels and vowel length, aspiration (th, dh, bh), voicing
    /// of k/g and t/d, s/sh/ch/j, v/w/b, f/ph, Tamil zh as l, doubled letters.
    /// At least three consonants, so short words ("for" and "Priya") never
    /// match. "Sharon" and "Saran", "shivon" and "Siobhan", "tongue gum" and
    /// "Thangam" match; "Mark" and "Mike", "please" and "Balaji" do not.
    static func soundsAlike(_ a: String, _ b: String) -> Bool {
        let x = skeleton(a)
        return x == skeleton(b) && x.filter { $0 != "a" }.count >= 3
    }

    private static func skeleton(_ text: String) -> String {
        var s = text.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter(\.isLetter)
        for (from, to) in [("zh", "l"), ("ck", "k"), ("ph", "f"), ("sh", "s"), ("ch", "s"), ("x", "ks"), ("q", "k")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        let letters = Array(s)
        var out: [Character] = []
        for (index, letter) in letters.enumerated() {
            let next = index + 1 < letters.count ? letters[index + 1] : " "
            let mapped: Character?
            switch letter {
            case "a", "e", "i", "o", "u", "y", "h": mapped = index == 0 && letter != "h" ? "a" : nil
            case "c": mapped = "eiy".contains(next) ? "s" : "k"
            case "g", "k": mapped = "k"
            case "d", "t": mapped = "t"
            case "b", "v", "w": mapped = "v"
            case "f": mapped = "f"
            case "j", "z", "s": mapped = "s"
            default: mapped = letter
            }
            if let mapped, out.last != mapped { out.append(mapped) }
        }
        return String(out)
    }

    private struct State: Hashable {
        let index: Int
        let minimumStart: Int
    }

    private struct Result {
        let score: Int
        let choices: [Match?]

        func prepending(_ match: Match?, score addition: Int) -> Result {
            Result(score: score + addition, choices: [match] + choices)
        }
    }

    /// Windows of the field within `allowedEdits` word edits of the insertion.
    ///
    /// Words are interned to integers and one Levenshtein table per start
    /// position yields the distance to every window length at once, so the
    /// cost is O(field × insertion²) instead of the O(field × insertion³) of
    /// scoring each window separately. Starts whose window cannot contain
    /// enough of the insertion's words are skipped before any table is built,
    /// which is most of a long document.
    private static func candidates(for insertion: String, in current: String, fieldWords: [Word]) -> [Candidate] {
        let source = words(in: insertion)
        guard !source.isEmpty else { return [] }
        let allowedEdits = max(1, Int(ceil(Double(source.count) * 0.3)))
        let minimumCount = max(1, source.count - allowedEdits)
        let maximumCount = source.count + allowedEdits
        let requiredHits = source.count - allowedEdits

        var ids: [String: Int] = [:]
        func intern(_ key: String) -> Int {
            if let id = ids[key] { return id }
            ids[key] = ids.count
            return ids.count - 1
        }
        let sourceIDs = source.map { intern($0.key) }
        let sourceSet = Set(sourceIDs)
        let fieldIDs = fieldWords.map { ids[$0.key] ?? -1 }
        let isHit = fieldIDs.map { sourceSet.contains($0) }

        var hits = isHit.prefix(maximumCount).reduce(0) { $0 + ($1 ? 1 : 0) }
        var previous = [Int](repeating: 0, count: maximumCount + 1)
        var row = [Int](repeating: 0, count: maximumCount + 1)
        var found: [Candidate] = []
        found.reserveCapacity(candidateLimit + 1)
        func ranksBefore(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
            if lhs.edits != rhs.edits { return lhs.edits < rhs.edits }
            return lhs.start < rhs.start
        }
        func keep(start: Int, end: Int, edits: Int) {
            if found.count == candidateLimit, let last = found.last, !(edits < last.edits || (edits == last.edits && start < last.start)) { return }
            let range = fieldWords[start].range.lowerBound..<fieldWords[end - 1].range.upperBound
            let candidate = Candidate(match: Match(window: String(current[range]), range: range), start: start, end: end, edits: edits)
            let position = found.firstIndex { ranksBefore(candidate, $0) } ?? found.count
            found.insert(candidate, at: position)
            if found.count > candidateLimit { found.removeLast() }
        }

        for start in fieldWords.indices {
            defer {
                if start + maximumCount < fieldIDs.count, isHit[start + maximumCount] { hits += 1 }
                if isHit[start] { hits -= 1 }
            }
            guard hits >= requiredHits, start + minimumCount <= fieldWords.count else { continue }
            let width = min(maximumCount, fieldWords.count - start)
            for j in 0...width { previous[j] = j }
            var aborted = false
            for (i, sourceID) in sourceIDs.enumerated() {
                row[0] = i + 1
                var rowMinimum = row[0]
                for j in 1...width {
                    let cost = fieldIDs[start + j - 1] == sourceID ? previous[j - 1] : min(previous[j - 1], previous[j], row[j - 1]) + 1
                    row[j] = cost
                    if cost < rowMinimum { rowMinimum = cost }
                }
                if rowMinimum > allowedEdits { aborted = true; break }
                swap(&previous, &row)
            }
            guard !aborted else { continue }
            for count in minimumCount...width {
                let edits = previous[count]
                guard edits <= allowedEdits else { continue }
                keep(start: start, end: start + count, edits: edits)
            }
        }
        return found
    }

    private static let candidateLimit = 24

    private static func words(in text: String) -> [Word] {
        var result: [Word] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) {
            _, range, _, _ in
            let value = String(text[range])
            result.append(Word(text: value, key: clean(value).lowercased(), range: range))
        }
        return result
    }

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: "'-")))
    }

    private static func valid(_ text: String) -> Bool {
        guard (1...60).contains(text.count), text.contains(where: { $0.isLetter || $0.isNumber }) else { return false }
        return !text.allSatisfy { $0.isNumber || $0.isWhitespace }
    }

    private static func lcsPairs(_ lhs: [String], _ rhs: [String], caseSensitive: Bool) -> [(Int, Int)] {
        let left = caseSensitive ? lhs : lhs.map { $0.lowercased() }
        let right = caseSensitive ? rhs : rhs.map { $0.lowercased() }
        var table = [[Int]](repeating: [Int](repeating: 0, count: right.count + 1), count: left.count + 1)
        if !left.isEmpty, !right.isEmpty {
            for i in stride(from: left.count - 1, through: 0, by: -1) {
                for j in stride(from: right.count - 1, through: 0, by: -1) {
                    table[i][j] = left[i] == right[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
                }
            }
        }
        var pairs: [(Int, Int)] = []
        var i = 0
        var j = 0
        while i < left.count, j < right.count {
            if left[i] == right[j] {
                pairs.append((i, j)); i += 1; j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return pairs
    }
}
