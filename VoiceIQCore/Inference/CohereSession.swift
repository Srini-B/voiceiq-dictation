import FluidAudio
import Foundation
import VoiceIQSpeech

/// Cohere Transcribe 2 and Transcribe 2 Nano through FluidAudio's
/// `CoherePipeline`: a Conformer encoder over 35 s windows and a greedy
/// decoder, told the dictation language.
actor CohereSession: LocalSpeechSession {
    private let model: LocalSpeechModel
    private let audioURL: URL
    private let options: LocalSpeechOptions
    private var loading: Task<CoherePipeline.LoadedModels, Error>?
    private var recognition: Task<LocalSpeechOutput?, Error>?
    private var models: CoherePipeline.LoadedModels?
    private var stopped = false

    init(model: LocalSpeechModel, audioURL: URL, options: LocalSpeechOptions) {
        self.model = model
        self.audioURL = audioURL
        self.options = options
    }

    func load(from directory: URL) async -> Bool {
        guard !stopped else { return false }
        let started = Date()
        let checkpoint: CohereAsrConfig.Model = model == .cohereTranscribe2 ? .transcribe2 : .transcribe2Nano
        let task = Task.detached(priority: .userInitiated) { () throws -> CoherePipeline.LoadedModels in
            try Task.checkCancellation()
            return try await CoherePipeline.loadModels(
                encoderDir: directory, decoderDir: directory, vocabDir: directory,
                model: checkpoint, encoderComputeUnits: DictationCompute.encoderUnits(for: checkpoint)
            )
        }
        loading = task
        do {
            let loaded = try await task.value
            loading = nil
            guard !stopped else { return false }
            models = loaded
            Log.transcription.notice("\(self.model.displayName, privacy: .public) cold load complete in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s, encoder=\(DictationCompute.label(DictationCompute.encoderUnits(for: checkpoint)), privacy: .public)")
            return true
        } catch {
            loading = nil
            Log.transcription.notice("\(self.model.displayName, privacy: .public) load failed; using cloud: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func transcribe(framesWritten: Int64) async -> LocalSpeechOutput? {
        guard !stopped, let models else { return nil }
        let audioURL = audioURL
        let options = options
        // Detect ("auto"), or a code Cohere lacks, lets the model detect the
        // language rather than force a wrong one.
        let language = CohereAsrConfig.Language(rawValue: String(options.language.prefix(2)))
        guard framesWritten > 0 else { return nil }
        // Detached: reading the file and Core ML run off this actor, so
        // `stop` can cancel while they work.
        let task = Task.detached(priority: .userInitiated) { () throws -> LocalSpeechOutput? in
            // Verbatim, as the earlier models were: the writing step or the
            // tidy-up decides what to drop. Five-minute pieces bound memory;
            // a word spoken across a piece boundary may be split.
            let pipeline = CoherePipeline()
            var texts: [String] = []
            try await SpeechAudio.forEachPiece(audioURL, frames: framesWritten) { samples in
                try Task.checkCancellation()
                var result = try await pipeline.transcribeLong(
                    audio: samples, models: models, language: language, transcriptMode: .verbatim
                )
                // A 35 s window holds at most 251 tokens; fast speech fills
                // them and the rest of the window is lost. Such a piece is
                // decoded again in chunks of at most 20 s cut at pauses.
                if result.cappedWindows > 0 {
                    try Task.checkCancellation()
                    result = try await pipeline.transcribeLong(
                        audio: samples, models: models, language: language, transcriptMode: .verbatim,
                        chunking: .pauseAligned(maxSeconds: 20)
                    )
                }
                texts.append(result.text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            try Task.checkCancellation()
            let pieces = texts.filter { !$0.isEmpty }
            // Detect names no language, so the pieces' own decides how they join.
            let written = language ?? LocalSpeechLanguage.detected(in: pieces.joined(separator: " "))
                .flatMap { CohereAsrConfig.Language(rawValue: $0) }
            let separator = written?.writesWithoutSpaces == true ? "" : " "
            return Self.output(pieces.joined(separator: separator), options: options)
        }
        recognition = task
        let started = Date()
        do {
            let output = try await task.value
            recognition = nil
            guard !stopped, let output else { return nil }
            Log.transcription.notice("\(self.model.displayName, privacy: .public) complete: \(framesWritten) frames, \(output.original.count) characters in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")
            return output
        } catch {
            recognition = nil
            Log.transcription.notice("\(self.model.displayName, privacy: .public) failed; using saved-audio cloud transcription: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// English number formatting would rewrite other languages as English.
    /// With Detect, it applies when the transcript reads as English.
    private static func output(_ text: String, options: LocalSpeechOptions) -> LocalSpeechOutput? {
        let language = options.language == LocalSpeechLanguage.detect.code ? LocalSpeechLanguage.detected(in: text) : options.language
        guard language?.hasPrefix("en") == true else {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : LocalSpeechOutput(original: text, normalized: text)
        }
        return EnglishText.output(original: text, protectedTerms: options.vocabulary.map(\.text))
    }

    /// Joins in-flight Core ML work before deletion can remove its model files.
    func stop() async {
        stopped = true
        let loading = loading
        let recognition = recognition
        loading?.cancel()
        recognition?.cancel()
        _ = await loading?.result
        _ = await recognition?.result
        self.loading = nil
        self.recognition = nil
        models = nil
        Log.transcription.notice("\(self.model.displayName, privacy: .public) released; no warm model retained")
    }
}
