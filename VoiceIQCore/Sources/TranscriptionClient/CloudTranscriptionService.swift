import AVFoundation
import Foundation
import VoiceIQBridge
import NaturalLanguage

/// When the writing model fails, including an account without a balance,
/// the transcript goes in tidied on the device, with a note on the pill: a
/// dictation is never lost to the writing step.
public struct CloudTranscriptionService: TranscriptionServicing {
    let clients: CloudClients
    let settings: SettingsStore

    public init(clients: CloudClients, settings: SettingsStore = SettingsStore()) {
        self.clients = clients
        self.settings = settings
    }

    public func listen(context: DictationContext) -> LiveDictation? {
        let provider = settings.cloudProvider
        if let choice = context.tinyASR {
            return choice.live ? LiveDictation(provider: provider, stream: TinyASRStream(choice: choice)) : nil
        }
        let language = settings.dictationLanguage
        let mode = CloudDictationMode.selected(for: provider)
        guard mode == .live, let key = KeychainStore.loadAPIKey(for: provider) else { return nil }
        switch provider {
        case .assemblyAI:
            guard mode.streams(provider, language: language) else {
                return LiveDictation(upload: RecordingUpload(apiKey: key))
            }
            return LiveDictation(provider: provider, stream: RealtimeTranscription(apiKey: key, languageCode: language.code))
        case .gemini:
            let smart = settings.smartGeminiDictation
            let stream = GeminiLiveTranscription(apiKey: key, languages: GeminiLanguage.codes(for: language),
                                                 vocabulary: DictionaryStore().sanitizedVocabulary(), smart: smart)
            return LiveDictation(provider: provider, stream: stream, smart: smart)
        }
    }

    /// Only AssemblyAI keeps a connection warm; each Gemini call opens its own.
    public func warmUpWriter() {
        guard settings.dictationCleanupEnabled, settings.cloudProvider == .assemblyAI, clients.assemblyAI.hasKey else { return }
        Task { [clients] in await clients.assemblyAI.warmUpWriter() }
    }

    public func warmUpTranscriber() {
        guard !SettingsStore.usesTinyASR, settings.cloudProvider == .assemblyAI, clients.assemblyAI.hasKey else { return }
        Task { [clients] in await clients.assemblyAI.warmUpTranscriber() }
    }

