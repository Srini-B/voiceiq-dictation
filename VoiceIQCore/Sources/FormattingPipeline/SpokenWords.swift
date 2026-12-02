import Foundation

/// The words of one dictation, for choosing what `PromptV1.screenContext`
/// sends of the screen: the lines that hold something the speaker said when
/// a window's text is longer than its share (`score`), and from a window
/// the speaker looked at, its names and identifiers (`spellings`), whether
/// any of them was said (`namesSomethingSaid`), and what the transcript has
/// in an identifier's place (`heard`). A name or term the speech model has
/// not met is often heard as a sound-alike or as two or three words ("thiru
/// navukarasu", "eng 4821"), so words also match by sound and run together.
///
/// All of that reads Latin letters. A word in another script (Tamil,
/// Chinese, Cyrillic) is a spelling as it stands, since most such scripts
/// have no capital to tell a name by, and it was said when the transcript
/// has its first three characters, since a name takes its endings last.
struct SpokenWords {
    private let transcript: String
    private var said = Set<String>()
    private var sounds = Set<String>()
    /// The words the transcript writes with a capital inside a sentence,
    /// which is how the speech model writes what it takes for a name.
    private var named = Set<String>()
    private var namedSounds = Set<String>()
    /// How the long words that open a sentence sound. Their capital says
    /// nothing, so one counts as a name only where a window spells it
    /// another way.
    private var openingSounds = Set<String>()
    /// The transcript word by word, and where each run of up to eight of
    /// them stands, by the letters and digits of the run.
    private let heard: [Substring]
    private var heardRuns: [String: Range<Int>] = [:]
    /// Each transcript word's letters and digits, and every run of up to
    /// eight transcript words in lowercase, for `pairs`.
    private let heardLetters: [String]
    private let spokenRuns: Set<String>
    /// For `heard(name:)`: how each screen name tried so far sounds, and
    /// how many words it has (a window repeats its names, and `pairs` tries
    /// a run more than once); and the runs of up to six transcript words
    /// that could be a name heard by sound (every word tells and is letters
    /// only), in transcript order, each with its sound and whether every
    /// word has a capital, made when the first name is tried.
    private final class Keys {
        var sound: [String: (key: String?, words: Int)] = [:]
        var nameRuns: [Character: [(run: Range<Int>, sound: String, capitalized: Bool)]]?
        var unsure = false
    }
    private let keys = Keys()
    /// For each word of `heard`, whether the transcript writes it with a
    /// capital inside a sentence, as it writes what it takes for a name.
    private let heardAsName: [Bool]
    /// Whether `heard(name:)` found a run that sounds like a window's name
    /// but is written as ordinary words, so no pair can say it is the name.
    var heardUnsure: Bool { keys.unsure }
    /// Whether each screen word met so far was said, and whether it is a
    /// spelling: a window repeats its words.
    private var met: [String: Bool] = [:]
    private var spelled: [String: Bool] = [:]

    init(_ transcript: String) {
        self.transcript = transcript
        var opens = true, asName: [Bool] = []
        heard = transcript.split(whereSeparator: \.isWhitespace).compactMap { token in
            defer { opens = token.last.map { ".!?".contains($0) } ?? false }
            let bare = Self.bare(token)
            guard !bare.isEmpty else { return nil }
            asName.append(!opens && bare.first?.isUppercase == true)
            return bare
        }
        heardAsName = asName
        heardLetters = heard.map { Self.words(in: String($0)).joined() }
        let lowered = heard.map { $0.lowercased() }
        spokenRuns = Set(lowered.indices.flatMap { start in
            (start..<min(lowered.count, start + 8)).map { lowered[start...$0].joined(separator: " ") }
        })
        for start in heard.indices {
            var letters = ""
            for end in start..<min(start + 8, heard.count) {
                letters += Self.words(in: String(heard[end])).joined()
                if letters.count >= 6, heardRuns[letters] == nil { heardRuns[letters] = start..<(end + 1) }
            }
        }
        let words = Self.words(in: transcript)
        for (index, word) in words.enumerated() {
            add(word)
            if index + 1 < words.count { add(word + words[index + 1]) }
            if index + 2 < words.count { add(word + words[index + 1] + words[index + 2]) }
        }
        var opensSentence = true, before = ""
        for token in transcript.split(whereSeparator: \.isWhitespace) {
            let bare = Self.bare(token), isName = !opensSentence && bare.first?.isUppercase == true
            for word in Self.words(in: String(bare)) where isName && Self.tells(word) {
                for name in [word, before + word] {
                    named.insert(name)
                    if let sound = Self.sound(of: name) { namedSounds.insert(sound) }
                }
                before = word
            }
            if opensSentence, bare.first?.isUppercase == true {
                for word in Self.words(in: String(bare)) where word.count >= 6 && Self.tells(word) {
                    if let sound = Self.sound(of: word) { openingSounds.insert(sound) }
                }
            }
            if !isName { before = "" }
            opensSentence = token.last.map { ".!?".contains($0) } ?? false
        }
    }

