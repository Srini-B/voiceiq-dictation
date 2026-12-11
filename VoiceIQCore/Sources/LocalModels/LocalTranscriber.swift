import Foundation
import os
import VoiceIQSpeech

/// One dictation on the on-device model. The model loads while the user
/// speaks; `finish` decodes the saved recording, so the CAF is the only
/// source of the transcript. Nothing is shown while recording.
public final class LocalTranscriber: Sendable {
    private let id: UUID
    private let model: LocalSpeechModel
    private let worker: any LocalSpeechSession
    /// Waits for any warm-up, then loads the model. Starts with the recording.
    private let load: Task<Void, Never>
    /// A load still running `TimeoutPolicy.localColdLoad` after the recording
    /// sends the dictation to AssemblyAI and goes on as a warm-up. The caller
    /// passes whether AssemblyAI can take it.
    private let cloudOnColdLoad: Bool
    /// Set when the load was handed to `LocalModelWarmup`; a later `abort`
    /// must then leave it running.
    private let handedOff = OSAllocatedUnfairLock(initialState: false)

    public enum LoadEvent: Sendable {
        /// The model loaded, in `seconds` from the start of the recording.
        case loaded(LocalSpeechModel, seconds: TimeInterval)
        /// The load failed after `seconds`; the dictation goes to AssemblyAI.
        case failed(LocalSpeechModel, seconds: TimeInterval)
        /// The model was still loading `waited` seconds after the recording
        /// ended; the dictation went to AssemblyAI and the load goes on.
        case stillLoading(LocalSpeechModel, waited: TimeInterval)
        /// iOS had `available` bytes free, under `loadMemory`, so the model
        /// was not loaded and the dictation went to AssemblyAI.
        case notEnoughMemory(LocalSpeechModel, available: UInt64)
    }

    /// iPhone and iPad load the model in the app's own process, which iOS
    /// ends when it passes its memory limit. As in Hex, a load needs 1,000 MiB
    /// free (`os_proc_available_memory`); with less, AssemblyAI transcribes
    /// the dictation, or, with no key, it fails and stays in History for Retry.
    static let loadMemory: UInt64 = 1_000 << 20

    /// nil means no limit applies: the Mac, whose model runs in a helper, and
    /// the Simulator. A device reporting 0 has no room at all.
    static func hasRoomToLoad(available: UInt64?) -> Bool {
        guard let available else { return true }
        return available >= loadMemory
    }

    @usableFromInline static var freeMemory: UInt64? {
        #if os(iOS) && !targetEnvironment(simulator)
        return UInt64(max(0, os_proc_available_memory()))
        #else
        return nil
        #endif
    }

    /// What `makeFromSettings` did for one dictation.
    public enum Start: Sendable {
        case started(LocalTranscriber)
        /// The model is set up and free, but iOS had too little memory to load it.
        case notEnoughMemory
        /// The settings pick AssemblyAI, or the model is not downloaded or busy.
        case unavailable

        public var transcriber: LocalTranscriber? {
            if case .started(let transcriber) = self { transcriber } else { nil }
        }
    }

    /// The failure to record when AssemblyAI refused a recording the model was
    /// skipped for: after a low-memory skip, `.auth` means no key (or a
    /// rejected one) could take it, and a Retry with memory free transcribes
    /// it on the device, so it is reported as `.notEnoughMemory`.
    public static func fallbackError(_ error: Error, skippedForMemory: Bool) -> Error {
        guard skippedForMemory, case .auth? = error as? TranscriptionError else { return error }
        return TranscriptionError.notEnoughMemory
    }

    /// Called for each dictation's model load, so the app can put it in its
    /// session log next to the dictation.
    @MainActor public static var onLoadEvent: ((LoadEvent) -> Void)?

    /// What a dictation in `language` loads: the language and the
    /// dictionary terms number formatting must leave alone. The warm-up uses
    /// the same options.
    @MainActor static func sessionOptions(language: LocalSpeechLanguage) -> LocalSpeechOptions {
        let vocabulary = DictionaryStore().ranked().prefix(256).map {
            LocalSpeechOptions.Term(text: $0.term, aliases: $0.misspellings)
        }
        return LocalSpeechOptions(vocabulary: vocabulary, language: language.code)
    }

    /// The transcriber for a dictation by the on-device settings. Memory is
    /// checked only once the model is known to be usable, so a missing or
    /// busy model never reads as a memory problem.
    @MainActor public static func makeFromSettings(audioURL: URL, cloudOnColdLoad: Bool,
                                                   freeMemory: UInt64? = freeMemory,
                                                   makeSession: LocalSpeechSessionFactory) -> Start {
        let settings = SettingsStore()
        let model = settings.localSpeechModel
        guard settings.localTranscriptionEnabled,
              LocalModelStore.store(for: model).canAcquire(replacing: LocalModelWarmup.claimIDs) else { return .unavailable }
        guard hasRoomToLoad(available: freeMemory) else {
            let free = freeMemory ?? 0
            Log.transcription.notice("\(model.displayName, privacy: .public) not loaded: \(free >> 20) MiB free, \(loadMemory >> 20) MiB needed")
            onLoadEvent?(.notEnoughMemory(model, available: free))
            return .notEnoughMemory
        }
        return LocalTranscriber(audioURL: audioURL, model: model, language: settings.localSpeechLanguage,
                                cloudOnColdLoad: cloudOnColdLoad, makeSession: makeSession).map(Start.started) ?? .unavailable
    }

