import Foundation
import NaturalLanguage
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
    public static func droppingEcho(_ text: String, before: String, transcript: String,
                                    start: LineStart = .sameLine) -> String {
        if start == .sameLine || FieldLayout.isGreeting(before), let restarted = droppingRestart(text, before: before, transcript: transcript) {
            return restarted
        }
        if let unechoed = droppingFieldText(text, before: before, transcript: transcript, start: start) { return unechoed }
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
                  !spoken(repeated, in: transcript),
                  !saidAgain(repeated, of: tail, in: transcript, after: String(text[start.endIndex...])) else { return text }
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
        pattern: #"^\W*(?:(?:um|uh|uhm|erm|er|ah|eh|hmm|so|okay|ok)\W+)*(?:new|next) (line|paragraph)\s*[.,:;!?]"#, options: .caseInsensitive)

    /// A new subject the speaker marks as one: "Separately, ...".
    private static let newSubject = #"^(?:separately|on (?:another|a different|a separate|an unrelated) note|moving on|unrelated|next steps)\b"#

    /// The written text without a sentence end the writer put before it
    /// when the text before the cursor stops on a word that needs more
    /// after it (`needsMore`): after "I think we should", ". Push the
    /// launch" is "Push the launch". The first word is lowercased only
    /// when it is never a name (`SurroundingText`'s rule).
    public static func continuingSentence(_ text: String, before: String) -> String {
        // The cursor's line: after a line break the dictation starts afresh.
        let line = before.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? ""
        let last = line.split(whereSeparator: \.isWhitespace).last.map { $0.lowercased() } ?? ""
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

    /// A spoken "new line" is one line break: where the writer left a blank
    /// line between the words around it, the blank line goes. Seen 2026-12-07
    /// on non-live STT-3.7: "Thanks for the update. New line. I will review
    /// the draft tonight." came back as two paragraphs.
    public static func keepingSpokenLineBreaks(_ text: String, transcript: String) -> String {
        let laid = SpokenMarks.layout(in: transcript)
        // The words around each line break and each paragraph break the speaker said.
        var breaks = Set<[String]>(), paragraphs = Set<[String]>()
        let chars = Array(laid)
        var i = 0
        while i < chars.count {
            guard chars[i] == "\n" else { i += 1; continue }
            var end = i
            while end < chars.count, chars[end] == "\n" { end += 1 }
            if let last = spokenWords(String(chars[..<i])).last, let first = spokenWords(String(chars[end...])).first {
                if end - i == 1 { breaks.insert([last, first]) } else { paragraphs.insert([last, first]) }
            }
            i = end
        }
        // The same two words around a spoken paragraph too: which blank line is which can't be told.
        breaks.subtract(paragraphs)
        guard !breaks.isEmpty else { return text }
        var out = "", cursor = text.startIndex
        for match in text.matches(of: #/[ \t]*\n(?:[ \t]*\n)+/#) {
            guard let last = spokenWords(String(text[..<match.range.lowerBound])).last,
                  let first = spokenWords(String(text[match.range.upperBound...])).first,
                  breaks.contains([last, first]) else { continue }
            out += text[cursor..<match.range.lowerBound] + "\n"
            cursor = match.range.upperBound
        }
        return out + text[cursor...]
    }

    /// `words` without hesitations, which the writer leaves out.
    private static func spokenWords(_ text: String) -> [String] { words(text).filter { !hesitations.contains($0) } }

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

    /// Whether the answer written again without the field can go in: it has
    /// words and passes the same check. When it doesn't, neither answer is
    /// what was said, and the app inserts the transcript tidied.
    /// Seen 2026-12-03 (0.10.0 pass 2, TextEdit): with an email in the
    /// field, "reply to this email saying yes" came back "Yes." both times.
    public static func acceptedWithoutField(_ again: String, before: String, transcript: String,
                                            outputScript: OutputScript = .native, terms: [String] = [], protected: [String] = [],
                                            rules: [ReplacementEngine.Rule] = []) -> Bool {
        let answer = processedAnswer(again, start: .sameLine, before: before, transcript: transcript,
                                     outputScript: outputScript, terms: terms, vocabulary: terms, protected: protected, rules: rules)
        return answer.decision == .keep && !answer.text.isEmpty
    }

    /// The writer let the field's text change what was said, so the app asks
    /// again without the field and joins that answer the same way. The signs:
    /// words the speaker took back ("on the whole repo, scratch that, only on
    /// the changed files") are still written; a name is missing; most of what was said is
    /// gone; or a new sentence lost a first word the field's last sentence
    /// ends with. MEASURED 2026-12-01 (eval/dictation/fidelity.py, R9, R13,
    /// C5, C12): with field text the writer did these in 5 to 10 of 10 calls;
    /// without the field, 0 of 4 each.
    public static func writesAgainWithoutField(_ written: String, before: String, transcript: String,
                                               outputScript: OutputScript = .native, terms: [String] = [], protected: [String] = []) -> Bool {
        writerDecision(written, before: before, transcript: transcript, outputScript: outputScript,
                       terms: terms, protected: protected) != .keep
    }

    enum WriterDecision { case keep, retry, tidy }
    private enum CheckStage { case standalone, beforeLayout, insertion }

    /// Both writer attempts pass through the same checks, including edits
    /// made after the answer came back. Only the first attempt can retry.
    static func processedAnswer(_ answer: String, start: LineStart, before: String, transcript: String,
                                outputScript: OutputScript = .native, terms: [String] = [], vocabulary: [String],
                                protected: [String] = [], rules: [ReplacementEngine.Rule] = [], customRules: String = "")
        -> (decision: WriterDecision, text: String, start: LineStart) {
        let resolved = TakebackResolver.resolve(transcript, terms: terms + protected)
        return processedAnswer(answer, start: start, before: before, resolved: resolved, outputScript: outputScript,
                               terms: terms, vocabulary: vocabulary, protected: protected, rules: rules, customRules: customRules)
    }

    static func processedAnswer(_ answer: String, start: LineStart, before: String, resolved: TakebackResolver.ResolvedTranscript,
                                outputScript: OutputScript, terms: [String], vocabulary: [String],
                                protected: [String], rules: [ReplacementEngine.Rule], customRules: String, screenText: [String] = [])
        -> (decision: WriterDecision, text: String, start: LineStart) {
        let transcript = resolved.text
        let protected = resolved.withdrawn.isEmpty ? protected : protected.filter {
            !ReplacementEngine.protectedRanges([$0], in: transcript).isEmpty
        }
        func check(_ text: String, line: LineStart, stage: CheckStage) -> WriterDecision {
            writerDecision(text, before: before, resolved: resolved, outputScript: outputScript,
                           terms: terms, protected: protected, rules: rules, line: line, screenText: screenText, stage: stage)
        }
        let stripped = stripArtifacts(answer)
        // The caller distinguishes no speech from an artifact-only failure.
        guard !stripped.isEmpty else { return (.keep, "", .sameLine) }
        let line = checkedStart(start, text: stripped, before: before, transcript: transcript, customRules: customRules)
        let initial = check(stripped, line: line, stage: .beforeLayout)
        guard initial == .keep else { return (initial, "", start) }
        let heard = ruleCorrected(transcript, protected: protected, rules: rules)
        let comparison = ReplacementEngine.apply(rules, to: stripped, protected: protected) == stripped ? heard : transcript
        guard let guarded = DictionaryTermGuard.apply(stripped, transcript: comparison, terms: vocabulary, protected: protected)
        else { return (.tidy, "", start) }
        let unechoed = droppingEcho(guarded, before: before, transcript: transcript, start: line)
        let continued = continuingSentence(unechoed.trimmingCharacters(in: .whitespacesAndNewlines), before: before)
        let numbered = restoringListNumber(continued, before: before, transcript: transcript)
        let text = keepingSpokenLineBreaks(EmailLayout.apply(numbered, customRules: customRules), transcript: transcript)
        let finalLine = checkedStart(start, text: text, before: before, transcript: transcript, customRules: customRules)
        let final = check(text, line: finalLine, stage: .insertion)
        guard final == .keep else { return (final, "", start) }
        let result = ReplacementEngine.apply(rules, to: text, protected: protected)
        guard result == guarded || DictionaryTermGuard.preservesSpellings(protected, in: result, transcript: heard)
        else { return (.tidy, "", start) }
        return (.keep, result, finalLine)
    }

    private static func ruleCorrected(_ raw: String, protected: [String], rules: [ReplacementEngine.Rule]) -> String {
        guard !rules.isEmpty else { return raw }
        let notes = PromptV1.spelledWords(raw).map { String(raw[$0.span]) }
        return ReplacementEngine.apply(rules, to: raw, protected: protected + notes)
    }

    static func writerDecision(_ answerText: String, before: String, transcript raw: String,
                               outputScript: OutputScript = .native, terms: [String] = [], protected: [String] = [],
                               rules: [ReplacementEngine.Rule] = []) -> WriterDecision {
        let resolved = TakebackResolver.resolve(raw, terms: terms + protected)
        return writerDecision(answerText, before: before, resolved: resolved, outputScript: outputScript,
                              terms: terms, protected: protected, rules: rules)
    }

    private static func writerDecision(_ answerText: String, before: String, resolved: TakebackResolver.ResolvedTranscript,
                                       outputScript: OutputScript, terms: [String], protected: [String],
                                       rules: [ReplacementEngine.Rule], line: LineStart = .sameLine, screenText: [String] = [],
                                       stage: CheckStage = .standalone) -> WriterDecision {
        // Compare the spelling that will be inserted, whether the writer
        // applied the Dictionary rule itself or left it to ReplacementEngine.
        let heard = ruleCorrected(resolved.text, protected: protected, rules: rules)
        let corrected = Tidy.applyingMarks(heard, language: nil)
        let written = ReplacementEngine.apply(rules, to: answerText, protected: protected)
        let hasField = !words(before).isEmpty
        // A spelling instruction applies only to its own occurrence. Keep the
        // heard words for detecting retractions and align the requested spelling.
        var spellings: [Int: String] = [:]
        var noted = Set<Int>()
        var cursor = corrected.startIndex, position = 0
        for note in PromptV1.spelledWords(corrected) {
            position += tokens(String(corrected[cursor..<note.span.lowerBound])).count
            noted.insert(position)
            if let spelled = note.spelled, tokens(note.word ?? spelled).count == 1, tokens(spelled).count == 1 {
                spellings[position] = spelled
            }
            position += tokens(note.word ?? note.spelled ?? "").count
            cursor = note.span.upperBound
        }
        // The comma after a spelling note can open a correction clause.
        let transcript = PromptV1.withSpellingNotesApplied(corrected) { _ in true }
        let answer = tokens(written)
        let output = answer.map(\.word)
        let spoken = tokens(transcript)
        let said = spoken.map(\.word)
        var matchesByRange: [Range<String.Index>: (term: String, indices: [Int])] = [:]
        let dictionary = protected + rules.map(\.right) + terms
        for term in dictionary + resolved.retainedNames where !term.isEmpty {
            guard transcript.range(of: term, options: .caseInsensitive) != nil else { continue }
            for range in ReplacementEngine.protectedRanges([term], in: transcript) where matchesByRange[range] == nil {
                let indices = spoken.indices.filter { range.contains(spoken[$0].original.startIndex) }
                guard let first = indices.first else { continue }
                let heard = String(transcript[range])
                if heard != term, !dictionary.contains(term) { continue }
                let propagated = !protected.contains(term) && term == term.lowercased() && rules.contains {
                    $0.right == term && ReplacementEngine.propagateCase(from: heard, to: term, wrong: $0.wrong) == heard
                }
                let expected = propagated && (!spoken[first].startsSentence || heard == heard.uppercased()) ? heard : term
                matchesByRange[range] = (expected, indices)
            }
        }
        let spelled = said.indices.map { spellings[$0]?.lowercased() ?? said[$0] }
        if (hasField || !spellings.isEmpty), keptBothInstructions(spoken, words: spelled, output: output) { return .retry }
        func alignment(_ tokens: [Token], _ words: [String]) -> [String] {
            words.indices.map { i in
                if i + 1 < words.count, tokens[i + 1].capitalized, !tokens[i + 1].startsClause,
                   let title = tokens[i].title { return title }
                return words[i]
            }
        }
        var retained = DictionaryTermGuard.alignedWords(alignment(spoken, spelled), alignment(answer, output))
        // The field supplies a prefix only if the reply starts at its continuation.
        // A verbatim echo is checked here and again after droppingRestart removes it.
        let restart = restartFragment(before: before, said: said)
        let opening = said.firstIndex { !fillers.contains($0) } ?? said.count
        let continuation = opening + restart.count
        let lead = output.prefix(while: fillers.contains).count
        let hasContinuation = !restart.isEmpty && continuation < said.count
        let continuesField = hasContinuation && (line == .sameLine || FieldLayout.isGreeting(before))
        let omitted = continuesField && retained[continuation] == lead
        let listed = Set(matchesByRange.values.flatMap(\.indices))
        if !omitted, hasContinuation, (opening..<continuation).contains(where: { spoken[$0].isName || listed.contains($0) }) {
            guard output.dropFirst(lead).starts(with: restart),
                  retained[continuation] == lead + restart.count else { return .tidy }
        }
        let restarted = omitted ? opening..<continuation : 0..<0
        var expected: [String?] = spelled.map(Optional.some)
        // Number words are written as digits, so they don't count.
        let kept = said.indices.filter {
            !fillers.contains(said[$0]) && numberWords[said[$0]] == nil
                && Int(said[$0]) == nil && !restarted.contains($0)
        }
        // Only an adjacent repetition of one name can share a written copy.
        func pause(at i: Int) -> Bool {
            transcript[spoken[i - 1].original.endIndex..<spoken[i].original.startIndex].allSatisfy {
                $0.isWhitespace && !$0.isNewline || ",-–—".contains($0)
            }
        }
        var previous: [String: Int] = [:]
        for i in said.indices {
            if spoken[i].startsSentence { previous.removeAll() }
            guard let start = previous.updateValue(i, forKey: said[i]) else { continue }
            let first = start..<i, second = i..<(i + first.count)
            guard second.upperBound <= said.count, !spoken[second].contains(where: \.startsSentence),
                  pause(at: i), spoken[first].elementsEqual(spoken[second], by: { $0.original == $1.original }),
                  !transcript[spoken[start].original.startIndex..<spoken[second.upperBound - 1].original.endIndex].contains(where: ";:".contains) else { continue }
            // A single retained occurrence can cover a run only if the instruction
            // continues immediately after it, even when recognition omitted the pause.
            if first.count == 1 {
                guard spoken[start].isName, !spoken[start].startsClause, let name = retained[start],
                      retained[start - 1] == name - 1, !answer[name].startsClause else { continue }
                var end = i + 1
                while end < said.count, spoken[end].original == spoken[start].original, pause(at: end) { end += 1 }
                guard end + 1 < said.count, ["to", "for"].contains(said[end]),
                      !spoken[end].startsClause, !spoken[end + 1].startsClause,
                      retained[end] == name + 1, retained[end + 1] == name + 2,
                      !answer[name + 1].startsClause, !answer[name + 2].startsClause else { continue }
                for copy in i..<end where retained[copy] == nil {
                    retained[copy] = name
                    expected[copy] = nil
                }
                continue
            }
            let end = second.upperBound
            guard first.allSatisfy({ spoken[$0].isName && !TakebackResolver.excludedFromNames.contains(said[$0]) })
                    || matchesByRange.values.contains(where: { $0.indices.elementsEqual(first) }),
                  start > 0, !spoken[start].startsClause, let left = retained[start - 1],
                  first.allSatisfy({ retained[$0] == left + 1 + $0 - start }), second.allSatisfy({ retained[$0] == nil }),
                  end + 1 < said.count, ["to", "for"].contains(said[end]),
                  !spoken[end].startsClause, !spoken[end + 1].startsClause,
                  let right = retained[end], right == left + 1 + first.count, !answer[right].startsClause,
                  retained[end + 1] == right + 1, !answer[right + 1].startsClause else { continue }
            for (a, b) in zip(first, second) {
                expected[b] = nil
                retained[b] = retained[a]
            }
        }
        func missingWord(_ i: Int) -> Bool { retained[i] == nil }
        let distinct = Set(kept.map { said[$0] })
        func changesScript(_ word: String) -> Bool {
            outputScript == .roman && word.range(of: #"[\p{L}&&[^\p{Latin}]]"#, options: .regularExpression) != nil
        }
        // A spoken correction can withdraw part of a matched term. Keep the
        // Dictionary's case and connectors within each surviving piece.
        // A spoken spelling wins first, then the longest matching term.
        // "code" still applies outside "Visual Studio Code".
        let ordered = matchesByRange.values.sorted { a, b in
            let explicit = protected.contains(a.term)
            if explicit != protected.contains(b.term) { return explicit }
            if a.term.count != b.term.count { return a.term.count > b.term.count }
            return a.indices[0] < b.indices[0]
        }
        var checked = Set<Int>()
        for (term, indices) in ordered {
            guard !indices.allSatisfy(restarted.contains) else { continue }
            let canonical = tokens(term)
            guard canonical.count == indices.count else { return .tidy }
            for piece in indices.split(whereSeparator: { restarted.contains($0) || spellings[$0] != nil }) {
                guard let index = piece.first, let j = retained[index],
                      piece.enumerated().allSatisfy({ retained[$0.element] == j + $0.offset }) else { return .tidy }
                let first = canonical[piece.startIndex].original.startIndex
                let lower = piece.startIndex == 0 ? term.startIndex : first
                let upper = piece.endIndex == indices.count ? term.endIndex : canonical[piece.endIndex - 1].original.endIndex
                let offset = term.distance(from: lower, to: first)
                guard let start = written.index(answer[j].original.startIndex, offsetBy: -offset, limitedBy: written.startIndex) else { return .tidy }
                var expected = "", cursor = lower
                for k in piece.indices where checked.contains(indices[k]) {
                    let word = canonical[k].original
                    expected += term[cursor..<word.startIndex]
                    expected += answer[j + k - piece.startIndex].original
                    cursor = word.endIndex
                }
                expected += term[cursor..<upper]
                if !written[start...].hasPrefix(expected) {
                    guard !protected.contains(term), expected.first?.isLowercase == true, !expected.contains(where: \.isUppercase),
                          answer[j].startsSentence || spoken[index].startsSentence,
                          written[start...].hasPrefix(expected.prefix(1).uppercased() + expected.dropFirst()) else { return .tidy }
                }
                checked.formUnion(piece)
            }
        }
        // Only the same amount and currency between the same neighbours can
        // account for a missing country name ("six hundred Indian rupees" → ₹600).
        var verifiedCountries = Set<Int>()
        for i in said.indices where i > 0 && i + 1 < said.count {
            guard let symbol = currencyCountries[said[i]], currencies[symbol] == said[i + 1],
                  !spoken[i].startsClause, !spoken[i + 1].startsClause, retained[i] == nil,
                  let right = i + 2 == said.count ? answer.count : retained[i + 2], right > 0,
                  answer[right - 1].numberPrefix == String(symbol), !answer[right - 1].hasPercent else { continue }
            var start = i - 1
            while start > 0, !spoken[start].startsClause {
                let prior = said[start - 1]
                if numberLike(prior) { start -= 1 }
                else if prior == "and", start > 1, numberLike(said[start - 2]) { start -= 2 }
                else { break }
            }
            let phrase = start..<(i + 2)
            guard (start == 0 ? -1 : retained[start - 1]) == right - 2,
                  let amount = openingNumber(Array(said[start..<i])), amount.count == i - start,
                  String(amount.value) == output[right - 1], spoken[start].numberPrefix.isEmpty,
                  !phrase.contains(where: noted.contains), !phrase.contains(where: checked.contains) else { continue }
            for index in phrase { retained[index] = right - 1 }
            expected[i] = nil
            verifiedCountries.insert(i)
            checked.formUnion(phrase)
        }
        var requireMatchingContent = resolved.preserveContent
        let shown = Set(screenText.flatMap { $0.split { !$0.isLetter && !$0.isNumber && $0 != "_" } })
        for i in said.indices where !restarted.contains(i) && !checked.contains(i) {
            let token = spoken[i]
            if retained[i] == nil, token.capitalized, let left = i == 0 ? -1 : retained[i - 1] {
                let end = (i + 1..<spoken.count).first { retained[$0] != nil } ?? spoken.count
                let right = retained[end] ?? answer.count
                if right == left + 1, end - i <= 2, !noted.contains(i),
                   end == spoken.count || !spoken[end].capitalized || spoken[end].startsClause {
                    let lower = left < 0 ? written.startIndex : answer[left].original.endIndex
                    let upper = right == answer.count ? written.endIndex : answer[right].original.startIndex
                    let leading = i == 0 && end < spoken.count && spoken[end].startsClause
                    if SpokenMarks.renderedCommand(said[i..<end], in: written[lower..<upper], leading: leading) {
                        for index in i..<end { expected[index] = nil }
                        checked.formUnion(i..<end)
                        continue
                    }
                }
            }
            if token.capitalized, !token.firstWord, !noted.contains(i), retained[i] == nil,
               numberLike(token.word) || token.word == "a", let amount = openingNumber(Array(said[i...])) {
                guard let left = retained[i - 1], left + 1 < answer.count else { return .tidy }
                var end = i + amount.count
                if end < said.count, currencies.values.contains(said[end]), !spoken[end].startsClause { end += 1 }
                let right = end < said.count && !spoken[end].startsClause ? retained[end] :
                    answer[(left + 2)...].firstIndex(where: \.startsClause) ?? answer.count
                guard let right, right > left + 1, content(spoken[i..<end]) == content(answer[(left + 1)..<right]) else { return .tidy }
                expected[i] = nil
                continue
            }
            if let title = token.title, !noted.contains(i), let j = retained[i], answer[j].title == title {
                expected[i] = output[j]
                continue
            }
            // A screen spelling can join two adjacent names only in the same
            // aligned gap. It cannot supply a missing word or change a letter.
            if !shown.isEmpty, token.capitalized, i + 1 < said.count, spoken[i + 1].isName,
               !TakebackResolver.excludedFromNames.contains(said[i]), !TakebackResolver.excludedFromNames.contains(said[i + 1]),
               retained[i] == nil, retained[i + 1] == nil, !noted.contains(i), !noted.contains(i + 1),
               transcript[token.original.endIndex..<spoken[i + 1].original.startIndex].allSatisfy({ $0 == " " }),
               let left = i == 0 ? -1 : retained[i - 1], left + 1 < answer.count,
               (i + 2 == said.count ? answer.count : retained[i + 2]) == left + 2,
               output[left + 1] == said[i] + said[i + 1], shown.contains(answer[left + 1].original) {
                retained[i] = left + 1
                retained[i + 1] = left + 1
                expected[i] = said[i] + said[i + 1]
                expected[i + 1] = nil
                checked.insert(i + 1)
                continue
            }
            if let spelling = spellings[i] {
                guard let j = retained[i], spelling.lowercased() == output[j],
                      spelling.first?.isUppercase != true || spelling == answer[j].original else { return .tidy }
            } else if token.isInitial {
                guard let j = retained[i], answer[j].isInitial, token.original == answer[j].original else { return .tidy }
            } else if token.isName || (token.capitalized && months.contains(token.word)) {
                if token.word == "may", retained[i] != nil, !isDate(at: i, in: spoken) { continue }
                if let j = retained[i] {
                    if token.original == answer[j].original || numberLike(token.word) ||
                        resolved.retainedCommands.contains(String(token.original)) { continue }
                    if !noted.contains(i), shown.contains(answer[j].original) { continue }
                }
                // Only a one-word gap between aligned neighbours can take a
                // Dictionary spelling. A name elsewhere cannot fill the gap.
                guard token.isName, !terms.isEmpty, !noted.contains(i), retained[i] == nil, let left = retained[i - 1],
                      left + 1 < answer.count, (i + 1 == said.count ? answer.count : retained[i + 1]) == left + 2,
                      SoundAlikeSpelling.dictionarySpelling(of: String(token.original), terms: terms) == String(answer[left + 1].original)
                else { return .tidy }
                retained[i] = left + 1
                expected[i] = output[left + 1]
            }
        }
        // A greeting like “Hi Priya,” can still be a removable field echo.
        // Check missing names above on both passes, but count copies after layout.
        if stage != .beforeLayout {
            let supplied = continuesField && (omitted || stage == .insertion)
            guard preservesNames(spoken, expected: expected, inserted: answer, before: before,
                                 terms: terms + protected + Array(spellings.values) + resolved.retainedCommands,
                                 retained: resolved.retainedNames,
                                 restart: supplied ? opening..<continuation : 0..<0) else { return .tidy }
        }
        for name in resolved.withdrawn {
            if name.contains(where: { output.contains($0) && !said.contains($0) }) { return .tidy }
        }
        if !resolved.withdrawn.isEmpty {
            for i in said.indices where spoken[i].isName {
                if let j = retained[i], j > 0, answer[j].startsSentence, !spoken[i].startsSentence { return .tidy }
            }
            for i in said.indices where said[i] == "and" && retained[i] == nil {
                if let j = retained[i + 1], answer[j].startsSentence { continue }
                // “Three hundred and five” loses “and” in 305. A conjunction between instructions must survive.
                guard !spoken[i].startsClause, i + 1 < spoken.count, !spoken[i + 1].startsClause else { return .tidy }
                requireMatchingContent = true
            }
        }
        if requireMatchingContent {
            if corrected != heard && corrected.contains(where: \.isNewline) {
                // Compare each line so moving a break cannot hide a missing instruction.
                func lines(_ text: String) -> [[String]] {
                    text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { content(tokens(String($0))[...]) }
                }
                var source = ""
                var cursor = omitted ? spoken[continuation].original.startIndex : transcript.startIndex
                for i in verifiedCountries.sorted() {
                    let word = spoken[i].original
                    if word.startIndex < cursor { continue }
                    source += transcript[cursor..<word.startIndex]
                    cursor = word.endIndex
                }
                source += transcript[cursor...]
                guard lines(source).elementsEqual(lines(written), by: matchesContent) else { return .tidy }
            } else {
                let actual = content(answer[...])
                guard matchesContent(content(spoken[...], skipping: verifiedCountries), actual) ||
                    omitted && matchesContent(content(spoken.dropFirst(continuation), skipping: verifiedCountries), actual)
                else { return .tidy }
            }
        }
        guard hasField else { return .keep }
        if said.contains("not"), said.contains(where: calendarWords.contains), !output.contains(where: calendarWords.contains) { return .retry }
        if !requireMatchingContent, distinct.count >= 6 {
            let missing = Set(kept.filter(missingWord).map { said[$0] })
            if missing.count * 2 > distinct.count {
                // A new Latin spelling can account for one missing non-Latin word, never a missing English word.
                let eligible = missing.filter(changesScript).count
                guard eligible > 0 else { return .retry }
                let replacements = Set(output).subtracting(said).filter {
                    $0.range(of: #"\p{Latin}"#, options: .regularExpression) != nil
                }
                if (missing.count - min(eligible, replacements.count)) * 2 > distinct.count { return .retry }
            }
        }
        // A finished sentence, or a line of its own, ends the field.
        let ending = before.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        let trimmed = ending.trimmingCharacters(in: .whitespacesAndNewlines)
        // An opening "So" or "Okay" the writer kept is not the first word.
        let first = output.drop(while: { fillers.contains($0) }).first
        if opening < said.count, ".!?…".contains(trimmed.last ?? " ") || ending.last?.isNewline == true,
           let last = words(trimmed).last, last == said[opening] || spellings[opening]?.lowercased() == last,
           first != (spellings[opening]?.lowercased() ?? said[opening]), !changesScript(said[opening]) {
            if let number = numberWords[said[opening]], first == String(number) { return .keep }
            return .retry
        }
        return .keep
    }

    // Count whole names independently of the alignment. A name may straddle
    // the join, so include the same field on both sides of the comparison.
    private static func preservesNames(_ spoken: [Token], expected: [String?], inserted: [Token], before: String,
                                       terms: [String], retained: [String], restart: Range<Int>, englishList: Bool = false) -> Bool {
        let fieldTokens = tokens(before)
        let field = fieldTokens.map(\.word)
        let wanted = field + expected.indices.compactMap { restart.contains($0) ? nil : expected[$0] }
        let actual = field + inserted.map(\.word)
        // A retained opener is case-sensitive. “Hope” does not protect “hope”.
        for term in Set(retained) {
            let phrase = tokens(term).map(\.original)
            guard !phrase.isEmpty else { continue }
            let source = spoken.indices.filter { !restart.contains($0) }.map { spoken[$0].original }
            let result = inserted.map(\.original)
            let count = source.indices.filter { source[$0...].starts(with: phrase) }.count
            if result.indices.filter({ result[$0...].starts(with: phrase) }).count != count { return false }
        }
        if actual == wanted { return true }
        var names = Set(terms.map { tokens($0).map(\.word) })
        for token in inserted where token.isName && token.original.dropFirst().first?.isLowercase == true {
            names.insert([token.word])
        }
        if let first = spoken.first, first.capitalized, fieldTokens.contains(where: { $0.isName && $0.word == first.word }) {
            names.insert([first.word])
        }
        if fieldTokens.indices.contains(where: { fieldTokens[$0].original == "May" && !isDate(at: $0, in: fieldTokens) })
            || spoken.indices.contains(where: { spoken[$0].startsClause && spoken[$0].original == "May" && !isDate(at: $0, in: spoken) }) {
            names.insert(["may"])
        }
        var run: [String] = []
        for i in spoken.indices {
            // Lists drop “And then” and “Finally,”. Explicit Dictionary terms still count above.
            let listLead = englishList && spoken[i].startsSentence && Tidy.connectives.contains(spoken[i].word)
            let name = spoken[i].isName && !listLead
            if spoken[i].startsClause || !name {
                if run.count > 1 { names.insert(run) }
                run.removeAll()
            }
            if name, let word = expected[i] {
                if !spoken[i].isInitial { names.insert([word]) }
                run.append(word)
            }
        }
        if run.count > 1 { names.insert(run) }
        names.remove([])
        let byFirst = Dictionary(grouping: names, by: { $0[0] })
        func counts(_ words: [String]) -> [[String]: Int] {
            var result: [[String]: Int] = [:]
            for i in words.indices {
                for name in byFirst[words[i]] ?? [] where words[i...].starts(with: name) {
                    result[name, default: 0] += 1
                }
            }
            return result
        }
        return counts(wanted) == counts(actual)
    }

    static func tidyInsertion(before: String, resolved: TakebackResolver.ResolvedTranscript, style: TidyStyle,
                              language: String?, terms: [String], protected: [String], rules: [ReplacementEngine.Rule],
                              asSpoken: Bool = false) -> (text: String, start: LineStart) {
        func corrected(_ text: String) -> String {
            let replaced = ReplacementEngine.apply(rules, to: text, protected: protected)
            let ranges = ReplacementEngine.protectedRanges(protected, in: replaced) + PromptV1.spelledWords(replaced).map(\.span)
            return SoundAlikeSpelling.apply(terms, to: replaced, language: language ?? "en", protected: ranges)
        }
        let cleaned = Tidy.spoken(resolved.text, style: style, language: language)
        let correctedText = corrected(cleaned)
        let styled = Tidy.styled(correctedText, style: style, language: language)
        if asSpoken { return (styled, .sameLine) }
        let baseline = style == .asSpoken ? resolved.text : Tidy.applyingMarks(resolved.text, language: language)
        let raw = cleaned == baseline ? correctedText : corrected(baseline)
        let spoken = tokens(raw), said = spoken.map(\.word)
        let start = said.prefix(while: fillers.contains).count
        let end = start + restartFragment(before: before, said: said).count
        let candidate = droppingRestart(styled, before: before, transcript: raw) ?? styled
        let safe = droppingRestart(raw, before: before, transcript: raw)
        let valid = preservesNames(spoken, expected: said, inserted: tokens(candidate), before: before,
                                   terms: terms + protected + resolved.retainedCommands,
                                   retained: style == .messages ? resolved.retainedNames : resolved.retainedTerms,
                                   restart: safe == nil ? 0..<0 : start..<end,
                                   englishList: style == .lists && Tidy.isEnglish(language))
        let paragraph = safe != nil && FieldLayout.isGreeting(before)
        return (valid ? candidate : safe ?? raw, paragraph ? .newParagraph : .sameLine)
    }

    private static let currencies: [Character: String] = ["$": "dollars", "£": "pounds", "€": "euros", "₹": "rupees", "¥": "yen"]
    private static let currencyCountries: [String: Character] = [
        "indian": "₹", "japanese": "¥", "british": "£", "american": "$", "us": "$"
    ]

    private static let measurementUnits = [
        "mg": "milligram", "g": "gram", "kg": "kilogram", "mm": "millimeter", "cm": "centimeter",
        "m": "meter", "km": "kilometer", "ml": "milliliter", "mL": "milliliter", "L": "liter", "l": "liter"
    ]

    private static func matchesContent(_ spoken: [String], _ written: [String]) -> Bool {
        guard spoken.count == written.count else { return false }
        var i = 0
        while i < spoken.count {
            if spoken[i] == written[i] {
                i += 1
                continue
            }
            // “This tests fails” → “these tests fail”. Never strip an s from an arbitrary word.
            guard i + 2 < spoken.count,
                  (spoken[i] == "this" && written[i] == "these") || (spoken[i] == "that" && written[i] == "those"),
                  spoken[i + 1] == written[i + 1], spoken[i + 1].hasSuffix("s"), !spoken[i + 1].hasSuffix("ss") else { return false }
            let verb = written[i + 2]
            let ending = ["s", "sh", "ch", "x", "z"].contains(where: verb.hasSuffix) ? "es" : "s"
            guard verb.allSatisfy(\.isLetter), spoken[i + 2] == verb + ending else { return false }
            i += 3
        }
        return true
    }

    private static func content(_ tokens: ArraySlice<Token>, skipping verifiedCountries: Set<Int> = []) -> [String] {
        func measurement(_ token: Token) -> (digits: String, unit: String)? {
            let digits = token.original.prefix(while: \.isNumber)
            guard !digits.isEmpty, let unit = measurementUnits[String(token.original[digits.endIndex...])] else { return nil }
            return (String(digits), unit)
        }
        var words: [String] = []
        var rest = tokens
        while let token = rest.popFirst() {
            let index = rest.startIndex - 1
            if verifiedCountries.contains(index) { continue }
            let prefix = token.numberPrefix
            if let sign = prefix.first(where: { "-−+".contains($0) }) {
                words.append(sign == "+" ? "plus" : "minus")
            }
            // “Nine pounds fifty” ends with a two-digit amount in minor units.
            if ["pounds", "dollars", "euros", "rupees"].contains(token.word), !token.startsClause,
               let previous = words.last, numberLike(previous),
               let minor = openingNumber(rest.prefix(3).map(\.word)), (10...99).contains(minor.value),
               rest.prefix(minor.count).allSatisfy({ !$0.startsClause && $0.numberPrefix.isEmpty && !$0.hasPercent }),
               rest.dropFirst(minor.count).first?.startsClause != false {
                words.append(".\(minor.value)")
                rest = rest.dropFirst(minor.count)
            }
            var word = token.title ?? token.word
            if let previous = words.last, numberLike(previous) || previous.hasPrefix(".") {
                var singular = token.word.hasSuffix("s") ? String(token.word.dropLast()) : token.word
                if singular.hasSuffix("tre") { singular = String(singular.dropLast(2)) + "er" }
                if let unit = measurementUnits[String(token.original)], index > tokens.startIndex,
                   token.original.base[tokens[index - 1].original.endIndex..<token.original.startIndex] == " " {
                    word = unit
                } else if measurementUnits.values.contains(singular) {
                    word = singular
                }
            }
            var measure = measurement(token)
            words.append(measure?.digits ?? word)
            // Keep the fraction out of integer normalization: 1.02 and 1.2 differ.
            var last = token
            if let next = rest.first, token.word.allSatisfy(\.isNumber), next.original.first?.isNumber == true,
               token.original.base[token.original.endIndex..<next.original.startIndex] == "." {
                measure = measurement(next)
                if measure != nil || next.original.allSatisfy(\.isNumber) {
                    words.append("." + (measure?.digits ?? next.word))
                    last = rest.removeFirst()
                }
            } else if let next = rest.first, next.word == "point", !next.startsClause, numberLike(token.word) {
                var fraction = ""
                for digit in rest.dropFirst() {
                    guard !digit.startsClause, !ordinals.contains(digit.word),
                          let value = numberWords[digit.word], value < 10 else { break }
                    fraction += String(value)
                }
                if !fraction.isEmpty {
                    words.append("." + fraction)
                    rest = rest.dropFirst(1 + fraction.count)
                }
            }
            if let measure { words.append(measure.unit) }
            if let symbol = token.currencySymbol, let currency = currencies[symbol] { words.append(currency) }
            if last.original.base[last.original.endIndex...].first == "%" { words.append("percent") }
        }
        var normalized = withDigits(words[...])
        for i in normalized.indices.reversed() where normalized[i] == "oh" {
            guard i > 0, i + 2 < normalized.count, let hour = Int(normalized[i - 1]), (1...12).contains(hour),
                  normalized[i + 1].count == 1, normalized[i + 1].first?.isNumber == true,
                  ["am", "pm"].contains(normalized[i + 2]) else { continue }
            normalized.remove(at: i)
        }
        for i in normalized.indices {
            switch normalized[i] {
            case "are": normalized[i] = "is"
            case "were": normalized[i] = "was"
            case "have": normalized[i] = "has"
            case "do": normalized[i] = "does"
            default:
                if i > 0, months.contains(normalized[i - 1]), let day = dayOfMonth(normalized[i]) {
                    normalized[i] = String(day)
                }
            }
        }
        return normalized
    }

    static func dayOfMonth(_ word: String) -> Int? {
        let digits = word.hasPrefix("ordinal") ? word.dropFirst("ordinal".count) : word[...]
        guard let day = Int(digits), (1...31).contains(day) else { return nil }
        return day
    }

    private static func isDate(at index: Int, in tokens: [Token]) -> Bool {
        func dayOrYear(_ word: String?) -> Bool {
            guard let word else { return false }
            return dayOfMonth(word) != nil || (1000...9999).contains(Int(word) ?? 0)
        }
        let before = tokens[..<index].suffix(from: tokens[..<index].lastIndex(where: \.startsClause) ?? 0)
        let after = tokens[(index + 1)...].prefix { !$0.startsClause }
        return !tokens[index].startsClause && dayOrYear(withDigits(before.map(\.word)[...]).last)
            || dayOrYear(withDigits(after.map(\.word)[...]).first)
    }

    static let months: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"
    ]
    static let calendarWords = months.union([
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "today", "tomorrow", "yesterday", "tonight", "morning", "afternoon", "evening", "noon", "midnight", "am", "pm"
    ])
    enum Period { case initial, title, abbreviation }
    private static let dottedPairs: Set<String> = ["am", "pm", "eg", "ie", "us", "uk"]
    private static let labels: Set<String> = ["plan", "option", "part", "section", "appendix", "grade", "series"]

    private static func period(after original: Substring, previous: Token?) -> Period? {
        let tail = original.base[original.endIndex...]
        guard tail.first == "." else { return nil }
        let word = original.lowercased()
        if honorifics.contains(word) { return .title }
        if word == "st" || abbreviations.contains(word) { return .abbreviation }
        guard original.count == 1 else { return nil }
        let following = tail.dropFirst()
        if let letter = following.first, following.dropFirst().first == ".",
           dottedPairs.contains(word + letter.lowercased()) { return .abbreviation }
        if let previous, previous.original.count == 1,
           original.base[previous.original.endIndex..<original.startIndex] == ".",
           dottedPairs.contains(previous.word + word) { return .abbreviation }
        guard original.first?.isUppercase == true, !labels.contains(previous?.word ?? "") else { return nil }
        let next = following.drop { $0.isWhitespace && !$0.isNewline }
        guard next.first?.isUppercase == true, let second = next.dropFirst().first,
              second == "." || second.isLowercase else { return nil }
        return .initial
    }

    struct Token {
        let original: Substring
        let word: String
        let startsClause: Bool
        let startsSentence: Bool
        let firstWord: Bool
        let period: Period?
        let precedingPeriod: Period?
        var followsInitial: Bool { precedingPeriod == .initial }
        var isInitial: Bool { period == .initial }
        var title: String? { honorifics.contains(word) && (capitalized || period == .title) ? word : spokenTitles[word] }
        var capitalized: Bool { original.first?.isUppercase == true }
        var isName: Bool {
            if original.count == 1 { return isInitial }
            return capitalized && !firstWord && word != "not" && !calendarWords.contains(word) && !fillers.contains(word)
        }
        var currencySymbol: Character? { numberPrefix.first { currencies[$0] != nil } }
        var hasPercent: Bool { original.last?.isNumber == true && original.base[original.endIndex...].first == "%" }

        var numberPrefix: Substring {
            let before = original.base[..<original.startIndex]
            guard original.first?.isNumber == true else { return before.suffix(0) }
            let currency = before.last.flatMap { currencies[$0] } == nil ? 0 : 1
            let rest = before.dropLast(currency)
            if let sign = rest.last, "-−+".contains(sign), rest.dropLast().last?.isLetter != true {
                if currency == 0, let symbol = rest.dropLast().last, currencies[symbol] != nil { return before.suffix(2) }
                return before.suffix(currency + 1)
            }
            return before.suffix(currency)
        }
    }

    /// Words without hesitations (um, uh), keeping grouped digits together, each marked
    /// when it opens a clause (after a comma, spaced dash, cut-off mark ("Priya- "), sentence end or
    /// line break, or after a hesitation that did), when it opens a sentence, and when it is
    /// capitalized. A period or colon counts only before a space, a closing
    /// quote or bracket, or the end,
    /// and not after a title, so "1.2", "3:30", "Fly.io" and "Dr. Patel" stay
    /// in their clause.
    static func tokens(_ text: String) -> [Token] {
        var out: [Token] = [], start = text.startIndex, clause = true, sentence = true
        var groupedEnd = text.startIndex
        func flush(_ end: String.Index) -> Period? {
            let original = text[start..<end]
            let word = original.contains(",") ? original.replacingOccurrences(of: ",", with: "") : original.lowercased()
            guard !word.isEmpty, !hesitations.contains(word) else { return nil }
            let mark = period(after: original, previous: out.last)
            out.append(Token(original: original, word: word, startsClause: clause, startsSentence: sentence,
                             firstWord: out.isEmpty, period: mark, precedingPeriod: clause ? nil : out.last?.period))
            clause = false
            sentence = false
            return mark
        }
        for i in text.indices {
            let c = text[i]
            if c.isLetter || c.isNumber { continue }
            if c == ",", i > start, text[text.index(before: i)].isNumber {
                if i < groupedEnd { continue }
                if let number = text.range(of: #"\d{1,3}(?:,\d{2,3})*,\d{3}\b"#, options: [.regularExpression, .anchored], range: start..<text.endIndex),
                   i < number.upperBound {
                    groupedEnd = number.upperBound
                    continue
                }
            }
            let mark = flush(i)
            start = text.index(after: i)
            let spaced = start == text.endIndex || text[start].isWhitespace || "\"'”’)]".contains(text[start])
            if ".:".contains(c), !spaced || mark != nil { continue }
            // A spaced dash, a double hyphen, or STT-3.7's cut-off mark after a
            // word ("Priya- I mean Aaron"), which is a pause.
            let dash = "–-".contains(c) && spaced && (i == text.startIndex || text[text.index(before: i)].isWhitespace || text[text.index(before: i)].isLetter)
                || c == "-" && start < text.endIndex && text[start] == "-"
            if ",.;:!?—…".contains(c) || dash || c.isNewline { clause = true }
            if ".!?…".contains(c) || c.isNewline { sentence = true }
        }
        _ = flush(text.endIndex)
        return out
    }

    static func withDigits(_ words: ArraySlice<String>) -> [String] {
        var rest = words, result: [String] = []
        while let word = rest.first {
            if let ten = tens[word], let next = rest.dropFirst().first, ordinals.contains(next),
               let unit = numberWords[next], unit < 10 {
                result.append("ordinal\(ten + unit)")
                rest = rest.dropFirst(2)
            } else if let ordinal = dayOrdinals[word] ?? (ordinals.contains(word) ? numberWords[word] : nil) {
                result.append("ordinal\(ordinal)")
                rest = rest.dropFirst()
            } else if ["st", "nd", "rd", "th"].contains(word.suffix(2)), let ordinal = Int(word.dropLast(2)) {
                result.append("ordinal\(ordinal)")
                rest = rest.dropFirst()
            } else if word == "a" || word == "p", rest.dropFirst().first == "m",
                      let previous = result.last, Int(previous) != nil {
                result.append(word + "m")
                rest = rest.dropFirst(2)
            } else if word == "a" || numberLike(word), let number = openingNumber(Array(rest)) {
                result.append(String(number.value))
                rest = rest.dropFirst(number.count)
            } else if let single = numberWords[word] ?? tens[word] {
                result.append(String(single))
                rest = rest.dropFirst()
            } else {
                result.append(word)
                rest = rest.dropFirst()
            }
        }
        return result
    }

    private static func contains(_ haystack: [String], _ needle: [String]) -> Bool {
        guard needle.count <= haystack.count else { return false }
        return (0...(haystack.count - needle.count)).contains { haystack[$0..<($0 + needle.count)].elementsEqual(needle) }
    }

    private static let retractions = [
        ["strike", "that"], ["on", "second", "thought"], ["wait", "no"], ["no", "wait"], ["never", "mind"],
        ["delete", "that"], ["forget", "that"], ["start", "over"], ["changed", "my", "mind"], ["i", "changed", "my", "mind"]
    ]

    private static func keptBothInstructions(_ spoken: [Token], words: [String], output: [String]) -> Bool {
        func opensCue(_ i: Int) -> Bool { spoken[i].startsClause || spoken[i].precedingPeriod == .abbreviation }
        for i in spoken.indices.dropFirst() where opensCue(i) {
            guard let cue = retractions.first(where: { words[i...].starts(with: $0) }) else { continue }
            let next = i + cue.count
            guard next < words.count, spoken[next].startsClause else { continue }
            let start = spoken[..<i].lastIndex(where: \.startsClause) ?? 0
            for word in words[start..<i] where !fillers.contains(word) && !TakebackResolver.excludedFromNames.contains(word) {
                if output.contains(word), !words[next...].contains(word) { return true }
            }
        }
        guard words.count >= output.count else { return false }
        let gap = words.count - output.count
        if gap == 0 {
            return words == output && spoken.indices.dropFirst().contains { i in
                opensCue(i) && (words[i...].starts(with: ["scratch", "that"]) ||
                    words[i] == "wait" && i + 1 < words.count && spoken[i + 1].startsClause &&
                    !spoken[i + 1].startsSentence && words[..<i].contains(words[i + 1]))
            }
        }
        // Match the suffix first: in “I mean, I asked” the second I survives.
        let end = words.count - zip(words.reversed(), output.reversed()).prefix(while: ==).count
        let start = end - gap
        guard start > 0, end < words.count, opensCue(start),
              words[..<start].elementsEqual(output[..<start]) else { return false }
        let cue = words[start..<end].drop(while: { ["actually", "ok", "no"].contains($0) })
        switch Array(cue) {
        case ["scratch", "that"], ["wait"], ["sorry", "never", "mind"], ["never", "mind"], ["i", "changed", "my", "mind"]: return true
        case ["sorry"], ["i", "mean"]:
            let left = spoken[..<start].suffix(from: spoken[..<start].lastIndex(where: \.startsClause) ?? 0)
            let right = spoken[end...].prefix(upTo: spoken[(end + 1)...].firstIndex(where: \.startsClause) ?? words.count)
            if left.contains(where: \.isName), right.contains(where: \.isName) { return true }
            if calendarWords.contains(words[start - 1]), left.contains(where: { $0.word == words[end] }),
               right.contains(where: { calendarWords.contains($0.word) }) { return true }
            guard right.count >= 2 else { return false }
            let first = spoken[end].original
            let separator = first.base[first.endIndex..<spoken[end + 1].original.startIndex]
            return separator.contains(where: \.isWhitespace) && contains(left.map(\.word), right.prefix(2).map(\.word))
        default: return false
        }
    }

    /// The field's unfinished sentence when the transcript opens with it again, else none.
    /// A greeting the field ends with ("Hi Priya,") counts too: said again,
    /// it is a restart, and the written text rightly leaves it out.
    private static func restartFragment(before: String, said: [String]) -> [String] {
        let boundary = FieldLayout.isGreeting(before) ? CharacterSet.whitespacesAndNewlines : .whitespaces
        let field = before.trimmingCharacters(in: boundary.union(CharacterSet(charactersIn: ",")))
        guard let last = field.last, last.isLetter || last.isNumber else { return [] }
        let fragment = tokens(lastFragment(of: field)).map(\.word)
        return said.drop(while: fillers.contains).starts(with: fragment) ? fragment : []
    }

    /// A restart: the field stops mid-sentence ("Can you send me") and the
    /// transcript opens with that unfinished sentence again, so its words
    /// are in the field already. A written text that starts with them, or
    /// with their last two or more, goes on after them instead. nil when it
    /// isn't a restart. MEASURED 2026-12-01 (Fable 5.2 review of #226):
    /// the writer doubled such a restart in 7 to 11 of 14 to 16 calls.
    static func droppingRestart(_ text: String, before: String, transcript: String) -> String? {
        let fragment = restartFragment(before: before, said: tokens(transcript).map(\.word))
        let greeting = FieldLayout.isGreeting(before)
        let text = greeting ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
        guard (1...12).contains(fragment.count), greeting || FieldLayout.expectedStart(before: before, text: text) != .newParagraph else { return nil }
        // A written text that opens with a sentence end (". No problem.") joins a finished thought.
        guard let first = text.first(where: { !$0.isWhitespace }), first.isLetter || first.isNumber else { return nil }
        // An opening "So" or "Okay" the writer kept goes too: the text goes on mid-sentence.
        // "So" may also be said in the fragment ("I said so we").
        let parts = tokens(text), written = parts.map(\.word), lead = written.prefix { fillers.contains($0) }.count
        for skip in 0...lead {
            for count in stride(from: fragment.count, through: 1, by: -1)
                where (count == fragment.count || count > 1) && written.dropFirst(skip).starts(with: fragment.suffix(count)) {
                let index = parts[skip + count - 1].original.endIndex
                // Never inside a word: "that" before "that's", "user" before "user-facing".
                if index < text.endIndex, "'’-:".contains(text[index]) { return nil }
                let comma = before.trimmingCharacters(in: .whitespacesAndNewlines).last == ","
                let rest = text[index...].drop { $0.isWhitespace || comma && $0 == "," }
                guard !rest.isEmpty else { return nil }
                return greeting ? SurroundingText.capitalizingFirstWord(String(rest)) : String(rest)
            }
        }
        return nil
    }

    /// The written text without the end of the field written again before
    /// what was said: one sentence or several, however the writer cased,
    /// punctuated or broke them, and as far back as it reads the field.
    /// The 80-character check in `droppingEcho` misses a longer line, and
    /// its earlier-line check skips the line the cursor is on. Four words
    /// or more, dropped only when the speaker did not say them again
    /// (`saidAgain`): anything partly said is left whole, since a cut
    /// through it could lose words the speaker said. Kept, too, when
    /// nothing else is written; nil when there is no such echo. Seen
    /// 2026-12-08 (cyron): after a 130-character line of questions, the
    /// writer wrote that line again before the one new sentence, and both
    /// went in.
    private static func droppingFieldText(_ text: String, before: String, transcript: String,
                                          start: LineStart) -> String? {
        let field = words(before), written = words(text)
        for count in stride(from: min(field.count, written.count - 1), through: 4, by: -1)
            where written.prefix(count).elementsEqual(field.suffix(count)) {
            guard !saidAgain(Array(field.suffix(count)), of: before, in: transcript, after: String(text[end(ofWords: count, in: text)...]))
            else { return nil }
            var rest = text[end(ofWords: count, in: text)...]
            // Never inside a word: "vendor" before "vendor's", "user" before "user_id", "Fly" before "Fly.io".
            // The field's own closing quote ("'all done'") is not part of a word.
            if let next = rest.first, "'’-_:./".contains(next),
               rest.dropFirst().first.map({ $0.isLetter || $0.isNumber }) == true,
               !"'’".contains(next) || !(before.reversed().drop(while: \.isWhitespace).first.map({ sameQuote($0, next) }) ?? false) { return nil }
            // On the cursor's line, the field's marks after its last word ("25%",
            // "“Friday”", "right?", "vendredi ! »") are in the field already: the
            // writer's marks that stand for them go, and a joining mark it added
            // (". Next sentence") stays. After a line break, or on a new line,
            // the writer's marks all go: they only join a line.
            let tail = before.reversed().prefix { !$0.isLetter && !$0.isNumber }
            let fieldMarks = Array(tail.reversed().prefix { !$0.isNewline }.filter { !$0.isWhitespace })
            rest = droppingMarks(rest, matching: fieldMarks, afterBreak: start != .sameLine || tail.contains(where: \.isNewline))
            rest = rest.drop(while: \.isWhitespace)
            return rest.isEmpty ? nil : String(rest)
        }
        return nil
    }

    /// `text` without the marks at its start that stand for `fieldMarks`,
    /// in order, or without all of them `afterBreak`. The writer's marks are
    /// those right after the echo's last word, then any that stand alone
    /// after a space ("! »", "25 %") and are closing or sentence marks or
    /// ones the field has after its last word; a mark that opens the next
    /// word (an opening quote) or a line ("- ", "• ", "« ") is the
    /// dictation's. A writer's mark stands for a field mark of the same
    /// kind: a closing quote or bracket, a sentence end, or the same symbol
    /// ("%"). A field mark the writer left out is skipped, so "Friday."
    /// after the field's “Friday” keeps its joining period.
    private static func droppingMarks(_ text: Substring, matching fieldMarks: [Character], afterBreak: Bool) -> Substring {
        let isMark = { (c: Character) in !c.isWhitespace && !c.isLetter && !c.isNumber }
        let closers = ")]}\"'’”»", ends = ".!?…,;:"
        let closing = { (c: Character) in closers.contains(c) || ends.contains(c) || fieldMarks.contains(c) }
        var written: [(mark: Character, end: Substring.Index)] = [], index = text.startIndex
        // An opening mark ("(Passport)") is the dictation's, not the echo's.
        while index < text.endIndex, isMark(text[index]), !"([{“‘«¿¡".contains(text[index]),
              // A straight quote on the next word ("Passport") opens it, unless
              // it stands for a field quote not yet matched ("all done").
              !("\"'".contains(text[index]) && text[text.index(after: index)...].first.map { $0.isLetter || $0.isNumber } == true
                && fieldMarks.filter { sameQuote($0, text[index]) }.count <= written.filter { sameQuote($0.mark, text[index]) }.count) {
            let mark = text[index]
            index = text.index(after: index)
            written.append((mark, index))
        }
        while true {
            let run = text[index...].drop { $0 == " " || $0 == "\u{00A0}" || $0 == "\u{202F}" }.prefix(while: closing)
            guard !run.isEmpty, text[run.endIndex...].first.map(\.isWhitespace) ?? true else { break }
            for i in run.indices { written.append((run[i], run.index(after: i))) }
            index = run.endIndex
        }
        if afterBreak { return text[(written.last?.end ?? text.startIndex)...] }
        let sentenceEnds = ".!?…"
        var taken = 0, cut = text.startIndex
        for mark in fieldMarks where taken < written.count {
            let other = written[taken].mark
            guard mark == other || closers.contains(mark) && closers.contains(other) || sentenceEnds.contains(mark) && sentenceEnds.contains(other)
            else { continue }
            cut = written[taken].end
            taken += 1
        }
        return text[cut...]
    }

    /// Whether the speaker said the field's `echo` again, so the field text
    /// written at the start of the answer is theirs and stays. Hesitations
    /// don't count (`spokenWords`). Said again: the transcript, after any
    /// fillers, opens with the echo's last word or words ("No approval
    /// today." after "...there is no approval."), unless the answer already
    /// has them right after the echo; or the transcript has the whole echo of
    /// two words or more (`said`, which allows for words the writer adds,
    /// such as "the" and "is", and numbers it writes in digits); or, for four
    /// words or more, one of the field's sentences in it (`said`), three of
    /// its words in a row (two, such as "it is", are shared by chance too
    /// often), or three to six of its words said as a phrase (`saidInOrder`).
    /// `echo` is the end of `field`.
    private static func saidAgain(_ echo: [String], of field: String, in transcript: String, after: String) -> Bool {
        let heard = spokenWords(transcript), opening = heard.drop { fillers.contains($0) }
        let afterOpening = spokenWords(after).drop { fillers.contains($0) }
        if (1..<(min(echo.count, opening.count) + 1)).contains(where: { k in
            let overlap = opening.prefix(k)
            return echo.suffix(k).elementsEqual(overlap)
                && (!afterOpening.starts(with: overlap) || opening.dropFirst(k).drop { fillers.contains($0) }.starts(with: overlap))
        }) { return true }
        // The field's last number said to open the dictation, read whole ("Five",
        // "Thirty", "twenty five"; not "twenty" of "twenty five" after "room 20.").
        // Not when the answer already has that number right after the copy ("5. Five needs…"),
        // unless the speaker said it twice ("Five. Five needs…").
        if let last = echo.last, let number = Int(last) {
            let openings = Array(sentences(in: transcript).lazy.map { Array(spokenWords(String($0)).drop { fillers.contains($0) }) }
                .filter { !$0.isEmpty }.prefix(2))
            if let first = openings.first, openingNumber(first)?.value == number,
               afterOpening.first != last && openingNumber(openingSentence(after))?.value != number
                || openings.count >= 2 && openingNumber(openings[1])?.value == number { return true }
        }
        guard echo.count >= 2 else { return false }
        if said(echo, in: transcript) { return true }
        guard echo.count >= 4 else { return false }
        if (0...(echo.count - 3)).contains(where: { contains(heard, Array(echo[$0..<($0 + 3)])) }) { return true }
        var covered = 0
        for sentence in sentences(in: field).reversed() {
            let line = words(String(sentence))
            guard covered + line.count <= echo.count else { break }
            covered += line.count
            if !line.isEmpty, said(line, in: transcript) { return true }
        }
        // The end of a field sentence said again to open a sentence, with a number
        // in words ("it costs fifty dollars" for "it costs $50"), when it has a
        // number or four words or more.
        if (1...(echo.count - 3)).contains(where: { start in
            let end = Array(echo[start...])
            return (end.count >= 4 || end.contains { $0.contains(where: \.isNumber) }) && opensASentence(end, in: transcript)
        }) { return true }
        // Part of a field sentence said with words left out ("invoice due tomorrow"),
        // in its order or another: any three to six words of it with two longer
        // words ("is for this" in "Thanks for this" is chance).
        return (0...(echo.count - 3)).contains { start in
            (3...min(6, echo.count - start)).contains { length in
                let span = Array(echo[start..<(start + length)])
                return saidInOrder(span, in: transcript)
                    || span.filter({ $0.count >= 4 }).count >= 2 && saidInAnyOrder(span, in: transcript)
            }
        }
    }

    /// Whether one sentence of the transcript has the longer words of `span`
    /// (four letters or more, at least two) in its order and close together,
    /// as a phrase said with the small words left out ("invoice due
    /// tomorrow" for "the invoice is due tomorrow"). Not in another order
    /// or far apart: "should ... they" in "They said we should" is not "should
    /// ask if they", and "it is still a" alone is too common to count.
    private static func saidInOrder(_ span: [String], in transcript: String) -> Bool {
        let at = span.indices.filter { span[$0].count >= 4 }
        guard at.count >= 2, let first = at.first, let last = at.last else { return false }
        let long = at.map { span[$0] }, window = last - first + 3
        return sentences(in: transcript).contains { sentence in
            let heard = spokenWords(String(sentence))
            return heard.indices.contains { i in
                heard[i] == long[0] && found(long, in: heard[i..<min(i + window, heard.count)]) == long.count
            }
        }
    }

    /// Where the first `count` words of `text` end, as `words` splits them.
    private static func end(ofWords count: Int, in text: String) -> String.Index {
        var seen = 0, index = text.startIndex
        while index < text.endIndex, seen < count {
            guard text[index].isLetter || text[index].isNumber else { index = text.index(after: index); continue }
            while index < text.endIndex, text[index].isLetter || text[index].isNumber { index = text.index(after: index) }
            seen += 1
        }
        return index
    }

    /// The text after the field's last sentence end, line break, colon or
    /// semicolon. A mark counts only before a space or the end, and a period
    /// after a title ("Dr. Patel") doesn't, so "1.2", "3:30" and "Fly.io" stay whole.
    private static func lastFragment(of field: String) -> String {
        var index = field.endIndex
        while index > field.startIndex {
            let mark = field.index(before: index)
            defer { index = mark }
            let c = field[mark]
            if c.isNewline { return String(field[index...]) }
            guard ".!?…:;".contains(c), index == field.endIndex || field[index].isWhitespace else { continue }
            if c == ".", let title = field[..<mark].split(whereSeparator: \.isWhitespace).last,
               titles.contains(title.drop { !$0.isLetter && !$0.isNumber }.lowercased()) { continue }
            return String(field[index...])
        }
        return field
    }

    private static let spokenTitles = ["doctor": "dr", "mister": "mr", "missus": "mrs", "professor": "prof"]
    static let honorifics = Set(spokenTitles.values).union(["ms", "mx"])
    private static let titles = honorifics.union(["st"])
    /// Abbreviations whose period ends a sentence only before a capital.
    private static let abbreviations: Set<String> = ["jr", "sr", "inc", "ltd", "co", "corp", "etc", "vs"]

    private static let fillers: Set<String> = hesitations.union(["so", "okay", "ok"])
    /// The hesitations `PromptV1.rules` deletes, read the same way in the
    /// transcript and the answer. Not "mm", which is also millimetres ("5 mm").
    private static let hesitations: Set<String> = ["um", "uh", "uhm", "erm", "er", "ah", "eh", "hmm"]

    /// The words of the text's first sentence that has a spoken word, after
    /// its fillers: a copy's own ". " before "Five." doesn't hide it.
    private static func openingSentence(_ text: String) -> [String] {
        sentences(in: text).lazy.map { Array(spokenWords(String($0)).drop { fillers.contains($0) }) }.first { !$0.isEmpty } ?? []
    }

    /// The words open the transcript, after any fillers ("so um hi Priya").
    /// A number also counts when the transcript opens with that number
    /// spoken ("three" written "3.", "one hundred" written "100."); "okay,
    /// one more thing" after "[1] " does not.
    private static func spoken(_ repeated: [String], in transcript: String) -> Bool {
        guard !repeated.isEmpty else { return false }
        let first = sentences(in: transcript).lazy.map { words(String($0)) }.first { !$0.isEmpty } ?? []
        let heard = spokenWords(transcript).prefix(repeated.count + 4)
        if heard.indices.contains(where: { heard[$0...].starts(with: repeated) }) { return true }
        // After a filler the number counts only as a sentence of its own
        // ("Okay, one hundred."), not as the start of one ("okay, one more thing").
        let afterFiller = transcript.firstMatch(of: #/^\W*(?:(?:um|uh|uhm|erm|er|ah|eh|hmm|so|okay|ok)\W+)+([^.,:;!?]+)[.,:;!?]/#.ignoresCase())
            .map { words(String($0.1)) }.flatMap { said in openingNumber(said).flatMap { $0.count == said.count ? $0.value : nil } }
        // A number of several parts ("10:30", "10:30 a.m.", "$9.50") when the
        // dictation opens with a number, its value not compared: a time is said
        // too many ways ("ten thirty", "half past ten", "ten oh five").
        let parts = repeated.prefix { Int($0) != nil }
        if parts.count >= 2, repeated.dropFirst(parts.count).allSatisfy(["a", "p", "m", "am", "pm"].contains),
           let opening = openingSentence(transcript).first,
           saysANumber(opening, then: openingSentence(transcript).dropFirst().first ?? "") { return true }
        guard let said = openingNumber(first)?.value ?? afterFiller else { return false }
        // Only a number alone, whole or in parts ("3", "$125.50", "10:30"): a
        // label's number ("Option 1") is not said by another phrase's number.
        return repeated.allSatisfy { Int($0) != nil } && Int(repeated[0]) == said
    }

    /// Whether the speaker said `line`. A line that is dropped loses what
    /// the speaker said, and one kept only repeats a line of the field, so
    /// a line counts as said unless the transcript plainly does not have
    /// it. It was said when its words open the transcript (`spoken`) or one
    /// of its sentences (`opensASentence`); when the transcript has its
    /// longer words, in any order, all but one, when it has four or more;
    /// or, when it has two or three, when one sentence has them in order and
    /// close together (`saidInOrder`); or when one sentence has every word of
    /// it but the small words the writer adds, short ones too, in any order
    /// (`saidWholeInAnyOrder`: "Call you if I can" doesn't say "Call me if
    /// you can"). The writer adds the small words speech
    /// leaves out ("Invoice due Friday" is "The invoice is due Friday."),
    /// puts a long sentence in written order, and joins two sentences into
    /// one or one line. A number the line has in digits may be heard as
    /// many words ("$125.50" as "one hundred twenty five dollars and fifty
    /// cents"), so it is not looked for when the transcript says one
    /// (`withoutDigits`).
    private static func said(_ line: [String], in transcript: String) -> Bool {
        if spoken(line, in: transcript) { return true }
        let kept = withoutDigits(line, in: transcript).words
        let long = kept.filter { $0.count >= 4 }
        if long.count >= 4 {
            let heard = Set(words(transcript))
            if long.filter({ !heard.contains($0) }).count <= 1 { return true }
        } else if long.count >= 2, saidInOrder(kept, in: transcript) {
            return true
        }
        return saidWholeInAnyOrder(kept, in: transcript)
            || opensASentence(line, in: transcript) || saidWithNumber(line, in: transcript)
    }

    /// Whether a sentence of the transcript says `line`, which has one number
    /// ("$50", "5th", "5mg"), with a number said in its place: "Pay fifty
    /// dollars." says "Pay $50.", and "Five minutes." says "5 minutes.". The
    /// number's value isn't compared. Speech reads numbers too many ways
    /// ("nine eleven", "half a million", "May twenty first", "five
    /// millilitres"), and a line kept with another number only repeats a
    /// line, where one dropped loses what was said. The words before the
    /// number must come right before it, the line's words after it soon
    /// after, and a line that leads with its number must open the sentence,
    /// so a label ("Option 1:") isn't said by a number elsewhere.
    private static func saidWithNumber(_ line: [String], in transcript: String) -> Bool {
        // A lone token with letters on its number ("A4.", "5mg.") counts, and must
        // open the sentence; a lone list number ("1.") is the list's, not said.
        let single = line.count == 1 && line[0].contains(where: \.isLetter)
        // Letters before the number are a word of their own ("B12" is "B twelve");
        // a unit or ordinal suffix is part of the number ("5mg", "5th").
        let line = line.flatMap { token -> [String] in
            if let match = token.wholeMatch(of: #/(\p{L}+)(\d+)/#) { return [String(match.1), String(match.2)] }
            if let match = token.wholeMatch(of: #/(\d+)\p{L}+/#) { return [String(match.1)] }
            return [token]
        }
        let at = line.indices.filter { Int(line[$0]) != nil }
        guard at.count == 1, let position = at.first, line.count >= 2 || single else { return false }
        let lead = Array(line[..<position]), rest = Array(line[(position + 1)...])
        // Another language's number words aren't known, so any word counts there.
        let english = inEnglish(transcript)
        return sentences(in: transcript).contains { sentence in
            let heard = spokenWords(String(sentence))
            let start = heard.firstIndex { !fillers.contains($0) } ?? heard.count
            return heard.indices.contains { i in
                guard heard[i...].starts(with: lead), !(lead.isEmpty || single) || i == start else { return false }
                // An article or a sign said before the number ("Pay the fifty", "minus five").
                let after = heard[(i + lead.count)...].drop { ["the", "minus", "negative"].contains($0) }
                guard let first = after.first, !english || saysANumber(first, then: after.dropFirst().first ?? "") else { return false }
                // The line's next words come after the whole spoken number ("one million
                // two hundred thousand dollars"), or soon after one it can't read.
                let used = openingNumber(Array(after))?.count ?? 1
                return found(rest, in: after.dropFirst(used).prefix(rest.count + 5)) == rest.count
            }
        }
    }

    /// Whether `word` starts a number said in words or digits: "five",
    /// "twenty", "12", "oh", "fifth", "fiftieth", "half", "quarter", or "a" of
    /// "a hundred".
    private static func saysANumber(_ word: String, then next: String) -> Bool {
        numberLike(word) || ["oh", "half", "quarter"].contains(word) || ordinals.contains(word) || dayOrdinals[word] != nil
            || word == "a" && (numberLike(next) || ["half", "quarter"].contains(next))
    }

    /// Whether one sentence of the transcript has every word of `line` three
    /// letters or longer, at least three, in any order and close together,
    /// but for the articles the writer adds: "Tomorrow, send invoice." says
    /// "Send the invoice tomorrow." and "tomorrow, invoice due" says "the
    /// invoice is due tomorrow". Two such words, or words spread over the
    /// sentence, are chance: "We should also book the hotel, I think" says
    /// neither "I think we should" nor "We should go if they do".
    private static func saidInAnyOrder(_ line: [String], in transcript: String) -> Bool {
        let content = Set(line.filter { $0.count >= 3 && !["the", "and"].contains($0) })
        guard content.count >= 3 else { return false }
        let window = content.count + 2
        return sentences(in: transcript).contains { sentence in
            let heard = spokenWords(String(sentence))
            return heard.indices.contains { i in
                Set(heard[i..<min(i + window, heard.count)]).isSuperset(of: content)
            }
        }
    }

    /// Whether one sentence of the transcript has every word of `line`, short
    /// ones too, but for the articles and linking verbs the writer adds
    /// (`writerAdds`), close together in any order: "Tomorrow, call me." says
    /// "Call me tomorrow." and "Tomorrow, invoice due." says "The invoice is
    /// due tomorrow.", while "Call you if I can" doesn't say "Call me if you can". The whole line, of
    /// three words or more, so "They said we should" doesn't say "We should go
    /// if they do", nor "Did we get it?" "We did.".
    private static func saidWholeInAnyOrder(_ line: [String], in transcript: String) -> Bool {
        let all = Set(line.filter { !writerAdds.contains($0) })
        // Fewer than three words besides those: only the line's words, all
        // three or more of them, reordered and side by side, but for the ones
        // the writer adds ("Tomorrow is the delivery", "Invoice, send").
        let content = line.filter { !writerAdds.contains($0) }
        let exact = all.count < 3 && line.count >= 3 && content.count >= 2
        guard all.count >= 3 || exact else { return false }
        return sentences(in: transcript).contains { sentence in
            let heard = spokenWords(String(sentence))
            if exact {
                let spoken = heard.filter { !writerAdds.contains($0) }
                return spoken.count >= content.count
                    && (0...(spoken.count - content.count)).contains { spoken[$0..<($0 + content.count)].sorted() == content.sorted() }
            }
            return heard.indices.contains { Set(heard[$0..<min($0 + all.count + 2, heard.count)]).isSuperset(of: all) }
        }
    }

    /// `line` without its numbers in digits when the transcript says a number
    /// in words and the line has two other words ("it costs $50") or a
    /// number of several parts ("Call 555-123-4567", "$125.50"); `numbered`
    /// tells which. A label's lone number stays, so "Option 1:" is not said
    /// by "That option saves fifty dollars". A transcript in another language
    /// ("Llama nueve uno uno") reads numbers in words this doesn't know,
    /// so there the digits are set aside without them, a label's too.
    private static func withoutDigits(_ line: [String], in transcript: String) -> (words: [String], numbered: Bool) {
        let unnumbered = line.filter { !$0.contains(where: \.isNumber) }
        guard !unnumbered.isEmpty, unnumbered.count < line.count else { return (line, false) }
        let heard = spokenWords(transcript), english = inEnglish(transcript)
        guard unnumbered.count >= 2 || line.count - unnumbered.count >= 2 || !english,
              !english || heard.contains(where: { $0 != "point" && !ordinals.contains($0) && (spokenNumbers.contains($0) || numberWords[$0] != nil) })
        else { return (line, false) }
        return (unnumbered, true)
    }

    /// Whether a sentence of the transcript opens with `line`'s words in
    /// order, hesitations aside: all of them, or all but one (heard
    /// differently: "Kalivani", "five" for "5") when it has four or more.
    /// The transcript's number words don't count against the reach.
    private static func opensASentence(_ line: [String], in transcript: String) -> Bool {
        let (kept, numbered) = withoutDigits(line, in: transcript)
        let reach = kept.count + (numbered && kept.count >= 2 ? 4 : 2)
        return sentences(in: transcript).contains { sentence in
            let heard = spokenWords(String(sentence)).filter { !numbered || !spokenNumbers.contains($0) }.prefix(reach)
            return found(kept, in: heard) >= kept.count - (kept.count < 4 ? 0 : 1)
        }
    }

    /// The transcript's sentences. A mark inside a word ("2.31.0"), a
    /// title's period ("Dr. Patel"), or an abbreviation's or initial's before
    /// a word in lower case ("Acme Inc. at noon", "the U.S. embassy") ends
    /// none. Before a capital those may end a sentence ("Plan A. Five
    /// minutes."), so they do.
    private static func sentences(in transcript: String) -> [Substring] {
        var sentences: [Substring] = [], start = transcript.startIndex
        for index in transcript.indices where ".!?\n".contains(transcript[index]) {
            let next = transcript.index(after: index)
            guard next == transcript.endIndex || transcript[next].isWhitespace || transcript[index] == "\n" else { continue }
            if transcript[index] == ".", let title = transcript[start..<index].split(whereSeparator: \.isWhitespace).last {
                let word = title.drop { !$0.isLetter && !$0.isNumber }
                if titles.contains(word.lowercased()) { continue }
                let abbreviation = abbreviations.contains(word.lowercased()) || word.count == 1 && word.first?.isUppercase == true
                    || word.contains(".") && word.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { $0.count == 1 && $0.first?.isLetter == true }
                if abbreviation, transcript[next...].drop(while: \.isWhitespace).first?.isLowercase == true { continue }
            }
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

    /// The number the words open with, and how many words say it: "five",
    /// "twenty five", "one hundred and four", "fifteen hundred", "a thousand",
    /// "one thousand and fifty", "two million three hundred thousand", "12",
    /// "1 million". Nil when a number word or digits follow that don't fit
    /// the number ("nine one one", "twenty first", "15 hundred thousand",
    /// "9 50" of "$9.50"), so part of a number isn't read as the whole; an
    /// ordinal that can't join it ends it ("one second").
    static func openingNumber(_ words: [String]) -> (value: Int, count: Int)? {
        let cardinal = { (word: String) -> Int? in ordinals.contains(word) ? nil : numberWords[word] ?? tens[word] ?? Int(word) }
        var total = 0, group: Int?, scale = Int.max, count = 0
        for (i, word) in words.enumerated() {
            let next = i + 1 < words.count ? words[i + 1] : ""
            let rest = (group ?? 0) % 100
            if word == "a", i == 0, next == "hundred" || scales[next] != nil {
                group = 1
            } else if word == "and", next == "a", ["half", "quarter"].contains(words.dropFirst(i + 2).first ?? "") {
                // "one and a half", "one and a quarter": a fraction isn't a whole number.
                return nil
            } else if word == "and", group.map({ $0 % 100 == 0 }) ?? (total > 0), cardinal(next) != nil, Int(next) == nil {
                // "one hundred and four", "one thousand and fifty"; not "fifty and leave".
            } else if word == "point", count > 0, !ordinals.contains(next), (numberWords[next] ?? 10) < 10 {
                // "one point five": a decimal isn't a whole number. "Five, point taken" is five.
                return nil
            } else if word == "hundred", count > 0 {
                guard let units = group, (1..<(total > 0 ? 10 : 100)).contains(units) else { return nil }
                group = units * 100
            } else if let size = scales[word], count > 0 {
                guard let units = group, (1..<1000).contains(units), size < scale else { return nil }
                total += units * size
                group = nil
                scale = size
            } else if let value = cardinal(word) {
                // Digits only open the number, and "zero" stands alone.
                guard count == 0 || Int(word) == nil && group != 0 && word != "zero"
                        && (group == nil || rest == 0 || value < 10 && rest >= 20 && rest % 10 == 0) else { return nil }
                let (sum, overflow) = (group ?? 0).addingReportingOverflow(value)
                guard !overflow else { return nil }
                group = sum
            } else if count > 0, ordinals.contains(word) || dayOrdinals[word] != nil {
                // "twenty first", "one hundred first" are ordinals, not this number.
                let unit = numberWords[word] ?? 10
                if group == nil || rest == 0 || rest >= 20 && rest % 10 == 0 && unit < 10 { return nil }
                break
            } else {
                break
            }
            count = i + 1
        }
        return count == 0 ? nil : (total + (group ?? 0), count)
    }

    /// Whether two quote marks are of one kind, straight or curly: double
    /// ("\"", "“", "”") or single ("'", "‘", "’").
    private static func sameQuote(_ a: Character, _ b: Character) -> Bool {
        let double = "\"“”", single = "'‘’"
        return double.contains(a) && double.contains(b) || single.contains(a) && single.contains(b)
    }

    /// Whether `word` would carry a number on ("thousand", "five", "12").
    static func numberLike(_ word: String) -> Bool {
        scales[word] != nil || word == "hundred" || numberWords[word] != nil || tens[word] != nil || Int(word) != nil
    }

    private static let scales = ["thousand": 1000, "million": 1_000_000, "billion": 1_000_000_000]

    private static let spokenNumbers = Set(tens.keys).union(["hundred", "thousand", "million", "billion", "point"])
        .union(numberWords.keys.filter { !$0.hasSuffix("th") && !["first", "second", "third"].contains($0) })

    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]

    /// "first" to "tenth": a place in a list, not a number said in its place
    /// ("First, let's check" is not "1", "Fifth Avenue" not "5").
    private static let ordinals: Set<String> = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh",
                                                 "eighth", "ninth", "tenth"]

    /// The ordinal days past "tenth", for dates ("May twelfth", "May twentieth").
    private static let dayOrdinals = ["eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15,
                                      "sixteenth": 16, "seventeenth": 17, "eighteenth": 18, "nineteenth": 19,
                                      "twentieth": 20, "thirtieth": 30, "fortieth": 40, "fiftieth": 50, "sixtieth": 60,
                                      "seventieth": 70, "eightieth": 80, "ninetieth": 90]

    /// Whether the transcript is English, or too short to tell.
    private static func inEnglish(_ transcript: String) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(transcript)
        // A short English sentence ("First, call Priya later.") can lean to
        // another language, so only a clear call for one counts against English.
        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
        return (hypotheses[.english] ?? 0) >= 0.1 || (hypotheses.values.max() ?? 0) < 0.6
    }

    /// The small words the writer adds to speech that left them out: articles,
    /// "and", and linking verbs ("Invoice due" is "The invoice is due").
    private static let writerAdds: Set<String> = ["the", "a", "an", "and", "is", "are", "was", "were"]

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