    /// Whether `line` shows a name or an identifier that was said: an
    /// identifier said whole or in two of its words ("PAY-3187" for a heard
    /// "Pay 3187"), or a word with a capital that the transcript has as a
    /// name, by its letters or its sound ("Kalaivani" for "Kalivani"). A
    /// capital alone does not count: every window has a File, a View and a
    /// Search, and most dictations say one of them. The word that opens a
    /// sentence has a capital whatever it is, so it counts only when it
    /// has six letters or more and sounds like a window word spelled
    /// another way ("Kalivani will send it"). A "Send" that opens a
    /// sentence finds neither a window's "Send" nor its "Sound", and a
    /// "Sandy" stays clear of a window's "Sandhya": with that window in
    /// the prompt the writing model wrote Sandhya in 12 of 12 calls
    /// (2026-11-30).
    mutating func namesSomethingSaid(_ line: String) -> Bool {
        let saysNative = line.utf8.contains { $0 >= 128 } && line.split(whereSeparator: \.isWhitespace).contains { token in
            let word = Self.bare(token)
            return word.count >= 2 && Self.isNative(word) && transcript.contains(word.prefix(3))
        }
        return saysNative || Self.terms(in: line).contains { term in
            let whole = term.words.joined()
            if term.isIdentifier {
                return wasSaid(whole) || term.words.filter { wasSaid($0) }.count >= 2
            }
            return term.isCapitalized && (named.contains(whole) || term.words.contains { word in
                if named.contains(word) { return true }
                guard let sound = Self.sound(of: word) else { return false }
                return namedSounds.contains(sound) || (!said.contains(word) && openingSounds.contains(sound))
            })
        }
    }

    /// How much of `line` was said: 0 when nothing was. A term that reads as
    /// a name, an identifier or a path counts more than a plain word, and
    /// one said whole ("BIO-1042-S2" for a heard "Bio 1042S2") counts three
    /// times: a page of file names shares its dates and endings with what
    /// was said, and only one line holds the name itself.
    mutating func score(_ line: String) -> Int {
        var score = 0
        for term in Self.terms(in: line) {
            let weight = term.isIdentifier ? 4 : term.isCapitalized ? 3 : 1
            if term.words.count > 1, wasSaid(term.words.joined()) {
                score += 3 * weight * term.words.count
            } else {
                for word in term.words where wasSaid(word) { score += weight }
            }
        }
        return score
    }

    /// What the transcript has where the speaker read `shown` off a window:
    /// the same letters and digits in the same order as other words or with
    /// other marks ("DLT Template ID" for dlt_template_id, "Pay 3187" for
    /// PAY-3187). Nil when the transcript has it as shown or not at all, and
    /// for anything that is not three words or more or holds no digit:
    /// "sign in" is seldom signIn.
    func heard(as shown: Substring) -> String? {
        let words = Self.words(in: String(shown))
        guard words.count >= 3 || shown.contains(where: \.isNumber), shown.contains(where: \.isLetter),
              let run = heardRuns[words.joined()] else { return nil }
        let heard = self.heard[run].joined(separator: " ")
        return heard == shown || self.heard.contains(shown) ? nil : heard
    }