    /// `cloudOnColdLoad`: AssemblyAI can transcribe, so a dictation whose model
    /// is still loading after the recording can go there.
    @MainActor public convenience init?(audioURL: URL, model: LocalSpeechModel, language: LocalSpeechLanguage,
                           cloudOnColdLoad: Bool, makeSession: LocalSpeechSessionFactory) {
        let id = UUID()
        let options = Self.sessionOptions(language: language)
        let worker = makeSession(model, audioURL, options)
        // The warm-ups this dictation takes the model from keep loading its
        // files, so a delete waits for them as well as for this dictation.
        let cancel: @Sendable () async -> Void = {
            await worker.stop()
            await LocalModelWarmup.finished()
        }
        guard let directory = LocalModelStore.store(for: model)
            .acquireSession(id: id, replacing: LocalModelWarmup.claimIDs, cancel: cancel) else { return nil }
        self.init(id: id, model: model, worker: worker, directory: directory, cloudOnColdLoad: cloudOnColdLoad)
    }

    /// A transcriber whose session already holds `directory`.
    @MainActor init(id: UUID, model: LocalSpeechModel, worker: any LocalSpeechSession, directory: URL, cloudOnColdLoad: Bool) {
        self.id = id
        self.model = model
        self.worker = worker
        self.cloudOnColdLoad = cloudOnColdLoad
        load = Task {
            await LocalModelWarmup.finished(before: id)
            let loadStarted = Date()
            let loaded = await worker.load(from: directory)
            if !Task.isCancelled {
                let seconds = Date().timeIntervalSince(loadStarted)
                Task { @MainActor in Self.onLoadEvent?(loaded ? .loaded(model, seconds: seconds) : .failed(model, seconds: seconds)) }
            }
        }
    }

    /// The transcript of the saved recording, or nil when AssemblyAI should
    /// transcribe it instead: the load or decode failed, or ran past its time.
    /// A decode that heard no words throws `TranscriptionError.emptyTranscript`:
    /// the dictation is empty, and its audio never goes to AssemblyAI.
    public func finish(framesWritten: Int64) async throws -> TranscriptionResult? {
        if cloudOnColdLoad,
           case .timedOut = await Self.bounded(seconds: TimeoutPolicy.localColdLoad, { [load] in await load.value }),
           !Task.isCancelled {
            // The load cannot be stopped, so it is finished as a warm-up: the
            // stores stay claimed and the next dictation waits for it.
            Log.transcription.notice("On-device model still loading \(TimeoutPolicy.localColdLoad, format: .fixed(precision: 0))s after the recording; using the cloud provider, load goes on as a warm-up")
            handedOff.withLock { $0 = true }
            let worker = worker
            await LocalModelWarmup.adopt(id: id, model: model, load: load, stop: { await worker.stop() })
            await MainActor.run { Self.onLoadEvent?(.stillLoading(model, waited: TimeoutPolicy.localColdLoad)) }
            return nil
        }
        let deadline = TimeoutPolicy.localLoad + TimeoutPolicy.localTranscribe(frames: framesWritten)
        let outcome = await withTaskCancellationHandler {
            await Self.bounded(seconds: deadline) { [self] in
                await load.value
                return await worker.transcribe(framesWritten: framesWritten)
            }
        } onCancel: {
            self.load.cancel()
            Task { await self.worker.stop() }
        }
        // The models stay claimed until the work has stopped, so a delete or
        // the next dictation never meets an inference still running.
        let (worker, model, id) = (worker, model, id)
        let release: @Sendable () async -> Void = {
            await worker.stop()
            // Claims taken over from a warm-up cover it until it has stopped,
            // even when the caller was cancelled (a new task is not).
            await Task { await LocalModelWarmup.finished() }.value
            await LocalModelStore.store(for: model).releaseSession(id: id)
        }
        if case .finished = outcome {
            await release()
        } else {
            Log.transcription.notice("On-device transcription passed \(deadline, format: .fixed(precision: 0))s; using saved audio with the cloud provider")
            Task { await release() }
        }
        guard !Task.isCancelled, case .finished(let text?) = outcome else { return nil }
        UsageMeter.record(stage: .transcribe, model: model.modelID,
                          usage: TokenUsage(reportedCostUSD: 0, audioSeconds: Double(framesWritten) / 16_000))
        guard !text.original.isEmpty else { throw TranscriptionError.emptyTranscript }
        return TranscriptionResult(rawTranscript: text.original, cleanedTranscript: text.normalized, modelID: model.modelID)
    }

    private enum Bounded<T: Sendable>: Sendable {
        case finished(T)
        case timedOut
    }

    /// Core ML work cannot be cancelled, so a stalled in-process session is
    /// abandoned instead of joined: past the deadline the caller moves on and
    /// the work keeps its task. The Mac helper bounds its own steps with the
    /// same numbers and is killed first, so this fires only in-process (iOS).
    private static func bounded<T: Sendable>(
        seconds: TimeInterval, _ operation: @escaping @Sendable () async -> T
    ) async -> Bounded<T> {
        let settled = OSAllocatedUnfairLock(initialState: false)
        let claim: @Sendable () -> Bool = { settled.withLock { let first = !$0; $0 = true; return first } }
        return await withCheckedContinuation { continuation in
            let timer = Task {
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                if claim() { continuation.resume(returning: .timedOut) }
            }
            Task {
                let value = await operation()
                timer.cancel()
                if claim() { continuation.resume(returning: .finished(value)) }
            }
        }
    }

    public func abort() async {
        guard !handedOff.withLock({ $0 }) else { return }
        load.cancel()
        await worker.stop()
        await Task { await LocalModelWarmup.finished() }.value
        await LocalModelStore.store(for: model).releaseSession(id: id)
    }
}
