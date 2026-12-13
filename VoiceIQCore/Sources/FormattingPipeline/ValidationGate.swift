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
        if start == .sameLine, let restarted = droppingRestart(text, before: before, transcript: transcript) {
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

    /// Both writer attempts pass through the same checks, including edits
    /// made after the answer came back. Only the first attempt can retry.
    static func processedAnswer(_ answer: String, start: LineStart, before: String, transcript: String,
                                outputScript: OutputScript = .native, terms: [String] = [], vocabulary: [String],
                                protected: [String] = [], rules: [ReplacementEngine.Rule] = [], customRules: String = "")
        -> (decision: WriterDecision, text: String, start: LineStart) {
        func check(_ text: String) -> WriterDecision {
            writerDecision(text, before: before, transcript: transcript, outputScript: outputScript,
                           terms: terms, protected: protected, rules: rules)
        }
        let stripped = stripArtifacts(answer)
        // The caller distinguishes no speech from an artifact-only failure.
        guard !stripped.isEmpty else { return (.keep, "", .sameLine) }
        let initial = check(stripped)
        guard initial == .keep else { return (initial, "", start) }
        let heard = ruleCorrected(transcript, protected: protected, rules: rules)
        guard let guarded = DictionaryTermGuard.apply(stripped, transcript: heard, terms: vocabulary, protected: protected)
        else { return (.tidy, "", start) }
        let unechoed = droppingEcho(guarded, before: before, transcript: transcript, start: start)
        let continued = continuingSentence(unechoed.trimmingCharacters(in: .whitespacesAndNewlines), before: before)
        let numbered = restoringListNumber(continued, before: before, transcript: transcript)
        let text = keepingSpokenLineBreaks(EmailLayout.apply(numbered, customRules: customRules), transcript: transcript)
        if text != stripped {
            let final = check(text)
            guard final == .keep else { return (final, "", start) }
        }
        let result = ReplacementEngine.apply(rules, to: text, protected: protected)
        guard result == guarded || DictionaryTermGuard.preservesSpellings(protected, in: result, transcript: transcript)
        else { return (.tidy, "", start) }
        return (.keep, result, checkedStart(start, text: text, before: before, transcript: transcript, customRules: customRules))
    }

    private static func ruleCorrected(_ raw: String, protected: [String], rules: [ReplacementEngine.Rule]) -> String {
        guard !rules.isEmpty else { return raw }
        let notes = PromptV1.spelledWords(raw).map { String(raw[$0.span]) }
        return ReplacementEngine.apply(rules, to: raw, protected: protected + notes)
    }

    static func writerDecision(_ answerText: String, before: String, transcript raw: String,
                               outputScript: OutputScript = .native, terms: [String] = [], protected: [String] = [],
                               rules: [ReplacementEngine.Rule] = []) -> WriterDecision {
        // Compare the spelling that will be inserted, whether the writer
        // applied the Dictionary rule itself or left it to ReplacementEngine.
        let corrected = ruleCorrected(raw, protected: protected, rules: rules)
        let written = ReplacementEngine.apply(rules, to: answerText, protected: protected)
        let hasField = !words(before).isEmpty
        var retry = false
        // A spelling instruction applies only to its own occurrence. Keep the
        // heard words for detecting retractions and align the requested spelling.
        var spellings: [Int: String] = [:]
        var cursor = corrected.startIndex, position = 0
        for note in PromptV1.spelledWords(corrected) {
            position += tokens(String(corrected[cursor..<note.span.lowerBound])).count
            if let spelled = note.spelled, tokens(note.word ?? spelled).count == 1, tokens(spelled).count == 1 {
                spellings[position] = spelled
            }
            position += tokens(note.word ?? note.spelled ?? "").count
            cursor = note.span.upperBound
        }
        // The comma before a correction cue stays, so the cue still opens its clause.
        let transcript = PromptV1.withSpellingNotesApplied(corrected) { rest in
            // Hesitations and chained words ("uh wait", "ok, scratch that") lead into a cue too.
            let next = words(String(rest.prefix(40))).filter { !hesitations.contains($0) }
            return corrections.contains { next.starts(with: $0.0) || next.drop(while: chained.contains).starts(with: $0.0) }
        }
        let answer = tokens(written)
        let output = answer.map(\.word)
        let spoken = tokens(transcript)
        let said = spoken.map(\.word)
        var names = Set(spoken.indices.filter {
            spoken[$0].capitalized && !spoken[$0].startsSentence && said[$0] != "i" && !calendarWords.contains(said[$0])
        })
        names.formUnion(spellings.keys)
        var matchesByRange: [Range<String.Index>: (term: String, indices: [Int])] = [:]
        for term in protected + rules.map(\.right) + terms where !term.isEmpty {
            guard transcript.range(of: term, options: .caseInsensitive) != nil else { continue }
            for range in ReplacementEngine.protectedRanges([term], in: transcript) where matchesByRange[range] == nil {
                let indices = spoken.indices.filter { range.contains(spoken[$0].original.startIndex) }
                guard let first = indices.first else { continue }
                names.formUnion(indices)
                let heard = String(transcript[range])
                let propagated = !protected.contains(term) && term == term.lowercased() && rules.contains {
                    $0.right == term && ReplacementEngine.propagateCase(from: heard, to: term, wrong: $0.wrong) == heard
                }
                let expected = propagated && (!spoken[first].startsSentence || heard == heard.uppercased()) ? heard : term
                matchesByRange[range] = (expected, indices)
            }
        }
        lazy var aligned = DictionaryTermGuard.alignedWords(said, output)
        // Where the replacement starts after a "not" that opens a clause: the
        // next clause in the same sentence ("Not the Blue Room, the Green
        // Room"), when the words "not" negates were said just before or point
        // back at them ("not that one", "not this"). "On Tuesday, not Monday,
        // to plan" replaces nothing.
        func negation(at: Int, in clause: Range<Int>) -> Int? {
            guard let next = spoken[(at + 1)...].firstIndex(where: \.startsClause), !spoken[next].startsSentence else { return nil }
            let local = said[clause]
            var phrase = said[(at + 1)..<next]
            // "The Blue one" refers to "Blue Room", but "room one" after
            // "room five" names a different room. Resolve this before digits.
            for i in phrase.indices where phrase[i] == "one" {
                guard openingNumber(Array(phrase[i...]))?.count == 1 else { continue }
                let beforeOne = phrase[..<i]
                guard let previous = beforeOne.last, !numberLike(previous),
                      ["this", "that", "the"].contains(previous) || (beforeOne.dropLast().last == "the" &&
                        !zip(local, local.dropFirst()).contains { $0 == previous && numberLike($1) }),
                      i + 1 == next || articlesAndPrepositions.contains(said[i + 1]) || courtesies.contains(said[i + 1]) else { continue }
                phrase[i] = "it"
            }
            let negated = withDigits(phrase).filter { !articlesAndPrepositions.contains($0) && !courtesies.contains($0) }
            guard !negated.isEmpty else { return nil }
            let earlier = withDigits(local).filter { !articlesAndPrepositions.contains($0) }
            // "That one" can stand for an omitted noun phrase. Each explicit
            // part on either side must still occur in order in this clause.
            var rest = earlier[...]
            for part in negated.split(whereSeparator: { ["this", "that", "it"].contains($0) }) {
                guard let start = rest.indices.first(where: { rest[$0...].starts(with: part) }) else { return nil }
                rest = rest[(start + part.count)...]
            }
            return next
        }
        var taken = Set<Int>()
        var tails: [Int: Range<Int>] = [:]
        // Resolve the last correction first. In "Priya, I mean Arun, I mean
        // Devika", the answer must contain Devika in Priya's slot, not Arun.
        var resolved: [Int: (from: Int, final: ArraySlice<String>)] = [:]
        for at in spoken.indices.reversed() where spoken[at].startsClause {
            for (phrase, cue) in corrections where said[at...].starts(with: phrase) {
                let index = at + phrase.count
                // "She said no. Wait for her reply." and "Actually, no, I
                // haven't" are two clauses, not one cue. "No, wait" and "Wait,
                // no" are one with a comma inside, as STT-3.7 writes them.
                let inside = spoken[(at + 1)..<index]
                guard !inside.contains(where: \.startsSentence),
                      commaInside.contains(phrase) || !inside.contains(where: \.startsClause) else { continue }
                let midSentence = !spoken[at].startsSentence
                let closes = index == spoken.count || spoken[index].startsClause
                // Words follow in the same sentence: "…, sorry. I'll join" ends one.
                let continues = index < spoken.count && !spoken[index].startsSentence
                let dropped = !(at..<index).allSatisfy { aligned[$0] != nil }
                let (marks, retracts): (Bool, Bool)
                switch cue {
                case .firm: (marks, retracts) = (true, true)
                case .alone:
                    // "Did you check? Never mind." answers; it takes nothing back.
                    let alone = closes && (midSentence || continues)
                    // Cohere Transcribe 2 writes "No, wait" as a sentence of its
                    // own ("No, wait. Ask Jones"): left out with more said after
                    // it, it marks what it replaces.
                    let ownSentence = commaInside.contains(phrase) && closes && dropped && index < spoken.count
                    (marks, retracts) = (alone || ownSentence, alone)
                case .aside:
                    let aside = midSentence && closes && continues
                    // Cohere Transcribe 2 often opens a sentence with "I mean"
                    // ("Today. I mean Tomorrow."), which marks as it does mid-sentence.
                    let opening = phrase == ["i", "mean"] || midSentence
                    (marks, retracts) = (opening && continues && dropped, aside)
                case .lead: (marks, retracts) = (midSentence && continues && dropped, false)
                case .negation:
                    // "Not Tuesday, Wednesday": the words up to the comma are the ones replaced.
                    (marks, retracts) = (continues && dropped, false)
                }
                guard marks || retracts else { continue }
                var clauseEnd = at
                var clauseStart = spoken[..<at].lastIndex(where: \.startsClause) ?? 0
                // ", actually, no, scratch that," takes back the clause before
                // the chained cue words. Past a cue word that opens a sentence,
                // only "scratch that", "strike that" and the `alone` cues with
                // words after them reach into the sentence before ("Ask Raghav.
                // No, scratch that, …", "Send it to Priya. Sorry, never mind,
                // send it to Arun."), as they do when they open it themselves;
                // "So, on second thought", "So, wait" and "Did you check? Okay,
                // never mind." stay in their own sentence.
                let reachesBack = (cue == .alone && continues) || scratches.contains(phrase)
                while clauseStart > 0, clauseEnd - clauseStart == 1,
                      reachesBack || !spoken[clauseStart].startsSentence, chained.contains(said[clauseStart]) {
                    clauseEnd = clauseStart
                    clauseStart = spoken[..<clauseStart].lastIndex(where: \.startsClause) ?? 0
                }
                let priorCue = corrections.first { said[clauseStart..<clauseEnd].starts(with: $0.0) }
                if let priorCue, priorCue.0.count < clauseEnd - clauseStart { clauseStart += priorCue.0.count }
                let clause = clauseStart..<clauseEnd
                var replacement = index
                if cue == .negation {
                    guard let next = negation(at: at, in: clause) else { continue }
                    replacement = next
                }
                if said[replacement...].starts(with: ["i", "meant"]) { replacement += 2 }
                let stop = spoken[replacement...].dropFirst().firstIndex(where: \.startsClause) ?? spoken.count
                let span = said[clause].drop(while: fillers.contains)
                var after = said[replacement..<stop]
                // Asking again about a retained retraction is separate from
                // authorizing a deletion. A kept aside can be ordinary prose.
                let repeatedOpening = span.prefix(2).elementsEqual(after.prefix(2)) && span.last == after.last
                let nameSwap = names.contains(span.endIndex - 1) && after.indices.contains(where: names.contains)
                let dateSwap = span.last.map(calendarWords.contains) == true && after.contains(where: calendarWords.contains)
                    && after.first.map(span.contains) == true
                if retracts, span.count >= 2, !after.starts(with: span),
                   span.indices.allSatisfy({ aligned[$0] != nil }),
                   cue != .aside || repeatedOpening || nameSwap || dateSwap {
                    retry = true
                }
                guard marks, dropped, !clause.isEmpty else { continue }
                // A final deletion command needs no replacement. The answer
                // must end before the abandoned thought, not partway into it.
                if index == spoken.count, scratches.contains(phrase) || phrase == ["delete", "that"] || phrase == ["never", "mind"] {
                    if (0..<clauseStart).contains(where: { aligned[$0] == output.count - 1 }) {
                        taken.formUnion(clauseStart..<index)
                    }
                    continue
                }
                guard !after.isEmpty else { continue }
                if let next = resolved[stop], next.from <= replacement {
                    after = next.final
                }
                var left = (0..<clauseStart).last { aligned[$0] != nil }.flatMap { aligned[$0] }.map { $0 + 1 } ?? 0
                let right = (after.endIndex..<spoken.count).first { aligned[$0] != nil }.flatMap { aligned[$0] } ?? output.count
                if priorCue != nil, right >= after.count, output[..<right].suffix(after.count).elementsEqual(after) {
                    left = right - after.count
                }
                guard left < right, let edit = replacementSlot(in: spoken[clause], replacement: after,
                                                               written: answer[left..<right]) else { continue }
                let end = clauseEnd - edit.tail
                guard end > edit.start else { continue }
                let source = clauseStart..<end
                let whole = (cue == .firm || cue == .alone) && edit.start == clauseStart
                let anchor = source.last { said[$0] == after.first }
                let start: Int
                if whole {
                    start = clauseStart
                } else if let anchor {
                    // A repeated opener bounds the edit even if the writer
                    // also omitted words before it. A longer repeated phrase
                    // can contain another copy of its own first word.
                    let earlier = said[..<edit.start].last == after.first && edit.start > clauseStart ? edit.start - 1 : edit.start
                    let repeated = earlier < anchor && said[earlier] == after.first && after.dropFirst().contains(said[anchor])
                    let negated = cue == .negation && earlier < anchor && said[(at + 1)..<replacement].starts(with: said[earlier...anchor])
                    start = repeated || negated ? earlier : anchor
                } else {
                    let target = source.last(where: names.contains)
                    if let target, target == end - 1 || names.contains(after.startIndex) {
                        var first = target
                        while first > clauseStart && names.contains(first - 1) { first -= 1 }
                        start = max(first, edit.start)
                    } else {
                        start = end - 1
                    }
                }
                guard start < end else { continue }
                let original = Array(said[start..<end])
                let repeated = DictionaryTermGuard.alignedWords(original, Array(after))
                // "Scratch that" and "No, wait" can discard the entire
                // instruction. A partial edit must still preserve other names.
                let lost = original.indices.filter { names.contains(start + $0) && repeated[$0] == nil }
                if !whole, let first = lost.first, let last = lost.last {
                    guard (first...last).allSatisfy({ names.contains(start + $0) }) else { continue }
                    // Adjacent capitals can be separate people ("Tell Devika
                    // Priya has ..."). A title belongs to the following name.
                    if first != last {
                        let begin = start + first
                        let name = honorifics.contains(said[begin]) ? begin + 1 : begin
                        let oneTerm = matchesByRange.values.contains { $0.indices.contains(name) && $0.indices.contains(start + last) }
                        guard name == start + last || oneTerm ||
                            (begin > clauseStart && ["a", "an", "the", "on"].contains(said[begin - 1])) else { continue }
                    }
                    // In a repeated opener, a deletion between two unchanged
                    // neighbors has no corresponding replacement words.
                    let leftAnchor = first == 0 ? -1 : repeated[first - 1]
                    let rightAnchor = last + 1 == original.count ? after.count : repeated[last + 1]
                    if let leftAnchor, rightAnchor == leftAnchor + 1 { continue }
                    let slot = after.startIndex + (leftAnchor ?? -1) + 1
                    let replacementName = slot < after.endIndex && names.contains(slot)
                    let adjacent = start + last == clauseEnd - 1
                    let introduced = first != last && start + first > clauseStart && ["the", "on"].contains(said[start + first - 1])
                    let label = collectiveRecipients.contains(Array(after)) || openingNumber(Array(after))?.count == after.count
                    let restart = edit.start == clauseStart && after.count >= 3 && names.contains(after.endIndex - 1)
                        && said[source].dropLast().suffix(2).elementsEqual(after.dropLast().suffix(2))
                    if anchor == nil, !adjacent, after.count > 1 {
                        let rest = said[(start + last + 1)..<end]
                        guard after.dropFirst().elementsEqual(rest) || edit.start == clauseStart else { continue }
                    }
                    guard replacementName || (introduced && (anchor != nil || after.count == 1)) || (adjacent && label) || restart ||
                            (adjacent && after.first == "the" && names.contains(after.startIndex + 1)) else { continue }
                }
                taken.formUnion(start..<end)
                taken.formUnion(clauseEnd..<replacement)
                if end < clauseEnd { tails[after.endIndex] = end..<clauseEnd }
                resolved[clauseEnd] = (start, after)
            }
        }
        // Most of what was said is gone (the field made a reply look like a
        // continuation), or a new sentence lost its first word because the
        // field's finished sentence ends with it ("Deploy to staging." then
        // "Staging needs a new key").
        let restart = restartFragment(before: before, transcript: transcript)
        let opening = said.firstIndex { !fillers.contains($0) } ?? said.count
        // Number words are written as digits, so they don't count.
        let kept = said.indices.filter {
            !taken.contains($0) && !fillers.contains(said[$0]) && numberWords[said[$0]] == nil
                && Int(said[$0]) == nil && !($0 >= opening && $0 < opening + restart.count)
        }
        var remaining = said.indices.filter { !taken.contains($0) }
        for stop in tails.keys.sorted() {
            guard let tail = tails[stop] else { continue }
            remaining.removeAll(where: tail.contains)
            let position = remaining.firstIndex { $0 >= stop } ?? remaining.endIndex
            remaining.insert(contentsOf: tail.filter { !taken.contains($0) }, at: position)
        }
        let matches = taken.isEmpty && spellings.isEmpty ? aligned : DictionaryTermGuard.alignedWords(remaining.map { spellings[$0]?.lowercased() ?? said[$0] }, output)
        var retained = Dictionary(uniqueKeysWithValues: matches.map { (remaining[$0.key], $0.value) })
        // One written copy covers a stutter or immediate restart, but
        // never a separate mention later in the sentence.
        var previous: [String: Int] = [:]
        for i in said.indices {
            if spoken[i].startsSentence { previous.removeAll() }
            guard let start = previous.updateValue(i, forKey: said[i]) else { continue }
            let first = start..<i, second = i..<(i + first.count)
            guard second.upperBound <= said.count, !spoken[second].contains(where: \.startsSentence),
                  said[first].elementsEqual(said[second]),
                  !transcript[spoken[start].original.startIndex..<spoken[second.upperBound - 1].original.endIndex].contains(where: ";:".contains) else { continue }
            if spoken[i].startsClause {
                // A restart continues the repeated phrase directly in the answer.
                // "Ask Priya Shah, she ..." starts another clause instead.
                guard first.count > 1, let last = retained[i - 1] ?? retained[second.upperBound - 1],
                      retained[second.upperBound] == last + 1, !answer[last + 1].startsClause else { continue }
            }
            for (a, b) in zip(first, second) {
                if retained[b] == nil { retained[b] = retained[a] }
                if retained[a] == nil { retained[a] = retained[b] }
            }
        }
        func missingWord(_ i: Int) -> Bool { retained[i] == nil }
        let distinct = Set(kept.map { said[$0] })
        func changesScript(_ word: String) -> Bool {
            outputScript == .roman && word.range(of: #"[\p{L}&&[^\p{Latin}]]"#, options: .regularExpression) != nil
        }
        let restarted = opening..<(opening + restart.count)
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
            guard !indices.allSatisfy({ taken.contains($0) || restarted.contains($0) }) else { continue }
            let canonical = tokens(term)
            guard canonical.count == indices.count else { return .tidy }
            for piece in indices.split(whereSeparator: { taken.contains($0) || spellings[$0] != nil }) {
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
        for i in remaining where !restarted.contains(i) && !checked.contains(i) {
            let token = spoken[i]
            if let spelling = spellings[i] {
                guard let j = retained[i], spelling.lowercased() == output[j],
                      spelling.first?.isUppercase != true || spelling == answer[j].original else { return .tidy }
            } else if token.capitalized, !token.startsSentence, token.word != "i" {
                guard let j = retained[i], token.original == answer[j].original else { return .tidy }
            }
        }
        guard hasField else { return .keep }
        if retry { return .retry }
        if distinct.count >= 6 {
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
        if opening < said.count, !taken.contains(opening), ".!?…".contains(trimmed.last ?? " ") || ending.last?.isNewline == true,
           let last = words(trimmed).last, last == said[opening] || spellings[opening]?.lowercased() == last,
           first != (spellings[opening]?.lowercased() ?? said[opening]), !changesScript(said[opening]) {
            if let number = numberWords[said[opening]], first == String(number) { return .keep }
            return .retry
        }
        return .keep
    }

    /// Where a correction cue must stand to take back the clause before it.
    /// Said as content ("delete that helper function", "there's no wait",
    /// "we need to start over") it takes nothing back. MEASURED 2026-12-01
    /// (Fable 5.2 review of #226): counted anywhere, such phrases asked the
    /// writer again in 36 of 36 calls with field text, all with a right answer.
    private enum Cue {
        /// Opens a clause: ", scratch that," or ", scratch that only…".
        case firm
        /// A clause of its own: ", never mind," or ". No wait, …".
        case alone
        /// A clause of its own inside a sentence, with words after it
        /// (", sorry, Tuesday"), takes back; leading into the replacement
        /// (", sorry Tuesday") only marks the clause before as replaced. At a
        /// sentence start or end ("Sorry, I was out.", "…, sorry.") it is content.
        case aside
        /// Never takes back by itself. Mid-sentence with words after it, and
        /// left out by the writer (", make that Meera", ", no, Imran"), it
        /// marks the clause before as replaced.
        case lead
        /// "Not" opening a clause, then a replacement in the next clause of the
        /// same sentence ("on Tuesday. Not Tuesday, Wednesday."). Left out by
        /// the writer, it marks the clause before and the words it negates as
        /// replaced. Kept, it is content ("I need the blue one, not the red one").
        case negation
    }

    private static let collectiveRecipients: Set<[String]> = [["everyone"], ["the", "team"], ["all", "of", "us"], ["the", "group"]]
    private static let calendarWords: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "today", "tomorrow", "yesterday", "tonight", "morning", "afternoon", "evening", "noon", "midnight", "am", "pm"
    ]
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

    private struct Token {
        let original: Substring
        let word: String
        let startsClause: Bool
        let startsSentence: Bool
        var capitalized: Bool { original.first?.isUppercase == true }
    }

    /// The same words as `words` without hesitations (um, uh), each marked
    /// when it opens a clause (after a comma, spaced dash, cut-off mark ("Priya- "), sentence end or
    /// line break, or after a hesitation that did), when it opens a sentence, and when it is
    /// capitalized. A period or colon counts only before a space, a closing
    /// quote or bracket, or the end,
    /// and not after a title, so "1.2", "3:30", "Fly.io" and "Dr. Patel" stay
    /// in their clause.
    private static func tokens(_ text: String) -> [Token] {
        var out: [Token] = [], start = text.startIndex, clause = true, sentence = true
        func flush(_ end: String.Index) -> String {
            let original = text[start..<end]
            let word = original.lowercased()
            if !word.isEmpty, !hesitations.contains(word) {
                out.append(Token(original: original, word: word, startsClause: clause, startsSentence: sentence))
                clause = false
                sentence = false
            }
            return word
        }
        for i in text.indices {
            let c = text[i]
            if c.isLetter || c.isNumber { continue }
            let word = flush(i)
            start = text.index(after: i)
            let spaced = start == text.endIndex || text[start].isWhitespace || "\"'”’)]".contains(text[start])
            if ".:".contains(c), !spaced || c == "." && titles.contains(word) { continue }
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

    /// Align the replacement first, then the prefix that remains before it.
    /// This gives a repeated phrase to its corrected copy, even when the
    /// first copy contains several occurrences of the same word.
    private static func replacementSlot(in clause: ArraySlice<Token>, replacement: ArraySlice<String>,
                                        written: ArraySlice<Token>) -> (start: Int, tail: Int)? {
        func content(_ list: ArraySlice<String>) -> [(index: Int, word: String)] {
            normalizedWords(list).filter { !["a", "an", "the"].contains($0.word) }
        }
        let expected = content(replacement).map(\.word)
        let words = content(written.map(\.word)[...]).drop(while: { fillers.contains($0.word) && $0.word != expected.first })
        let actual = words.map(\.word)
        guard !expected.isEmpty else { return nil }
        // Match the whole correction, including every digit of a time. A
        // repeated article, a later copy or an inserted conjunction cannot
        // stand in for the words at the join.
        func match(at slot: Int) -> Range<Int>? {
            var cursor = slot
            for word in expected {
                guard cursor < actual.count else { return nil }
                let next = actual[cursor]
                if next == word || next == word + "s" || (next == "s" && word == "is") {
                    cursor += 1
                } else {
                    let position = written.startIndex + words[words.startIndex + cursor].index
                    guard word == "and", cursor > slot, written[position].startsSentence else { return nil }
                }
            }
            return slot..<cursor
        }
        guard let matched = actual.indices.reversed().lazy.compactMap(match).first else { return nil }
        let slot = matched.lowerBound
        let offset = words.startIndex + slot
        let join = written.startIndex + words[offset].index
        if slot > 0 {
            let boundary = written.startIndex + words[offset - 1].index + 1
            guard !written[boundary...join].contains(where: \.startsClause) else { return nil }
        }
        let source = content(clause.map(\.word)[...])
        // A correction can leave an old suffix in place ("for the review"),
        // but it cannot supply a new, unspoken ending.
        let tail = actual[matched.upperBound...].drop(while: courtesies.contains)
        guard source.suffix(tail.count).map(\.word).elementsEqual(tail) else { return nil }
        let retained = source.suffix(tail.count).first.map { clause.count - $0.index } ?? 0
        if slot == 0 { return (clause.startIndex, retained) }

        let prefix = DictionaryTermGuard.alignedWords(source.map(\.word), Array(actual[..<slot]))
        guard let last = prefix.keys.max() else { return nil }
        // A repaired verb before a repeated opener ("runned on ... I mean
        // on ...") is outside the replacement. Anchor on that opener instead.
        if prefix[last] != slot - 1 {
            guard let opener = source[(last + 1)...].last(where: { $0.word == expected[0] }) else { return nil }
            return (clause.startIndex + opener.index, retained)
        }
        guard last + 1 < source.count else { return nil }
        let start = source[last + 1]
        guard start.word == expected[0] || !articlesAndPrepositions.contains(start.word) else { return nil }
        return (clause.startIndex + start.index, retained)
    }

    private static func withDigits(_ words: ArraySlice<String>) -> [String] {
        normalizedWords(words).map(\.word)
    }

    private static func normalizedWords(_ words: ArraySlice<String>) -> [(index: Int, word: String)] {
        var rest = words, result: [(Int, String)] = []
        while let word = rest.first {
            let index = rest.startIndex
            if let ten = tens[word], let next = rest.dropFirst().first, ordinals.contains(next),
               let unit = numberWords[next], unit < 10 {
                result.append((index, "ordinal\(ten + unit)"))
                rest = rest.dropFirst(2)
            } else if let ordinal = dayOrdinals[word] ?? (ordinals.contains(word) ? numberWords[word] : nil) {
                result.append((index, "ordinal\(ordinal)"))
                rest = rest.dropFirst()
            } else if ["st", "nd", "rd", "th"].contains(word.suffix(2)), let ordinal = Int(word.dropLast(2)) {
                result.append((index, "ordinal\(ordinal)"))
                rest = rest.dropFirst()
            } else if word == "a" || word == "p", rest.dropFirst().first == "m",
                      let previous = result.last, Int(previous.1) != nil {
                result.append((index, word + "m"))
                rest = rest.dropFirst(2)
            } else if word == "a" || numberLike(word), let number = openingNumber(Array(rest)) {
                result.append((index, String(number.value)))
                rest = rest.dropFirst(number.count)
            } else if let single = numberWords[word] ?? tens[word] {
                result.append((index, String(single)))
                rest = rest.dropFirst()
            } else {
                result.append((index, word))
                rest = rest.dropFirst()
            }
        }
        return result
    }

    private static func contains(_ haystack: [String], _ needle: [String]) -> Bool {
        guard needle.count <= haystack.count else { return false }
        return (0...(haystack.count - needle.count)).contains { haystack[$0..<($0 + needle.count)].elementsEqual(needle) }
    }

    /// The field's unfinished sentence when the transcript opens with it again, else none.
    /// A greeting the field ends with ("Hi Priya,") counts too: said again,
    /// it is a restart, and the written text rightly leaves it out.
    private static func restartFragment(before: String, transcript: String) -> [String] {
        let field = before.trimmingCharacters(in: CharacterSet(charactersIn: " \t,"))
        guard let last = field.last, last.isLetter || last.isNumber else { return [] }
        let fragment = words(lastFragment(of: field))
        let said = Array(words(transcript).drop { fillers.contains($0) })
        return said.starts(with: fragment) ? fragment : []
    }

    /// A restart: the field stops mid-sentence ("Can you send me") and the
    /// transcript opens with that unfinished sentence again, so its words
    /// are in the field already. A written text that starts with them, or
    /// with their last two or more, goes on after them instead. nil when it
    /// isn't a restart. MEASURED 2026-12-01 (Fable 5.2 review of #226):
    /// the writer doubled such a restart in 7 to 11 of 14 to 16 calls.
    private static func droppingRestart(_ text: String, before: String, transcript: String) -> String? {
        // Only spaces: a cursor on a fresh line starts a new entry, not a restart.
        let field = before.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard let last = field.last, last.isLetter || last.isNumber else { return nil }
        let fragment = words(lastFragment(of: field))
        guard (1...12).contains(fragment.count) else { return nil }
        let said = Array(words(transcript).drop { fillers.contains($0) })
        guard said.starts(with: fragment) else { return nil }
        // A written text that opens with a sentence end (". No problem.") joins a finished thought.
        guard let first = text.first(where: { !$0.isWhitespace }), first.isLetter || first.isNumber else { return nil }
        // An opening "So" or "Okay" the writer kept goes too: the text goes on mid-sentence.
        // "So" may also be said in the fragment ("I said so we").
        let written = words(text), lead = written.prefix { fillers.contains($0) }.count
        for skip in 0...lead {
            for count in stride(from: fragment.count, through: 1, by: -1)
                where (count == fragment.count || count > 1) && written.dropFirst(skip).starts(with: fragment.suffix(count)) {
                let index = end(ofWords: skip + count, in: text)
                // Never inside a word: "that" before "that's", "user" before "user-facing".
                if index < text.endIndex, "'’-:".contains(text[index]) { return nil }
                let rest = text[index...].drop { $0.isWhitespace }
                return rest.isEmpty ? nil : String(rest)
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

    private static let honorifics: Set<String> = ["dr", "mr", "mrs", "ms", "prof"]
    private static let titles = honorifics.union(["st"])
    /// Abbreviations whose period ends a sentence only before a capital.
    private static let abbreviations: Set<String> = ["jr", "sr", "inc", "ltd", "co", "corp", "etc", "vs"]

    private static let fillers: Set<String> = hesitations.union(["so", "okay", "ok"])
    /// The hesitations `PromptV1.rules` deletes, read the same way in the
    /// transcript and the answer. Not "mm", which is also millimetres ("5 mm").
    private static let hesitations: Set<String> = ["um", "uh", "uhm", "erm", "er", "ah", "eh", "hmm"]
    /// Cue words that can open the clause of a following correction
    /// (", no, scratch that,"), so that correction reaches past them. STT-3.7
    /// sometimes writes "uh" as "oh" ("Mac Mini- oh, I mean on the MacBook").
    private static let chained: Set<String> = ["no", "actually", "sorry", "wait", "okay", "ok", "so", "oh"]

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
    private static func openingNumber(_ words: [String]) -> (value: Int, count: Int)? {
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
    private static func numberLike(_ word: String) -> Bool {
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