    /// What the transcript has where the speaker said `shown`, a name read off
    /// a window, when it has it spelled another way: the run of transcript
    /// words that sounds like it ("Kalivani Sundarason" for Kalaivani
    /// Sundaresan, "Thirunavukarasupillai" for Thirunavukkarasu Pillai). A
    /// name of two words or more also pairs with a run that sounds nearly
    /// like it, from the same first sound ("Pranislav Wiecek" for Przemysław
    /// Wójcik). Nil when the transcript has it as shown or nothing like it,
    /// or has it only as ordinary words (`heardUnsure`).
    func heard(name shown: String, near: Bool) -> String? {
        guard shown.allSatisfy({ $0.isLetter || " -'’".contains($0) }) else { return nil }
        if keys.nameRuns == nil {
            let latin = heard.map { Self.words(in: Self.latin(String($0))) }
            let fit = latin.map { $0.contains(where: Self.tells) && $0.allSatisfy { $0.allSatisfy(\.isLetter) } }
            let runs = heard.indices.flatMap { start in
                (start + 1...min(heard.count, start + 6)).prefix { fit[$0 - 1] }.compactMap { end in
                    Self.sound(of: latin[start..<end].joined().joined())
                        .map { (run: start..<end, sound: $0, capitalized: heard[start..<end].allSatisfy { $0.first?.isUppercase == true }) }
                }
            }
            // By first sound: a run pairs only with a name that starts as it does.
            keys.nameRuns = Dictionary(grouping: runs) { $0.sound.first! }
        }
        if keys.sound[shown] == nil {
            let screen = Self.words(in: Self.latin(shown))
            keys.sound[shown] = (Self.sound(of: screen.joined()), screen.count)
        }
        guard let (found, words) = keys.sound[shown], let key = found else { return nil }
        let isName = shown.contains(" ") && shown.first?.isUppercase == true
        guard !near || isName && key.count >= 6 else { return nil }
        // An edit distance is at least the difference in length.
        let most = near ? (key.count + 2) / 3 : 0
        var best: (distance: Int, run: Range<Int>)?
        for (run, sound, capitalized) in keys.nameRuns?[key.first!] ?? [] where run.count <= words + 1
            && abs(sound.count - key.count) <= min(most, (best?.distance ?? .max) - 1) {
            let distance = near ? Self.distance(key, sound) : (sound == key ? 0 : 1)
            let fits = near
                ? distance > 0 && distance <= most && (distance <= 1 || capitalized)
                : distance == 0 && (capitalized ? key.count >= 4 : key.count >= 6)
            guard fits, distance < best?.distance ?? .max else { continue }
            best = (distance, run)
        }
        guard let run = best?.run else { return nil }
        let said = heard[run].joined(separator: " ")
        guard said != shown else { return nil }
        // A pair tells the writer to change what it heard, so a match by
        // sound pairs only with a run the transcript writes as a name: a
        // word with a capital that does not open a sentence. "confirmation"
        // is never Conformation; a name heard as ordinary words goes out in
        // the names block instead. An identifier the window writes as one
        // word with the same letters ("settlement batch" for
        // SettlementBatch) is a match by letters, not by sound.
        let asIdentifier = !shown.contains(" ") && shown.dropFirst().contains(where: \.isUppercase)
            && heardLetters[run].joined() == Self.words(in: shown).joined()
        guard asIdentifier || run.contains(where: { heardAsName[$0] }) else {
            keys.unsure = true
            return nil
        }
        return said
    }