    public func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
        try await transcribe(audioURL: audioURL, durationSeconds: durationSeconds, context: context, live: nil, onHeard: nil)
    }

    public func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext,
                           live: LiveDictation?,
                           onHeard: (@MainActor @Sendable (String) -> Void)?) async throws -> TranscriptionResult {
        if let choice = context.tinyASR {
            guard choice.ready else { live?.cancel(); throw TinyASR.unavailable }
            let heard: (text: String, language: String)
            if let stream = live?.stream as? TinyASRStream, let result = try? await stream.result(), !result.text.isEmpty {
                heard = result
            } else {
                live?.cancel()
                try Task.checkCancellation()
                let recording = try TinyASR.recording(audioURL, choice: choice)
                heard = (TinyASR.text(recording.words), recording.language)
            }
            try Task.checkCancellation()
            let body = context.withoutStopPhrase(heard.text)
            var transcript = TranscriptionResult(rawTranscript: body, cleanedTranscript: body, modelID: "tinyasr/\(heard.language)")
            transcript.language = heard.language
            return try await write(transcript, context: context, onHeard: onHeard)
        }
        let provider = settings.cloudProvider
        let dictation = live?.provider == provider ? live : nil
        if dictation == nil { live?.cancel() }
        let smart = dictation?.smart ?? (provider == .gemini && settings.smartGeminiDictation)
        let clock = ContinuousClock()
        let started = clock.now
        func ms(_ duration: Duration) -> Int { Int(duration / .milliseconds(1)) }
        let heard = try await Self.heard(
            recording: { [self] in
                try await transcribeRecording(audioURL: audioURL, durationSeconds: durationSeconds, upload: dictation?.upload,
                                              provider: provider, smart: smart)
            },
            stream: dictation?.stream.map { live -> @Sendable () async throws -> String in { try await live.finish(timeout: 4) } },
            provider: provider, smart: smart)
        if smart {
            let transcript = AssemblyAIClient.Transcript(text: heard.text, words: [], model: heard.model,
                                                         audioSeconds: durationSeconds, language: heard.language)
            let result = try Self.smartResult(transcript, context: context, replacements: DictionaryStore().replacementRules())
            // Smart edits in the transcription itself. Never replay audio
            // or resurrect words the speaker cleared to manufacture a draft.
            if !result.clearedByVoice { await onHeard?(result.cleanedTranscript) }
            return result
        }
        let body = context.withoutStopPhrase(heard.text, recordingProvider: provider)
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // The coordinator classifies silence vs dropped-transcript by energy.
            throw TranscriptionError.emptyTranscript
        }
        Log.transcription.notice("timing: transcript \(ms(clock.now - started))ms (\(heard.model, privacy: .public)), \(String(format: "%.1f", durationSeconds), privacy: .public)s audio")
        var transcript = TranscriptionResult(rawTranscript: body, cleanedTranscript: body, modelID: heard.model)
        transcript.language = heard.language
        let written = try await write(transcript, context: context, onHeard: onHeard)
        Log.transcription.notice("timing: key-up to text \(ms(clock.now - started))ms")
        return written
    }

    typealias Heard = (text: String, model: String, language: String?)

    /// Starting a recording job can incur a charge even if we cancel it later.
    static func heard(recording: () async throws -> Heard, stream: (@Sendable () async throws -> String)?,
                      provider: CloudProvider, smart: Bool = false) async throws -> Heard {
        try Task.checkCancellation()
        if let stream {
            let text = try? await stream()
            try Task.checkCancellation()
            // Smart can confirm an empty edit ("delete everything"). Don't undo it by replaying the audio.
            if let text, smart || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let model = provider == .assemblyAI ? AssemblyAIConfig.realtimeModel : GeminiLiveTranscription.model
                return (text, model, nil)
            }
            Log.transcription.notice("Live transcript unavailable or incomplete, using recording")
        }
        return try await recording()
    }

    /// The recording without its leading and trailing silence, as FLAC.
    /// Derived data, re-encoded from the CAF on any retry.
    private static func trimmedFLAC(_ audioURL: URL) throws -> Data {
        let file = try AVAudioFile(forReading: audioURL, commonFormat: .pcmFormatInt16, interleaved: true)
        let range = SpeechRange.speechRange(in: file)
        let flacURL = audioURL.deletingLastPathComponent().appendingPathComponent("audio.flac")
        let encoded = try FLACEncoder.encode(cafURL: audioURL, flacURL: flacURL, frameRange: range)
        defer { try? FileManager.default.removeItem(at: encoded.url) }
        return try Data(contentsOf: encoded.url)
    }

    /// The recording through pre-recorded transcription. AssemblyAI takes it
    /// as uploaded while it was recorded, or else trimmed, as FLAC; Gemini
    /// Transcribe 1 takes the FLAC with the language hint and the Dictionary.
    private func transcribeRecording(audioURL: URL, durationSeconds: Double, upload: RecordingUpload?,
                                     provider: CloudProvider, smart: Bool) async throws -> Heard {
        let language = settings.dictationLanguage
        let deadline = TimeoutPolicy.transcriptDeadline(audioDuration: durationSeconds)
        let flac: @Sendable () throws -> Data = { try Self.trimmedFLAC(audioURL) }
        // Leave recovery queued until approval, even if decoding would fail.
        // The clients check again at the network boundary.
        switch provider {
        case .gemini:
            guard clients.gemini.hasKey else { throw TranscriptionError.approvalRequired }
            let request = GeminiTranscribeRequest(languageCodes: GeminiLanguage.codes(for: language),
                                                  vocabulary: DictionaryStore().sanitizedVocabulary(), smart: smart)
            let transcript = try await withTransientRetry { [clients] in
                try await clients.gemini.transcribe(audio: try flac(), seconds: durationSeconds, request: request,
                                                    deadline: deadline, stage: .transcribe)
            }
            return (transcript.text, transcript.model, transcript.language)
        case .assemblyAI:
            guard clients.assemblyAI.hasKey else { throw TranscriptionError.approvalRequired }
            let request = AssemblyAIClient.TranscriptRequest(
                speechModels: language.streams
                    ? [AssemblyAIConfig.transcribeModel, AssemblyAIConfig.fallbackModel] : [AssemblyAIConfig.fallbackModel],
                languageCode: language.code)
            let transcript = try await withTransientRetry { [clients] in
                // The FLAC goes up when there's no streamed upload, or when that one stalls or fails.
                if let upload {
                    return try await clients.assemblyAI.transcribe(streamed: upload, flac: flac, request: request,
                                                                   deadline: deadline, stage: .transcribe)
                }
                return try await clients.assemblyAI.transcribe(audio: try flac(), request: request, deadline: deadline,
                                                               stage: .transcribe)
            }
            return (transcript.text, transcript.model, transcript.language)
        }
    }

    static func smartResult(_ transcript: AssemblyAIClient.Transcript, context: DictationContext,
                            replacements: [ReplacementEngine.Rule]) throws -> TranscriptionResult {
        if transcript.model == GeminiLiveTranscription.model, transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var result = TranscriptionResult(rawTranscript: "", cleanedTranscript: "", modelID: transcript.model)
            result.clearedByVoice = true
            return result
        }
        let body = context.withoutStopPhrase(transcript.text, recordingProvider: .gemini)
        let language = transcript.language ?? SettingsStore().dictationLanguage.code ?? detectedLanguage(body)
        let prose = Tidy.isEnglish(language) ? DictationBoundaries.repair(body) : body
        let distinct = ReplacementEngine.distinctForms(replacements, in: body)
        let text = ReplacementEngine.apply(Self.rules(replacements, sparing: body),
                                           to: prose.trimmingCharacters(in: .whitespacesAndNewlines), distinct: distinct)
        guard !text.isEmpty else { throw TranscriptionError.emptyTranscript }
        var result = TranscriptionResult(rawTranscript: body, cleanedTranscript: text, modelID: transcript.model)
        result.language = transcript.language
        return result
    }

    /// Apply writing rules, keeping a tidied transcript if the writer fails.
    public func write(_ transcript: TranscriptionResult, context: DictationContext) async throws -> TranscriptionResult {
        try await write(transcript, context: context, onHeard: nil)
    }

    public func write(_ transcript: TranscriptionResult, context: DictationContext,
                      onHeard: (@MainActor @Sendable (String) -> Void)?) async throws -> TranscriptionResult {
        try await write(transcript, context: context, onHeard: onHeard) { provider in
            guard provider == .gemini ? clients.gemini.hasKey : clients.assemblyAI.hasKey else { return nil }
            let client = clients[provider]
            return { prompt, model, deadline in
                try await client.write(prompt: prompt, model: model, deadline: deadline)
            }
        }
    }

    typealias Writer = @Sendable (String, String, TimeInterval) async throws -> (text: String, start: LineStart)

    func write(_ transcript: TranscriptionResult, context: DictationContext, onHeard publishDraft: (@MainActor @Sendable (String) -> Void)?,
               writerFor: (CloudProvider) -> Writer?) async throws -> TranscriptionResult {
        let rules = DictionaryStore().replacementRules()
        let original = transcript.cleanedTranscript
        guard !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TranscriptionError.emptyTranscript }
        let provider = settings.cloudProvider
        let typed = transcript.modelID == "typed"
        let cleanup = typed || settings.dictationCleanupEnabled
        let style = cleanup ? settings.tidyStyle : .asSpoken
        // Typed text has no audio to transcribe. A missing key must not turn
        // the selected cloud writer into a local edit of the user's draft.
        let usesWriter = typed ? provider != .gemini || settings.geminiConfig.dictation != .smart : cleanup
        let writer = usesWriter ? writerFor(provider) : nil
        if typed && usesWriter && writer == nil { throw TranscriptionError.auth }
        // Without a Writer, insert the final text directly. Offering a draft
        // would delay insertion and require an unnecessary field swap.
        let onHeard = writer == nil ? nil : publishDraft
        let writing = writer != nil
        let draftForms = typed ? [] : ReplacementEngine.distinctForms(rules, in: original)
        if !typed { await onHeard?(ReplacementEngine.apply(rules, to: original, distinct: draftForms)) }
        let screen = settings.screenContextEnabled ? context.screen : nil
        let needsScreen = writing || (style != .asSpoken && PromptV1.needsSpellingScreen(original))
        if needsScreen, let screen {
            let asked = ContinuousClock.now
            await screen.settle()
            let waited = ContinuousClock.now - asked
            if waited > .milliseconds(5) {
                Log.transcription.notice("timing: waited \(Int(waited / .milliseconds(1)), privacy: .public)ms for a screen read")
            }
        }
        let (raw, resolved) = PromptV1.resolvedSpellings(original, shown: needsScreen ? screen?.texts ?? [] : [])
        let distinct = typed || raw == original ? draftForms : ReplacementEngine.distinctForms(rules, in: raw)
        let protected = resolved + distinct
        let heardLanguage = transcript.language.map(Self.baseLanguage) ?? settings.dictationLanguage.code
            ?? Self.detectedLanguage(raw)
        let checkSpeech = !typed && context.outputScript == .native && Tidy.isEnglish(heardLanguage)
        let prose = checkSpeech ? DictationBoundaries.repair(raw) : raw
        var questionContinues: Bool {
            context.focusedField?.surroundingText?.after.contains(#/^[^.!?\n]*\?/#) == true
        }
        var retainedSpellings = Set<String>()
        func tidied(notice: String?, continuation: String? = nil) throws -> TranscriptionResult {
            // A typed draft already exists in the app. Never overwrite it with a fallback.
            if typed && usesWriter { throw TranscriptionError.safetyBlocked }
            let language = heardLanguage
            let keepNotes = !writing && style == .asSpoken
            let text = continuation ?? (keepNotes ? original : (checkSpeech && style != .asSpoken ? DictationBoundaries.correcting(prose) : raw))
            let spelled = keepNotes ? [] : resolved
            let terms = DictionaryStore().entries().map(\.term)
            // Dictionary names spelled another way ("Stacy" for "Stacey") take the Dictionary's spelling.
            let layout = checkSpeech && style != .asSpoken ? DictationBoundaries.renderingBreaks(text) : text
            let spoken = Tidy.spoken(layout, style: style, language: language)
            let replaced = ReplacementEngine.apply(rules, to: spoken, protected: spelled, distinct: keepNotes ? draftForms : distinct)
            var protectedRanges = ReplacementEngine.protectedRanges(keepNotes ? draftForms : protected, in: replaced)
            // A rejected answer can veto a guess, never supply a replacement.
            if !retainedSpellings.isEmpty {
                for word in replaced.matches(of: #/\p{L}+/#) where retainedSpellings.contains(word.0.lowercased()) {
                    protectedRanges.append(word.range)
                }
            }
            let corrected = SoundAlikeSpelling.apply(terms, to: replaced, language: language ?? "en", protected: protectedRanges)
            var result = transcript
            result.cleanedTranscript = Tidy.styled(corrected, style: style, language: language)
            if checkSpeech, style != .asSpoken, !raw.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?"),
               result.cleanedTranscript.hasSuffix("?"), questionContinues {
                result.cleanedTranscript.removeLast()
            }
            result.notice = notice
            guard !result.cleanedTranscript.isEmpty else { throw TranscriptionError.emptyTranscript }
            return result
        }
        guard let writer else {
            return try tidied(notice: usesWriter ? "Used transcript: no approved \(provider.displayName) key for writing" : nil)
        }
        let model = settings.writingModel(for: provider)
        let neutral = checkSpeech && settings.neutralVoice
        let prompt = dictationPrompt(context: context, transcript: prose, distinct: distinct)
        do {
            // Luna answers in about 1 s (p90 under 2 s on the eval). A second
            // attempt starts after 5 s or a lost connection, and the tidied
            // transcript goes in once both have had 15 s.
            let attempt: @Sendable () async throws -> (text: String, start: LineStart) = {
                try await writer(prompt, model, 15)
            }
            var (written, start) = try await AssemblyAIClient.firstSuccess(retryAfter: 5, first: attempt, retry: attempt)
            let before = context.focusedField?.surroundingText?.before ?? ""
            let activeRules = Self.rules(rules, sparing: original)
            let vocabulary = DictionaryStore().sanitizedVocabulary()
            func fieldTranscript(_ answer: String) -> String {
                guard checkSpeech, !vocabulary.isEmpty else { return raw }
                retainedSpellings.formUnion(answer.matches(of: #/\p{L}+/#).map { $0.0.lowercased() })
                guard !before.isEmpty else { return raw }
                // Keep the paid field retry decision unchanged. The local
                // writer guard below checks mixed forms independently.
                let ranges = ReplacementEngine.protectedRanges(resolved, in: raw)
                return SoundAlikeSpelling.apply(vocabulary, to: raw, language: "en", protected: ranges, matching: answer)
            }
            // The field's text changed what was said: ask once more without it,
            // and keep that answer only when it doesn't do the same. When it
            // does, or fails, neither answer is what was said, so the
            // transcript goes in tidied.
            // The answer without the field keeps the first answer's line start:
            // only the field-aware prompt could judge it.
            let first = ValidationGate.stripArtifacts(written)
            if ValidationGate.writesAgainWithoutField(first, before: before,
                                                      transcript: fieldTranscript(first), outputScript: context.outputScript,
                                                      rules: activeRules, hasResolvedSpelling: !resolved.isEmpty) {
                let again = try await writer(dictationPrompt(context: context, transcript: prose, field: false, distinct: distinct), model, 8)
                try Task.checkCancellation()
                let second = ValidationGate.stripArtifacts(again.text)
                guard ValidationGate.acceptedWithoutField(again.text, before: before, transcript: fieldTranscript(second),
                                                           outputScript: context.outputScript, rules: activeRules,
                                                           hasResolvedSpelling: !resolved.isEmpty) else {
                    var fallback = try tidied(notice: Self.changedNotice)
                    // Both answers can be the exact local Dictionary edit.
                    // Keep the fallback and retry policy, but don't warn about it.
                    if checkSpeech, first == second, first == fallback.cleanedTranscript, first != raw,
                       first == ReplacementEngine.apply(activeRules, to: raw, protected: resolved, distinct: distinct) {
                        fallback.notice = nil
                    }
                    return fallback
                }
                Log.transcription.info("writer: written again without the field")
                written = again.text
                if again.start != .sameLine { start = again.start }
            }
            try Task.checkCancellation()
            // A Dictionary term the writer put in place of a word it doesn't sound like goes back to the word.
            guard let guarded = DictionaryTermGuard.apply(ValidationGate.stripArtifacts(written), transcript: raw,
                                                          terms: vocabulary, protected: resolved, distinct: distinct) else {
                return try tidied(notice: Self.changedNotice)
            }
            let candidate = checkSpeech ? DictationBoundaries.repair(guarded) : guarded
            let unechoed = ValidationGate.droppingEcho(candidate, before: before, transcript: raw, start: start)
            let expected = before.isEmpty ? prose : ValidationGate.droppingEcho(prose, before: before, transcript: raw, start: start)
            func droppingFallbackEcho(_ full: String) -> String {
                let suffix = ValidationGate.droppingEcho(full, before: before, transcript: raw, start: start)
                // A separate correction may have rewritten the repeated field prefix.
                guard suffix == full, !distinct.isEmpty else { return suffix }
                let field = ReplacementEngine.apply(rules, to: before, protected: resolved, distinct: distinct)
                let said = ReplacementEngine.apply(rules, to: raw, protected: resolved, distinct: distinct)
                return ValidationGate.droppingEcho(full, before: field, transcript: said, start: start)
            }
            if checkSpeech && !unechoed.isEmpty {
                // Compare the same span on both sides. A restart may already
                // have been shortened by the writer or by droppingEcho.
                // A restart can hide the first verb of “Call Priya, no wait,
                // call Arun”. Restore only the spoken prefix for comparison.
                let restore = expected != prose && prose.hasSuffix(expected) && DictationBoundaries.correcting(prose) != prose
                var comparison = unechoed
                if restore {
                    let prefix = prose.dropLast(expected.count)
                    if let last = prefix.last, let first = unechoed.first,
                       last.isLetter || last.isNumber, first.isLetter || first.isNumber {
                        comparison = " " + comparison
                    }
                    comparison = String(prefix) + comparison
                }
                // Compare the same list layout we insert. A spoken “Three,”
                // after item 2 is a marker, not a quantity the writer lost.
                let heard = ValidationGate.restoringListNumber(restore ? prose : expected, before: before, transcript: raw)
                let proposed = ValidationGate.restoringListNumber(comparison, before: before, transcript: raw)
                let correction = original == heard && candidate == unechoed && candidate == proposed
                    ? DictationBoundaries.markedCorrection(original, candidate: candidate) : nil
                // An exact copy of our resolved spelling didn't remove the
                // spoken note itself. Any other edit still faces the original.
                let source = !draftForms.isEmpty && candidate == raw ? raw : original
                if DictationBoundaries.requiresTranscript(source, candidate: candidate, before: before)
                    || !(correction ?? DictationBoundaries.accepts(proposed, heard: heard, questionContinues: questionContinues,
                                                                  rules: activeRules, terms: vocabulary, protected: resolved, distinct: distinct)) {
                    // The repeated verb can identify a correction. Remove it
                    // after resolving the name but before adding bullets.
                    if style == .lists, expected != prose {
                        let continuation = ValidationGate.droppingEcho(DictationBoundaries.correcting(prose), before: before,
                                                                       transcript: raw, start: start)
                        return try tidied(notice: Self.changedNotice, continuation: continuation)
                    }
                    var fallback = try tidied(notice: Self.changedNotice)
                    if expected != prose {
                        fallback.cleanedTranscript = droppingFallbackEcho(fallback.cleanedTranscript)
                        // A repeated field prefix can leave identical continuations.
                        // Keep the transcript result without claiming the words changed.
                        if fallback.cleanedTranscript == unechoed { fallback.notice = nil }
                    }
                    return fallback
                }
            }
            let continued = ValidationGate.continuingSentence(unechoed.trimmingCharacters(in: .whitespacesAndNewlines), before: before)
            let numbered = ValidationGate.restoringListNumber(continued, before: before, transcript: raw)
            // After the email layout: a spoken "new line" wins over it.
            let text = ValidationGate.keepingSpokenLineBreaks(EmailLayout.apply(numbered, customRules: settings.customWritingRules),
                                                              transcript: raw)
            // "" is the writer's no-speech answer; an answer that was only
            // artifacts ("CLEAN:") is a writer failure, tidied below.
            if text.isEmpty {
                if written.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw TranscriptionError.emptyTranscript }
                throw TranscriptionError.network("blank_answer")
            }
            var result = TranscriptionResult(rawTranscript: transcript.rawTranscript,
                                             cleanedTranscript: ReplacementEngine.apply(activeRules, to: text, protected: resolved, distinct: distinct),
                                             modelID: "\(transcript.modelID)+\(model)/writing-rules")
            if !checkSpeech, !distinct.isEmpty {
                // Either side can transliterate to the other. Only compare
                // pairs that remain distinguishable in the requested script.
                let forms = context.outputScript == .roman ? ReplacementEngine.distinctForms(rules.filter {
                    !$0.wrong.contains(#/[\p{L}--\p{Latin}]/#) && !$0.right.contains(#/[\p{L}--\p{Latin}]/#)
                }, in: raw) : distinct
                let mapped = ReplacementEngine.apply(activeRules, to: expected, protected: resolved, distinct: distinct)
                let kept = ReplacementEngine.mentions(forms, in: result.cleanedTranscript)
                if kept != ReplacementEngine.mentions(forms, in: mapped) {
                    // A speaker can retract the opening instruction. Accept
                    // only the exact remaining clause after an explicit cue.
                    let correction = mapped.trimmingCharacters(in: .whitespacesAndNewlines)
                        .firstMatch(of: #/^[^,;.!?\n]+,\s*(?i:no wait|இல்லை),\s*(.+)$/#)
                    guard let correction, correction.1.trimmingCharacters(in: .whitespacesAndNewlines) == result.cleanedTranscript,
                          !kept.isEmpty else {
                        // Strip the prefix before adding bullets, but after
                        // sentence or message casing so the suffix stays mid-line.
                        if style == .lists { return try tidied(notice: Self.changedNotice, continuation: expected) }
                        var fallback = try tidied(notice: Self.changedNotice)
                        if expected != prose {
                            fallback.cleanedTranscript = droppingFallbackEcho(fallback.cleanedTranscript)
                        }
                        return fallback
                    }
                }
            }
            if result.cleanedTranscript != guarded,
               !DictionaryTermGuard.preservesSpellings(resolved, in: result.cleanedTranscript, transcript: raw) {
                return try tidied(notice: Self.changedNotice)
            }
            result.lineStart = ValidationGate.checkedStart(start, text: text, before: before,
                                                           transcript: raw, customRules: settings.customWritingRules)
            // A wrapper removed by stripArtifacts may have been a quote or code fence.
            if neutral, ValidationGate.stripArtifacts(written) == written.trimmingCharacters(in: .whitespacesAndNewlines) {
                let names = PromptV1.spelledWords(original).flatMap { [$0.word, $0.spelled].compactMap { $0 } }
                let terms = DictionaryStore().entries().map(\.term)
                result.cleanedTranscript = NeutralVoice.apply(to: result.cleanedTranscript, protected: protected + names + terms)
            }
            return result
        } catch TranscriptionError.emptyTranscript {
            throw TranscriptionError.emptyTranscript
        } catch {
            try Task.checkCancellation()
            if typed { throw error }
            Log.transcription.error("Writing rules skipped: \(String(describing: error), privacy: .public)")
            return try tidied(notice: Self.notice(for: error, provider: provider))
        }
    }

    /// The Dictionary's rules without those that would undo a word the
    /// speaker spelled out in `transcript`. Kept as spelled: a spelling the
    /// code works out ("Smith, with a Y" is "Smyth": no rule turns "Smyth"
    /// back), a word heard spelled already ("Smyth, with a Y"), and a
    /// lowercase note ("kiran, with a lowercase k"). When the writer works the
    /// spelling out ("Chris, with a K" may be "Kris"), the answer's spelling
    /// is unknown, so no rule may write the heard word ("Kris" → "Chris").
    /// Possessives count by their base word, on either side and with either
    /// apostrophe.
    static func rules(_ rules: [ReplacementEngine.Rule], sparing transcript: String) -> [ReplacementEngine.Rule] {
        func base(_ word: String) -> String {
            let word = word.lowercased()
            return word.hasSuffix("'s") || word.hasSuffix("’s") ? String(word.dropLast(2)) : word
        }
        var spelled = Set<String>(), workedOut = Set<String>()
        for note in PromptV1.spelledWords(transcript) {
            if let word = note.spelled ?? note.word { spelled.insert(base(word)) }
            if note.spelled == nil, let word = note.word { workedOut.insert(base(word)) }
        }
        return rules.filter { !spelled.contains(base($0.wrong)) && !workedOut.contains(base($0.right)) }
    }

    /// The pill's note when the writer changed what was said or how a name was spelled.
    static let changedNotice = "Used transcript: the writer changed what you said"

    /// "en" of "en-US": the tidying rules go by language, not region.
    private static func detectedLanguage(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.5 else { return nil }
        return String(best.key.rawValue.prefix(2))
    }

    static func baseLanguage(_ code: String) -> String {
        String(code.split(separator: "-").first ?? Substring(code)).lowercased()
    }

    /// Describes the result, not whether a host accepted it. Also used in History.
    static func notice(for error: Error, provider: CloudProvider) -> String {
        switch error as? TranscriptionError {
        case .noBalance where provider == .gemini: return "Used transcript: your Gemini project has no billing or credit"
        case .noBalance: return "Used transcript: writing needs an AssemblyAI balance"
        case .auth: return "Used transcript: \(provider.displayName) rejected the key"
        case .offline: return "Used transcript: offline"
        case .rateLimitedDaily, .rateLimitedTransient: return "Used transcript: \(provider.displayName) reached its limit"
        case .modelUnavailable: return "Used transcript: the writing model is unavailable"
        case .safetyBlocked: return "Used transcript: \(provider.displayName) blocked the rewrite"
        case .timeout: return "Used transcript: the writer timed out"
        default: return "Used transcript: the writing model didn't answer"
        }
    }

    func dictationPrompt(context: DictationContext, transcript: String, field: Bool = true, distinct: [String] = []) -> String {
        let dictionary = DictionaryStore()
        let mixed = ReplacementEngine.protectedRanges(distinct, in: transcript)
        let place = DictationPlace(appName: context.targetAppName,
                                   windowTitle: context.focusedField?.windowTitle,
                                   pageURL: context.focusedField?.pageURL)
        return PromptV1.dictationPrompt(
            vocabulary: dictionary.sanitizedVocabulary(),
            spellings: dictionary.spellings().filter { pair in
                mixed.isEmpty || pair.wrong.caseInsensitiveCompare(pair.right) == .orderedSame ||
                    !ReplacementEngine.protectedRanges([pair.wrong], in: transcript).contains { ReplacementEngine.conflicts($0, with: mixed) }
            },
            customRules: settings.customWritingRules, spelling: SpellingVariant.system.promptLine,
            screenText: settings.screenContextEnabled ? context.screen?.texts ?? [] : [],
            surroundingText: field ? context.focusedField?.surroundingText : nil,
            place: place,
            outputScript: context.outputScript,
            transcript: transcript
        )
    }

    /// One silent retry for transient failures; a per-minute throttle is
    /// waited out once when it names a short wait.
    private func withTransientRetry<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as TranscriptionError {
            switch error {
            // Not a timeout: the job may still finish, and another would bill again.
            case .network:
                Log.transcription.notice("retrying after \(String(describing: error), privacy: .public)")
                try await Task.sleep(nanoseconds: 500_000_000)
                return try await body()
            case .rateLimitedTransient(let retryAfter):
                let wait = retryAfter ?? TimeoutPolicy.rateLimitWait
                guard wait >= 0, wait <= TimeoutPolicy.rateLimitWait else { throw error }
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                return try await body()
            default:
                throw error
            }
        }
    }
}
