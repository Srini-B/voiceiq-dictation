import AVFoundation
import Foundation
import VoiceIQBridge
import VoiceIQSpeech

/// The dictation pipeline, on the provider Settings picks
/// (`SettingsStore.cloudProvider`), read at each dictation.
///
///   AssemblyAI: microphone → recording → at key-up, pre-recorded STT-3.7
///   (Universal-2 for languages STT-3.7 lacks) → the writing model on the
///   LLM Gateway writes it by the writing rules, the Dictionary and any
///   screen text → ReplacementEngine → inserted text.
///
///   Gemini: microphone → recording → at key-up, Gemini Transcribe 1 with the
///   Dictionary as custom vocabulary → Gemini 3.8 Flash writes it the same
///   way. Or, with "Transcription alone", Gemini Transcribe 1 alone.
///
/// With AssemblyAI and a language STT-3.7 Realtime covers (not Detect), the
/// dictation also streams while the user speaks; its transcript is the draft
/// the field shows until the written text replaces it, and what the writer
/// gets when the recording can't be transcribed in time. Gemini doesn't
/// stream; its transcript is the draft once it is in.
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
        guard settings.cloudProvider == .assemblyAI, let key = KeychainStore.loadAPIKey(for: .assemblyAI) else { return nil }
        let language = settings.dictationLanguage
        // Not with Detect: the stream writes Tamil and other languages it
        // lacks in another script (#280), while the recording's language
        // detection sends them to Universal-2.
        let stream = language.streams ? language.code.map { RealtimeTranscription(apiKey: key, languageCode: $0) } : nil
        return LiveDictation(stream: stream, upload: RecordingUpload(apiKey: key))
    }

    /// Not when the writer won't run: On device dictation with writing Off.
    /// Only AssemblyAI keeps a connection warm; each Gemini call opens its own.
    public func warmUpWriter() {
        guard settings.cloudProvider == .assemblyAI,
              !(settings.localTranscriptionEnabled && settings.cleanupSource == .none) else { return }
        Task { [clients] in await clients.assemblyAI.warmUpWriter() }
    }

    public func warmUpTranscriber() {
        guard settings.cloudProvider == .assemblyAI else { return }
        Task { [clients] in await clients.assemblyAI.warmUpTranscriber() }
    }

    public func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
        try await transcribe(audioURL: audioURL, durationSeconds: durationSeconds, context: context, live: nil, onHeard: nil)
    }

    public func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext,
                           live: LiveDictation?,
                           onHeard: (@Sendable (String) -> Void)?) async throws -> TranscriptionResult {
        let provider = settings.cloudProvider
        // A stream opened for AssemblyAI before the provider changed is dropped.
        let dictation = provider == .assemblyAI ? live : nil
        if provider != .assemblyAI { live?.cancel() }
        if provider == .gemini, settings.geminiConfig.dictation == .smart {
            return try await smartTranscription(audioURL: audioURL, durationSeconds: durationSeconds, context: context)
        }
        let clock = ContinuousClock()
        let started = clock.now
        func ms(_ duration: Duration) -> Int { Int(duration / .milliseconds(1)) }
        // The field shows a transcript while the writing model rewrites it
        // (`write` below: with a key, a transcript heard in the cloud always
        // goes to the writer).
        let showsDraft = onHeard != nil && KeychainStore.loadAPIKey() != nil
        func show(_ text: String) {
            guard showsDraft else { return }
            onHeard?(ReplacementEngine.apply(DictionaryStore().replacementRules(), to: text))
        }
        let heard = try await Self.heard(
            recording: { [self] in
                try await transcribeRecording(audioURL: audioURL, durationSeconds: durationSeconds, upload: dictation?.upload,
                                              provider: provider)
            },
            stream: dictation?.stream.map { live -> @Sendable () async throws -> String in { try await live.finish() } },
            overStream: TimeoutPolicy.recordingOverStream(audioDuration: durationSeconds),
            onStream: { text in
                Log.transcription.notice("timing: streamed draft \(ms(clock.now - started))ms")
                let draft = context.withoutStopPhrase(text)
                if !draft.isEmpty { show(draft) }
            })
        let body = context.withoutStopPhrase(heard.text)
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // The coordinator classifies silence vs dropped-transcript by energy.
            throw TranscriptionError.emptyTranscript
        }
        Log.transcription.notice("timing: transcript \(ms(clock.now - started))ms (\(heard.model, privacy: .public)), \(String(format: "%.1f", durationSeconds), privacy: .public)s audio")
        var transcript = TranscriptionResult(rawTranscript: body, cleanedTranscript: body, modelID: heard.model)
        transcript.language = heard.language
        // Without a stream (Detect, Universal-2's languages, a failed stream)
        // the recording's transcript is the draft.
        let written = try await write(transcript, context: context, onHeard: heard.streamed ? nil : onHeard)
        Log.transcription.notice("timing: key-up to text \(ms(clock.now - started))ms")
        return written
    }

    /// The transcript the writer gets: the recording's, through pre-recorded
    /// STT-3.7, which hears names and formatting better than the stream
    /// (cyron, 2026-12-04). It starts at once, alongside the end of `stream`,
    /// the realtime transcript when the dictation streamed. That one only
    /// gives the field its draft meanwhile (`onStream`), when it ends before
    /// the recording's, and stands in when the recording fails or isn't in
    /// within `overStream` of key-up. A recording
    /// with no speech is no speech, whatever the stream made of it.
    /// `streamed` says whether `onStream` showed a draft.
    static func heard(recording: @escaping @Sendable () async throws -> Heard,
                      stream: (@Sendable () async throws -> String)?, overStream: TimeInterval,
                      onStream: (String) -> Void) async throws -> (text: String, model: String, streamed: Bool, language: String?) {
        let started = ContinuousClock.now
        let job = Task { try await recording() }
        // Whichever ends first: the recording (true) or the stream (false).
        let (ends, ended) = AsyncStream.makeStream(of: Bool.self)
        let watcher = Task { _ = try? await job.value; ended.yield(true) }
        let streaming = stream.map { stream in
            Task { () -> String? in
                defer { ended.yield(false) }
                do { return try await stream() } catch {
                    Log.transcription.notice("realtime transcript unavailable (\(String(describing: error), privacy: .public))")
                    return nil
                }
            }
        }
        defer { job.cancel(); watcher.cancel(); streaming?.cancel() }
        // Waiting on a task doesn't pass a cancel (Esc) on to it.
        let transcribed: @Sendable () async throws -> Heard = {
            try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
        }
        var streamed: String?
        if let streaming {
            var first = true
            for await recordingFirst in ends { first = recordingFirst; break }
            try Task.checkCancellation()
            if first {
                // The recording is in before the stream: no draft, unless the stream must stand in.
                do {
                    let heard = try await transcribed()
                    return (heard.text, heard.model, false, heard.language)
                } catch {
                    try Task.checkCancellation()
                    if (error as? TranscriptionError) == .emptyTranscript { throw error }
                    // Esc while it waits ends the wait and the stream, and shows no draft.
                    let text = await withTaskCancellationHandler { await streaming.value } onCancel: { streaming.cancel() }
                    try Task.checkCancellation()
                    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw error }
                    Log.transcription.notice("recording not transcribed (\(String(describing: error), privacy: .public)), writing from the stream")
                    onStream(text)
                    return (text, AssemblyAIConfig.realtimeModel, true, nil)
                }
            }
            if let text = await streaming.value, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                streamed = text
                onStream(text)
            }
        }
        guard let streamed else {
            let heard = try await transcribed()
            return (heard.text, heard.model, false, heard.language)
        }
        do {
            // The wait counts from key-up, not from the stream's end.
            let left = overStream - (ContinuousClock.now - started) / .seconds(1)
            let heard = try await AssemblyAIClient.withDeadline(seconds: left, transcribed)
            return (heard.text, heard.model, true, heard.language)
        } catch {
            try Task.checkCancellation()
            if (error as? TranscriptionError) == .emptyTranscript { throw error }
            Log.transcription.notice("recording not transcribed (\(String(describing: error), privacy: .public)), writing from the stream")
            return (streamed, AssemblyAIConfig.realtimeModel, true, nil)
        }
    }

    /// A recording's transcript, the model that made it, and the language
    /// it was heard in when the service said.
    typealias Heard = (text: String, model: String, language: String?)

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
                                     provider: CloudProvider) async throws -> Heard {
        let language = settings.dictationLanguage
        let deadline = TimeoutPolicy.transcriptDeadline(audioDuration: durationSeconds)
        let flac: @Sendable () throws -> Data = { try Self.trimmedFLAC(audioURL) }
        switch provider {
        case .gemini:
            let request = GeminiTranscribeRequest(languageCodes: GeminiLanguage.codes(for: language),
                                                  vocabulary: DictionaryStore().sanitizedVocabulary())
            let transcript = try await withTransientRetry { [clients] in
                try await clients.gemini.transcribe(audio: try flac(), seconds: durationSeconds, request: request,
                                                    deadline: deadline, stage: .transcribe)
            }
            return (transcript.text, transcript.model, transcript.language)
        case .assemblyAI:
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

    /// Gemini Transcribe 1's Smart transcription as the whole dictation: one
    /// request writes it (fillers out, spoken corrections and edits applied,
    /// lists and numbers formatted), then the Dictionary's replacement rules
    /// apply. No draft: nothing is shown before the text itself.
    private func smartTranscription(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
        let request = GeminiTranscribeRequest(languageCodes: GeminiLanguage.codes(for: settings.dictationLanguage),
                                              vocabulary: DictionaryStore().sanitizedVocabulary(), smart: true)
        let deadline = TimeoutPolicy.transcriptDeadline(audioDuration: durationSeconds)
        let transcript = try await withTransientRetry { [clients] in
            try await clients.gemini.transcribe(audio: try Self.trimmedFLAC(audioURL), seconds: durationSeconds,
                                                request: request, deadline: deadline, stage: .transcribe)
        }
        return try Self.smartResult(transcript, context: context, replacements: DictionaryStore().replacementRules())
    }

    static func smartResult(_ transcript: AssemblyAIClient.Transcript, context: DictationContext,
                            replacements: [ReplacementEngine.Rule]) throws -> TranscriptionResult {
        let body = context.withoutStopPhrase(transcript.text)
        let text = ReplacementEngine.apply(Self.rules(replacements, sparing: body),
                                           to: body.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !text.isEmpty else { throw TranscriptionError.emptyTranscript }
        var result = TranscriptionResult(rawTranscript: body, cleanedTranscript: text, modelID: transcript.model)
        result.language = transcript.language
        return result
    }

    /// Writes a transcript, from the cloud provider or the on-device model. With writing
    /// Off it is tidied on the device in the chosen style (`Tidy`), and one
    /// left with no words (only "um" and "uh") is an empty dictation. With a
    /// key stored, the writing model writes it by the writing rules; when that
    /// fails (no gateway balance, offline, a refusal) it is tidied on the
    /// device instead and the result carries a note for the pill. The
    /// dictionary's replacement rules and sound-alike spellings apply on every
    /// path; the writing model gets the transcript as heard and the
    /// replacements apply after.
    public func write(_ transcript: TranscriptionResult, context: DictationContext) async throws -> TranscriptionResult {
        try await write(transcript, context: context, onHeard: nil)
    }

    public func write(_ transcript: TranscriptionResult, context: DictationContext,
                      onHeard: (@Sendable (String) -> Void)?) async throws -> TranscriptionResult {
        try await write(transcript, context: context, onHeard: onHeard) { provider in
            guard KeychainStore.loadAPIKey(for: provider) != nil else { return nil }
            let client = clients[provider]
            return { prompt, model, deadline in
                try await client.write(prompt: prompt, model: model, deadline: deadline)
            }
        }
    }

    typealias Writer = @Sendable (String, String, TimeInterval) async throws -> (text: String, start: LineStart)

    func write(_ transcript: TranscriptionResult, context: DictationContext, onHeard: (@Sendable (String) -> Void)?,
               writerFor: (CloudProvider) -> Writer?) async throws -> TranscriptionResult {
        let rules = DictionaryStore().replacementRules()
        let original = transcript.cleanedTranscript
        guard !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TranscriptionError.emptyTranscript }
        let heardInCloud = ["assemblyai", "universal", GeminiConfig.transcribeModel].contains { transcript.modelID.hasPrefix($0) }
        let style = settings.tidyStyle
        let provider = settings.cloudProvider
        let typed = transcript.modelID == "typed"
        let cloudText = typed && !settings.localTranscriptionEnabled
        let usesWriter: Bool
        if cloudText {
            usesWriter = provider != .gemini || settings.geminiConfig.dictation != .smart
        } else {
            usesWriter = heardInCloud || settings.cleanupSource != .none
        }
        let writer = usesWriter ? writerFor(provider) : nil
        if typed && usesWriter && writer == nil { throw TranscriptionError.auth }
        let writing = writer != nil
        if writing { onHeard?(ReplacementEngine.apply(rules, to: original)) }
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
        let (raw, protected) = PromptV1.resolvedSpellings(original, shown: needsScreen ? screen?.texts ?? [] : [])
        func tidied(notice: String?) throws -> TranscriptionResult {
            // A typed draft already exists in the app. Never overwrite it with a fallback.
            if typed && usesWriter { throw TranscriptionError.safetyBlocked }
            // The language the transcript was heard in: as the provider
            // detected it, else its setting, or the on-device model's ("um" is
            // a word in Portuguese).
            let local = settings.localSpeechLanguage
            let language = cloudText ? settings.dictationLanguage.code ?? LocalSpeechLanguage.detected(in: raw)
                : heardInCloud ? transcript.language.map(Self.baseLanguage) ?? settings.dictationLanguage.code
                : local == .detect ? LocalSpeechLanguage.detected(in: raw) : local.code
            let keepNotes = !writing && style == .asSpoken
            let text = keepNotes ? original : raw
            let spelled = keepNotes ? [] : protected
            let terms = DictionaryStore().entries().map(\.term)
            // Dictionary names spelled another way ("Stacy" for "Stacey") take the Dictionary's spelling.
            let spoken = Tidy.spoken(text, style: style, language: language)
            let replaced = ReplacementEngine.apply(rules, to: spoken, protected: spelled)
            let protectedRanges = ReplacementEngine.protectedRanges(spelled, in: replaced)
            let corrected = SoundAlikeSpelling.apply(terms, to: replaced, language: language ?? "en", protected: protectedRanges)
            var result = transcript
            result.cleanedTranscript = Tidy.styled(corrected, style: style, language: language)
            result.notice = notice
            guard !result.cleanedTranscript.isEmpty else { throw TranscriptionError.emptyTranscript }
            return result
        }
        guard let writer else { return try tidied(notice: nil) }
        let model = settings.writingModel(for: provider)
        let prompt = dictationPrompt(context: context, transcript: raw)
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
            // The field's text changed what was said: ask once more without it,
            // and keep that answer only when it doesn't do the same. When it
            // does, or fails, neither answer is what was said, so the
            // transcript goes in tidied.
            // The answer without the field keeps the first answer's line start:
            // only the field-aware prompt could judge it.
            if ValidationGate.writesAgainWithoutField(ValidationGate.stripArtifacts(written), before: before,
                                                      transcript: raw, outputScript: context.outputScript,
                                                      rules: activeRules, hasResolvedSpelling: !protected.isEmpty) {
                let again = try? await writer(dictationPrompt(context: context, transcript: raw, field: false), model, 8)
                try Task.checkCancellation()
                guard let again, ValidationGate.acceptedWithoutField(again.text, before: before, transcript: raw,
                                                                     outputScript: context.outputScript, rules: activeRules,
                                                                     hasResolvedSpelling: !protected.isEmpty) else {
                    Log.transcription.notice("writer: both answers changed what was said, inserted as heard")
                    return try tidied(notice: Self.changedNotice)
                }
                Log.transcription.info("writer: written again without the field")
                written = again.text
                if again.start != .sameLine { start = again.start }
            }
            try Task.checkCancellation()
            // A Dictionary term the writer put in place of a word it doesn't sound like goes back to the word.
            guard let guarded = DictionaryTermGuard.apply(ValidationGate.stripArtifacts(written), transcript: raw,
                                                          terms: DictionaryStore().sanitizedVocabulary(), protected: protected) else {
                return try tidied(notice: Self.changedNotice)
            }
            let unechoed = ValidationGate.droppingEcho(guarded, before: before, transcript: raw, start: start)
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
                                             cleanedTranscript: ReplacementEngine.apply(activeRules, to: text, protected: protected),
                                             modelID: "\(transcript.modelID)+\(model)/writing-rules")
            if result.cleanedTranscript != guarded,
               !DictionaryTermGuard.preservesSpellings(protected, in: result.cleanedTranscript, transcript: raw) {
                return try tidied(notice: Self.changedNotice)
            }
            result.lineStart = ValidationGate.checkedStart(start, text: text, before: before,
                                                           transcript: raw, customRules: settings.customWritingRules)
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
    static let changedNotice = "Inserted as heard: the writer changed what you said"

    /// "en" of "en-US": the tidying rules go by language, not region.
    static func baseLanguage(_ code: String) -> String {
        String(code.split(separator: "-").first ?? Substring(code)).lowercased()
    }

    /// The pill's note for a dictation that went in without the writing rules.
    static func notice(for error: Error, provider: CloudProvider) -> String {
        switch error as? TranscriptionError {
        case .noBalance where provider == .gemini: return "Inserted as heard: your Gemini project has no billing or credit"
        case .noBalance: return "Inserted as heard: writing needs an AssemblyAI balance"
        case .auth: return "Inserted as heard: \(provider.displayName) rejected the key"
        case .offline: return "Inserted as heard: offline"
        default: return "Inserted as heard: the writing model didn't answer"
        }
    }

    func dictationPrompt(context: DictationContext, transcript: String, field: Bool = true) -> String {
        let dictionary = DictionaryStore()
        let place = DictationPlace(appName: context.targetAppName,
                                   windowTitle: context.focusedField?.windowTitle,
                                   pageURL: context.focusedField?.pageURL)
        return PromptV1.dictationPrompt(
            vocabulary: dictionary.sanitizedVocabulary(), spellings: dictionary.spellings(),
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