    /// The spellings of `piece`, a name or identifier read off a window, that
    /// the transcript has another way, each with what the transcript has:
    /// the longest runs of its words first, and none for a run the
    /// transcript has as shown.
    func pairs(in piece: String) -> [(heard: String, shown: String)] {
        let shown = piece.split(separator: " ").map { String(Self.bare($0)) }
        guard !shown.isEmpty else { return [] }
        var said = Set<Int>(), pairs: [(heard: String, shown: String, run: Range<Int>)] = []
        // No transcript run of more than eight words is tried as one
        // (`heardRuns`), so neither is a longer run of the window's.
        let runs = (1...min(8, shown.count)).reversed().flatMap { length in
            (0...(shown.count - length)).map { $0..<($0 + length) }
        }
        var covered: Set<Int> { said.union(pairs.flatMap(\.run)) }
        for run in runs where covered.isDisjoint(with: run) {
            let text = shown[run].joined(separator: " ")
            if spokenRuns.contains(text.lowercased()) {
                said.formUnion(run)
            } else if let heard = heard(as: Substring(text)) ?? heard(name: text, near: false) {
                pairs.append((heard, text, run))
            }
        }
        // A near pair may take the place of exact ones inside it when it
        // pairs more of the transcript ("Folashade Adeyemi Cole" for
        // Folasade Adeyemi-Cole, over "Adeyemi Cole" for Adeyemi-Cole).
        for run in runs where said.isDisjoint(with: run) {
            let text = shown[run].joined(separator: " ")
            let inside = pairs.filter { $0.run.overlaps(run) }
            guard inside.allSatisfy({ $0.run != run && run.contains($0.run.lowerBound) && run.contains($0.run.upperBound - 1) }),
                  let heard = inside.isEmpty ? heard(name: text, near: true) ?? heard(near: text) : heard(name: text, near: true),
                  !text.lowercased().contains(heard.lowercased()),
                  inside.allSatisfy({ heard.count > $0.heard.count && heard.contains($0.heard) }) else { continue }
            pairs.removeAll { $0.run.overlaps(run) }
            pairs.append((heard, text, run))
        }
        var result = pairs.map { (heard: $0.heard, shown: $0.shown) }
        // A test or a file at the end of a path ("tests/test_settle.py::test_settle_retry").
        for index in shown.indices where !covered.contains(index) {
            let parts = shown[index].split(separator: "::").flatMap { $0.split(separator: "/") }
            for part in parts.dropFirst(parts.count > 1 ? 0 : 1) {
                if let heard = heard(as: part) ?? heard(near: String(part)) { result.append((heard, String(part))) }
            }
        }
        return result
    }

    /// The run of transcript words that has an identifier read off a window
    /// with a few letters or digits lost, added or misheard ("RF0417" for
    /// RF-60417, "test settle item potent replay" for
    /// test_settle_idempotent_replay): one in seven, at least one, from the
    /// same first two, when no other run comes as close.
    private func heard(near shown: String) -> String? {
        let terms = Self.terms(in: shown)
        guard !shown.contains(" "), let term = terms.first, term.isIdentifier, shown.contains(where: \.isLetter) else { return nil }
        let key = term.words.joined()
        guard key.count >= 5 else { return nil }
        var best: (distance: Int, runs: Set<String>)?
        for start in heard.indices where heardLetters[start].count < 2 || heardLetters[start].prefix(2) == key.prefix(2) {
            var said = ""
            for end in start..<min(heard.count, start + term.words.count + 2) {
                said += heardLetters[end]
                guard said.count <= key.count + 3 else { break }
                let most = max(1, key.count / 7)
                guard said.prefix(2) == key.prefix(2), abs(said.count - key.count) <= most else { continue }
                let run = heard[start...end].joined(separator: " ")
                // Plain words are seldom a misheard identifier, unless there are many ("test settle item potent replay").
                let readAsOne = run.contains { $0.isNumber || "-_./".contains($0) } || end - start >= 2
                guard readAsOne else { continue }
                let distance = Self.distance(key, said)
                guard distance > 0, distance <= most else { continue }
                if distance < best?.distance ?? .max { best = (distance, [run]) } else if distance == best?.distance { best?.runs.insert(run) }
            }
        }
        return best?.runs.count == 1 ? best?.runs.first : nil
    }

