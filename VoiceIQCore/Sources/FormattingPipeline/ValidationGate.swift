import Foundation
import VoiceIQBridge

/// Strips the wrappers a model sometimes puts around its answer.
public enum ValidationGate {
    /// Strips model artifacts that are not failures: code fences, "CLEAN:"/"Transcript:"
    /// labels, wrapping quotes.
    public static func stripArtifacts(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            s = s.replacingOccurrences(of: "```[a-z]*\n?", with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: "```", with: "")
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for label in ["CLEAN:", "Clean:", "Transcript:", "TRANSCRIPT:"] where s.hasPrefix(label) {
            s = String(s.dropFirst(label.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.count > 1, s.hasPrefix("\""), s.hasSuffix("\"") {
            s = String(s.dropFirst().dropLast())
        }
        return s
    }

    /// The written text without a start that repeats the end of the text
    /// already before the cursor ("[7] ", "3. ", "Hi Priya, "), when the
    /// speaker did not say it: the field already holds it, so inserting it
    /// would double it. A start the transcript also has is a spoken repeat
    /// and stays. MEASURED 2026-11-28 (eval/dictation/echo.py, 30 cases × 3):
    /// GPT-6 Luna repeated a line marker in 5 of 90 dictations, 1 of 90 with
    /// the FIELD rule against it; this drops each of those and changed no
    /// other output of 270 (0 of 99 inserted on the final 33-case set).
    ///
    /// Two more starts are the field's, not the speaker's. After a line
    /// that so far holds only its number ("[4] ", "4. "), another number
    /// written as a marker ("[5] ", "5. "): the line has its marker.
    /// And a whole earlier line of the field, written again before what
    /// was said. MEASURED 2026-11-30 on numbered notes with two looked-at
    /// windows in the prompt (36 calls, GPT-6 Luna): the writer opened with
    /// another line's number in 6, where it opened with the field's own in
    /// 4 of 36 with one window. A signed build inserted the line above the
    /// cursor once in three such dictations. Neither is dropped when it can
    /// be the speaker's: a line said again, with a word heard differently
    /// or after another sentence; a sentence that only begins as an earlier
    /// line does; and the first number of a list the text goes on with.
    public static func droppingEcho(_ text: String, before: String, transcript: String) -> String {
        let tail = String(before.trimmingCharacters(in: .whitespacesAndNewlines).suffix(80))
        let lastLine = tail.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        for length in stride(from: min(tail.count, text.count), through: 1, by: -1) {
            let ending = tail.suffix(length), start = text.prefix(length)
            guard start.compare(ending, options: .caseInsensitive) == .orderedSame,
                  ending.startIndex == tail.startIndex || tail[tail.index(before: ending.startIndex)].isWhitespace,
                  start.endIndex == text.endIndex || text[start.endIndex].isWhitespace else { continue }
            // Conservative: a marker or label ("[7]", "3.", "-", "Today:"),
            // a name with its comma, or several words. A lone word or a
            // plain number ("2024") could be the writer's own.
            let repeated = words(String(start))
            let marked = start.contains { $0.isPunctuation || $0.isSymbol }
            guard (marked && (length > 1 || String(ending) == lastLine)) || repeated.count > 1,
                  !spoken(repeated, in: transcript) else { return text }
            let rest = text[start.endIndex...].drop { $0.isWhitespace }
            return rest.isEmpty ? text : String(rest)
        }
        let lines = before.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var echo: Substring?
        // A line the speaker said again stays; only its number can be the field's.
        if let line = lines.dropLast().last(where: { words($0).count >= 4 && text.lowercased().hasPrefix($0.lowercased()) }),
           let end = line.last, ".!?…".contains(end) || text.dropFirst(line.count).first == "\n",
           !said(words(String(line.trimmingPrefix(listMarker))), in: transcript) {
            echo = text.prefix(line.count)
        } else if lines.last?.wholeMatch(of: listMarker) != nil, let marker = text.prefixMatch(of: listMarker)?.0,
                  !spoken(words(String(marker)), in: transcript), !opensAList(text) {
            echo = marker
        }
        guard let echo, let next = text[echo.endIndex...].first, next.isWhitespace else { return text }
        let rest = text[echo.endIndex...].drop { $0.isWhitespace }
        return rest.isEmpty ? text : String(rest)
    }

    /// "[4]", "4." or "4)": a numbered line's marker.
    nonisolated(unsafe) private static let listMarker = #/(\[?)(\d{1,3})([\].)])/#

    /// The start the writing model asked for (`LineStart`), held to what
    /// was said. A spoken "new line" or "new paragraph" that opens the
    /// transcript, followed by a pause mark, decides it. Unless the user's
    /// writing rules speak of layout, the shape of the field decides next
    /// (`FieldLayout.expectedStart`: a mail's body, sign-off and name, a
    /// list's next entry), whatever the writer wrote. After a finished
    /// sentence, a break stays only for a sign-off ("Thanks, Arun") or the
    /// next of a run of labelled lines ("Wednesday: ..." under
    /// "Tuesday: ..."), or a new subject the speaker marks ("Separately,");
    /// anything else said there goes on the same line. MEASURED 2026-11-29
    /// (eval/dictation/linebreak.py, 55 cases × 3): without this, GPT-6 Luna
    /// asked for a new paragraph after a finished sentence that the
    /// dictation went on from in 8 of 165 calls; with it, 0.
    public static func checkedStart(_ start: LineStart, text: String, before: String, transcript: String,
                                    customRules: String = "") -> LineStart {
        let range = NSRange(transcript.startIndex..., in: transcript)
        if let match = spokenBreak.firstMatch(in: transcript, range: range),
           let kind = Range(match.range(at: 1), in: transcript) {
            return transcript[kind].lowercased() == "line" ? .newLine : .newParagraph
        }
        // The user's own writing rules decide layout when they speak of it.
        if EmailLayout.rulesDecideLayout(customRules) { return start }
        if let expected = FieldLayout.expectedStart(before: before, text: text) { return expected }
        guard start != .sameLine else { return start }
        let line = before.split(separator: "\n").last { !$0.allSatisfy(\.isWhitespace) } ?? ""
        let closing: Set<Character> = ["\"", "'", "”", "’", ")", "]"]
        guard let last = line.last(where: { !$0.isWhitespace && !closing.contains($0) }), ".!?…".contains(last)
        else { return start }
        let labelled = { (text: Substring) in text.range(of: #"^\s*[\p{L}\p{N}]+(?: [\p{L}\p{N}]+){0,2}: \S"#, options: .regularExpression) != nil }
        if FieldLayout.isSignOff(text)
            || text.range(of: newSubject, options: [.regularExpression, .caseInsensitive]) != nil
            || labelled(line) && labelled(Substring(text)) { return start }
        return .sameLine
    }

    nonisolated(unsafe) private static let spokenBreak = try! NSRegularExpression(
        pattern: #"^\W*(?:(?:um|uh|so|okay|ok)\W+)*(?:new|next) (line|paragraph)\s*[.,:;!?]"#, options: .caseInsensitive)

    /// A new subject the speaker marks as one: "Separately, ...".
    private static let newSubject = #"^(?:separately|on (?:another|a different|a separate|an unrelated) note|moving on|unrelated|next steps)\b"#

    /// The written text without a sentence end the writer put before it
    /// when the text before the cursor stops on a word that needs more
    /// after it (`needsMore`): after "I think we should", ". Push the
    /// launch" is "Push the launch". The first word is lowercased only
    /// when it is never a name (`SurroundingText`'s rule).
    public static func continuingSentence(_ text: String, before: String) -> String {
        let last = before.trimmingCharacters(in: .whitespaces).split(separator: " ").last.map { $0.lowercased() } ?? ""
        guard needsMore.contains(last), let mark = text.first, ".!?".contains(mark) else { return text }
        let rest = String(text.dropFirst().drop { $0 == " " })
        return rest.isEmpty ? text : SurroundingText.lowercasingFirstWord(rest)
    }

    /// The words that need more after them. `PromptV1.fieldSection` gives
    /// the writer this list, so the prompt and `continuingSentence` name
    /// the same words. "To", "that", "will" and "with" are not in it: each
    /// can end a sentence ("I agree with that", "She's the one I spoke
    /// with"), and after one the writer decides. MEASURED 2026-11-29
    /// (eval/dictation/sentence.py, 48 fields × 5 on GPT-6 Luna): with
    /// "with" in the list this check dropped 17 sentence ends, every one
    /// after a whole sentence. "Should" can end a sentence too ("Yes, we
    /// should"). It stays because the writer has put a stop between "I
    /// think we should" and "Push the launch".
    static let needsMore = ["should", "the", "a", "an", "and"]

    /// The number of a list's next item that the writer left out: after
    /// "2. Reserve the hotel", RAW "Three, rent a car." written "Rent a car."
    /// is "3. Rent a car.", which the layout then puts on its own line. Only
    /// when RAW opens with that number and a pause mark.
    public static func restoringListNumber(_ text: String, before: String, transcript: String) -> String {
        let line = before.split(separator: "\n").last { !$0.allSatisfy(\.isWhitespace) } ?? ""
        guard let item = line.firstMatch(of: #/^\s*(\d{1,3})([.)]) \S/#), let number = Int(item.1),
              let first = text.first, !first.isNumber,
              let said = transcript.firstMatch(of: #/^\W*([\p{L}\d]+)\s*[,.:;]/#),
              (numberWords[said.1.lowercased()] ?? Int(said.1)) == number + 1 else { return text }
        // The writer kept the number as a word ("Three, rent a car."): it becomes the marker.
        var rest = Substring(text)
        if let kept = text.firstMatch(of: #/^(\p{L}+)[,.:;]?\s+/#), numberWords[kept.1.lowercased()] == number + 1 {
            rest = text[kept.range.upperBound...]
        }
        return "\(number + 1)\(item.2) " + rest.prefix(1).uppercased() + rest.dropFirst()
    }


    /// The words open the transcript, after any fillers ("so um hi Priya").
    /// A number also counts when the transcript opens with that number
    /// spoken ("three" written "3.", "one hundred" written "100."); "okay,
    /// one more thing" after "[1] " does not.
    private static func spoken(_ repeated: [String], in transcript: String) -> Bool {
        guard !repeated.isEmpty else { return false }
        let all = words(transcript)
        let heard = all.prefix(repeated.count + 4)
        if heard.indices.contains(where: { heard[$0...].starts(with: repeated) }) { return true }
        // After a filler the number counts only as a sentence of its own
        // ("Okay, one hundred."), not as the start of one ("okay, one more thing").
        let afterFiller = transcript.firstMatch(of: #/^\W*(?:(?:um|uh|so|okay|ok)\W+)+([^.,:;!?]+)[.,:;!?]/#.ignoresCase())
            .map { words(String($0.1)) }.flatMap { openingNumber($0, whole: true) }
        guard let said = openingNumber(all) ?? afterFiller else { return false }
        return repeated.contains { Int($0) == said }
    }

    /// Whether the speaker said `line`. A line that is dropped loses what
    /// the speaker said, and one kept only repeats a line of the field, so
    /// a line counts as said unless the transcript plainly does not have
    /// it. It was said when its words open the transcript (`spoken`) or one
    /// of its sentences, in order, where a line of four words or more may
    /// have one the speech model heard differently ("Kalivani", "five" for
    /// "5"). It was said, too, when the transcript has the line's longer
    /// words, in any order and in any of its sentences: all of them when
    /// the line has two or three, all but one when it has four or more. The
    /// writer adds the small words speech leaves out ("Invoice due Friday"
    /// is "The invoice is due Friday."), puts a sentence in written order,
    /// and joins two sentences into one or one line. A number the line has
    /// in digits may be heard as many words ("$125.50" as "one hundred
    /// twenty five dollars and fifty cents"), so it is not looked for, and
    /// the transcript's number words do not count against the reach of the
    /// line's other words.
    private static func said(_ line: [String], in transcript: String) -> Bool {
        if spoken(line, in: transcript) { return true }
        let reach = line.count + 2
        let unnumbered = line.filter { !$0.contains(where: \.isNumber) }
        let numbered = !unnumbered.isEmpty && unnumbered.count < line.count
        let line = numbered ? unnumbered : line
        let long = line.filter { $0.count >= 4 }
        if long.count >= 2 {
            let heard = Set(words(transcript))
            if long.filter({ !heard.contains($0) }).count <= (long.count >= 4 ? 1 : 0) { return true }
        }
        return sentences(in: transcript).contains { sentence in
            let heard = words(String(sentence)).filter { !numbered || !spokenNumbers.contains($0) }.prefix(reach)
            return found(line, in: heard) >= line.count - (line.count < 4 ? 0 : 1)
        }
    }

    /// The transcript's sentences. A mark inside a word ("2.31.0") ends none.
    private static func sentences(in transcript: String) -> [Substring] {
        var sentences: [Substring] = [], start = transcript.startIndex
        for index in transcript.indices where ".!?\n".contains(transcript[index]) {
            let next = transcript.index(after: index)
            guard next == transcript.endIndex || transcript[next].isWhitespace || transcript[index] == "\n" else { continue }
            sentences.append(transcript[start..<index])
            start = next
        }
        return sentences + [transcript[start...]]
    }

    /// How many of `words` are in `heard`, each after the one before.
    private static func found(_ words: [String], in heard: ArraySlice<String>) -> Int {
        var heard = heard
        return words.filter { word in
            guard let index = heard.firstIndex(of: word) else { return false }
            heard = heard[(index + 1)...]
            return true
        }.count
    }

    /// Whether the text is a numbered list of the writer's own: its second
    /// numbered line has the number after the first's.
    private static func opensAList(_ text: String) -> Bool {
        let numbers = text.split(separator: "\n").compactMap { line in
            line.drop(while: \.isWhitespace).prefixMatch(of: listMarker).flatMap { Int($0.2) }
        }
        return numbers.count > 1 && numbers[1] == numbers[0] + 1
    }

    /// The number the words open with, to 999: "five", "twenty five", "one
    /// hundred and four", "12". With `whole`, only when they are nothing else.
    private static func openingNumber(_ words: [String], whole: Bool = false) -> Int? {
        var total: Int?
        for word in words.prefix(5) {
            if total == nil, let digits = Int(word) { return !whole || words.count == 1 ? digits : nil }
            if word == "hundred", let units = total, units < 10 {
                total = units * 100
            } else if word == "and", let sum = total, sum % 100 == 0 {
                continue
            } else if let value = numberWords[word] ?? tens[word], total.map({ $0 % (value < 10 ? 10 : 100) == 0 }) ?? true {
                total = (total ?? 0) + value
            } else if whole {
                return nil
            } else {
                break
            }
        }
        return total
    }

    private static let spokenNumbers = Set(tens.keys).union(["hundred", "thousand", "million", "point"])
        .union(numberWords.keys.filter { !$0.hasSuffix("th") && !["first", "second", "third"].contains($0) })

    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]

    private static let numberWords: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "first": 1, "second": 2, "third": 3,
        "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10,
    ]

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