    /// The names and identifiers the transcript has that nothing accounts
    /// for: no pair has them on its heard side (`paired`) and no window read
    /// (`shown`) has them as the transcript writes them. A name is a word
    /// the transcript writes with a capital inside a sentence; an identifier
    /// is a term that reads as one and has a letter.
    func unsettled(paired: [String], shown: String) -> [String] {
        let pairedWords = Set(paired.flatMap { $0.split(separator: " ").map { String(Self.bare($0)) } })
        var left: [String] = [], opensSentence = true
        let lowered = shown.lowercased()
        for token in transcript.split(whereSeparator: \.isWhitespace) {
            defer { opensSentence = token.last.map { ".!?".contains($0) } ?? false }
            let bare = String(Self.bare(token))
            guard let term = Self.terms(in: bare).first else { continue }
            let isName = !opensSentence && bare.first?.isUppercase == true && term.words.contains(where: Self.tells)
                && !Self.calendar.contains(term.words[0])
            // Not "sign-on", "Stand-up", "PR", "IDs" or "12th": words and abbreviations every dictation has.
            let isWord = bare.allSatisfy { $0.isLetter || $0 == "-" } && !bare.dropFirst().contains(where: \.isUppercase)
            let isAbbreviation = bare.wholeMatch(of: #/[A-Z]{2,4}s?/#) != nil
            let isOrdinal = bare.wholeMatch(of: #/[0-9]+(st|nd|rd|th)/#) != nil
            let isIdentifier = term.isIdentifier && bare.contains(where: \.isLetter) && !isWord && !isAbbreviation && !isOrdinal
            // A name a window spells with the same letters is settled, whatever its capitals ("Lagos" in #ops-lagos).
            guard isName || isIdentifier, !pairedWords.contains(bare),
                  !Self.shows(shown, bare), !(isName && !isIdentifier && Self.shows(lowered, bare.lowercased())) else { continue }
            left.append(bare)
        }
        return left
    }

    private static let calendar: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "march",
        "april", "june", "july", "august", "september", "october", "november", "december",
    ]

    /// Whether `text` has `word` as written, not inside a longer word.
    private static func shows(_ text: String, _ word: String) -> Bool {
        var from = text.startIndex
        while let found = text.range(of: word, range: from..<text.endIndex) {
            let before = found.lowerBound == text.startIndex ? nil : text[text.index(before: found.lowerBound)]
            let after = found.upperBound == text.endIndex ? nil : text[found.upperBound]
            if !(before?.isLetter ?? false || before?.isNumber ?? false), !(after?.isLetter ?? false || after?.isNumber ?? false) { return true }
            from = text.index(after: found.lowerBound)
        }
        return false
    }

    /// Letters that fold to no Latin letter spelled the way they sound.
    private static func latin(_ text: String) -> String {
        guard !text.allSatisfy(\.isASCII) else { return text }
        let folded: [Character: String] = ["Þ": "Th", "þ": "th", "Ð": "D", "ð": "d", "Ø": "O", "ø": "o", "Æ": "Ae", "æ": "ae",
                                           "Ł": "L", "ł": "l", "Đ": "D", "đ": "d", "ß": "ss", "Œ": "Oe", "œ": "oe"]
        return text.map { folded[$0] ?? String($0) }.joined()
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(1, a.count) where !a.isEmpty {
            var previous = row[0]
            row[0] = i
            for j in stride(from: 1, through: b.count, by: 1) {
                let kept = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = kept
            }
        }
        return a.isEmpty ? b.count : row[b.count]
    }

    /// The names and identifiers in `line`, as the window spells them: each
    /// run of neighbouring words that start with a capital, read as an
    /// identifier or a path, or sound like a word that was said and spelled
    /// another way ("paise" for a heard "pies"). A word of up to three
    /// letters between two of them stays ("Leonardo da Vinci", "Bank of
    /// Baroda"), and so does a number after one when it was said ("Rua das
    /// Flores 118, Apt 3B": without it, the writing model took the 118 out
    /// of what was said). The line's other plain words and numbers are left
    /// out, and `;` or `:` ends a run: with every number after a name kept,
    /// two dictations lost their opening sentence in 19 of 48 calls, against
    /// 0 of 48 (2026-11-30).
    mutating func spellings(in line: String) -> [String] {
        var runs: [String] = [], run: [Substring] = [], between: Substring?
        func endRun() {
            if let last = run.last {
                run[run.count - 1] = Self.bare(last)
                runs.append(run.joined(separator: " "))
            }
            run = []
            between = nil
        }
        for token in line.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let bare = Self.bare(token)
            if isSpelling(bare) {
                if let between { run.append(between) }
                between = nil
                run.append(run.isEmpty ? token.drop(while: { $0 != bare.first }) : token)
                if token.last == ";" || token.last == ":" { endRun() }
            } else if !run.isEmpty, between == nil, token.count <= 3, token.allSatisfy(\.isLetter), !Self.joiners.contains(String(token)) {
                between = token
            } else if !run.isEmpty, between == nil, bare.allSatisfy(\.isNumber), wasSaid(String(bare)) {
                run.append(token)
            } else {
                endRun()
            }
        }
        endRun()
        return runs
    }

    private mutating func isSpelling(_ token: Substring) -> Bool {
        // Most of a window is small plain words: no capital, digit or mark, and too short to match by sound.
        if token.utf8.count < 5, token.utf8.allSatisfy({ $0 >= 97 && $0 <= 122 }) { return false }
        let token = String(token)
        if let known = spelled[token] { return known }
        let isSpelling = isSpelling(uncached: token)
        spelled[token] = isSpelling
        return isSpelling
    }

    private func isSpelling(uncached token: String) -> Bool {
        if Self.isNative(Substring(token)) { return true }
        guard let first = token.first, let term = Self.terms(in: token).first else { return false }
        if first.isUppercase {
            // "Kalpetta", "Ní", "PM"; not the "The", "In" or "I'll" that opens a sentence.
            return token != "A" && term.words[0] != "i" && !(term.words.count == 1 && Self.common.contains(term.words[0]))
        }
        if term.isIdentifier {
            // "KCR-88412", "v4.12.3", "2026-11-29"; not "14", "1,200" or "06:40".
            return token.contains(where: \.isLetter) || token.dropFirst().dropLast().contains(where: { "-/._".contains($0) })
        }
        return term.words.contains { word in
            word.count >= 5 && !said.contains(word) && Self.sound(of: word).map(sounds.contains) == true
        }
    }

    /// Whether `token` has a letter of a script other than Latin. Accented
    /// Latin ("Ní", "Nguyễn") is read by `terms`.
    private static func isNative(_ token: Substring) -> Bool {
        token.unicodeScalars.contains { scalar in
            scalar.value >= 0x0370 && !(0x1E00...0x1EFF).contains(scalar.value)
                && !(0x2000...0x2BFF).contains(scalar.value) && scalar.properties.isAlphabetic
        }
    }

    /// A word without the quotes, brackets and sentence punctuation around
    /// it. A closing bracket that the word itself opens stays: "14.3(b)".
    private static func bare(_ token: Substring) -> Substring {
        var bare = token
        while let first = bare.first, opening.contains(first) { bare = bare.dropFirst() }
        var unopened: [Character: Int] = [:]
        while let last = bare.last {
            if let opener = openers[last] {
                let count = unopened[last] ?? bare.filter { $0 == last }.count - bare.filter { $0 == opener }.count
                guard count > 0 else { break }
                unopened[last] = count - 1
            } else if !closing.contains(last) {
                break
            }
            bare = bare.dropLast()
        }
        return bare
    }

    private static let opening = Set("\"'`([{‹“‘")
    private static let closing = Set("\"'`›”’,;:!?….")

    private static let joiners: Set<String> = ["and", "or", "the", "for", "to", "in", "on", "at", "by", "is", "was", "are", "but", "if", "as", "vs"]
    private static let openers: [Character: Character] = [")": "(", "]": "[", "}": "{"]

    private mutating func wasSaid(_ word: String) -> Bool {
        if let known = met[word] { return known }
        let was = Self.tells(word) && (said.contains(word) || Self.sound(of: word).map(sounds.contains) == true)
        met[word] = was
        return was
    }

    private mutating func add(_ word: String) {
        guard Self.tells(word) else { return }
        said.insert(word)
        if let sound = Self.sound(of: word) { sounds.insert(sound) }
    }

    /// Lowercase runs of letters and digits, accents removed.
    static func words(in text: String) -> [String] {
        terms(in: text).flatMap(\.words)
    }

    /// One run of characters between spaces: its words, lowercase, split
    /// where punctuation or a capital inside it splits them ("getUserById",
    /// "fix/webhook-retry"), whether it starts with a capital, and whether
    /// it reads as an identifier: it holds a digit, a capital after its
    /// first letter, or one of `_-/.@#` before a letter or digit.
    private struct Term {
        var words: [String] = []
        var isIdentifier = false
        var isCapitalized = false
    }

    private static func terms(in text: String) -> [Term] {
        guard text.utf8.allSatisfy({ $0 < 128 }) else {
            let plain = text.folding(options: .diacriticInsensitive, locale: nil)
            return terms(in: String(decoding: plain.utf8.map { $0 < 128 ? $0 : 32 }, as: UTF8.self))
        }
        // ASCII bytes, without Foundation: this runs on every line of a long
        // window just before the writing model is called.
        var terms: [Term] = [], term = Term(), word: [UInt8] = []
        var previous: UInt8 = 32, marked = false
        func endWord() {
            if !word.isEmpty { term.words.append(String(decoding: word, as: UTF8.self)) }
            word.removeAll(keepingCapacity: true)
        }
        for byte in text.utf8 {
            let isUpper = byte >= 65 && byte <= 90, isDigit = byte >= 48 && byte <= 57
            if isUpper || isDigit || (byte >= 97 && byte <= 122) {
                if isUpper, previous >= 97, previous <= 122 { endWord() }
                if previous == 32 || previous == 9 {
                    term.isCapitalized = isUpper
                } else if isUpper || marked {
                    term.isIdentifier = true
                }
                if isDigit { term.isIdentifier = true }
                word.append(isUpper ? byte + 32 : byte)
                marked = false
            } else {
                endWord()
                if byte == 32 || byte == 9 {
                    if !term.words.isEmpty { terms.append(term) }
                    term = Term()
                    marked = false
                } else {
                    marked = marked || "_-/.@#".utf8.contains(byte)
                }
            }
            previous = byte
        }
        endWord()
        if !term.words.isEmpty { terms.append(term) }
        return terms
    }

    /// Whether a word says anything about which line it came from: not a
    /// word every page holds.
    private static func tells(_ word: String) -> Bool {
        if word.contains(where: \.isNumber) { return word.count >= 2 }
        return word.count >= 3 && !common.contains(word)
    }

    /// A word's consonants as they sound (`SoundAlikeSpelling.SoundKey`, with
    /// romanized spellings evened out), so "Tirunavukarasu" finds
    /// "Thirunavukkarasu" and "Cafca" finds "Kafka". Nil for a word too short
    /// to match by sound alone.
    static func sound(of word: String) -> String? {
        guard word.count >= 4, word.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        let key = SoundAlikeSpelling.SoundKey(SoundAlikeSpelling.folded(word, romanized: true)).consonants
        return key.count >= 3 ? key : nil
    }

    private static let common: Set<String> = [
        "the", "and", "for", "that", "this", "with", "you", "your", "are", "was", "were", "have", "has", "had", "not",
        "but", "can", "will", "would", "could", "should", "from", "they", "them", "their", "there", "then", "than",
        "what", "when", "where", "which", "who", "why", "how", "all", "any", "one", "two", "out", "our", "its", "his",
        "her", "him", "she", "about", "into", "over", "also", "just", "like", "been", "being", "some", "more", "most",
        "other", "these", "those", "here", "please", "thanks", "thank", "yes", "okay", "let", "get", "got", "see",
        "need", "want", "know", "think", "make", "take", "use", "new", "now", "today", "going", "does", "did", "done",
        "after", "before", "because", "still", "very", "well", "back", "only", "each", "both", "same", "next",
        "in", "on", "at", "to", "if", "is", "it", "of", "or", "as", "by", "we", "no", "so", "do", "my", "an", "be", "up",
        "go", "he", "me", "us", "am",
    ]
}
