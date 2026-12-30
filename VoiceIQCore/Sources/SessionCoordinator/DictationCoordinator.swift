import Foundation

/// The brain: translates hotkey intents into session lifecycle via the pure
/// DictationStateMachine, drives audio → transcription → insertion, and owns the
/// per-session folder + meta.json writes.
///
/// One session records at a time. A press while the previous one is still being
/// transcribed detaches that job: it finishes in the background and its text is
/// inserted before the new one's, in spoken order (Hex does the same,
/// anomalyco/hex, MIT). All state hops through the main actor.
@MainActor
public final class DictationCoordinator: ObservableObject {
    // Observable surface for the HUD / status item.
    @Published public private(set) var state: DictationState = .idle
    /// The mic's latest metering-window RMS, linear 0…1, unsaturated: the
    /// dictation waveforms draw it (`VQWave.height(rms:)`).
    @Published public private(set) var micRMS: Float = 0
    /// The recording session's microphone has delivered audio. Until then the
    /// session is warming, or recording on an engine whose first buffer has not
    /// arrived; the iPhone says "Starting…" rather than that it is listening.
    @Published public private(set) var audioFlowing = false
    @Published public private(set) var toneReady = false
    /// A cancelled capture may still be draining when its successor starts.
    /// Speech is safe only after every capture has returned from stop().
    @Published public private(set) var capturesInFlight = 0
    @Published public private(set) var lastResult: String?
    private var lastResultTurn = 0
    /// Writing continues through delivery, including in preview-only fields.
    @Published public private(set) var writingDraft = false
    private var drafting: [UUID: (start: ContinuousClock.Instant, stage: DraftStage?)] = [:] {
        didSet { if writingDraft != !drafting.isEmpty { writingDraft = !drafting.isEmpty } }
    }
    /// The pill's note when the field may not hold the transcript
    /// (`KeptDraft.heard` nil: a paste it never showed, a draft deleted, an
    /// unreadable field, a swap that changed the field otherwise).
    nonisolated static let unseenDraftNotice = "Couldn't see the text land. Paste last has it"
    /// The note when a dictation without written text couldn't take its
    /// draft back out (`DraftStage.withdraw`).
    public nonisolated static let withdrawKeptNotice = "The transcript stayed in the field as heard"

    @Published public private(set) var coachingHint: String?
    /// The last inserted dictation's note, such as "Inserted as heard" when
    /// the writing step failed; shown in place of the success mark.
    public private(set) var insertedNotice: String?

    /// "Delete All History" should also forget the paste-last buffer — a user
    /// wiping their words expects them gone from everywhere we hold them.
    public func clearLastResult() {
        lastResult = nil
    }

    public struct Session {
        public let id: UUID
        public let folder: URL
        public let startedAt: Date
        public var context: DictationContext
        public var meta: SessionMeta
        /// Peak mic level from capture — silence vs dropped-transcript evidence.
        public var peakLevel: Float = 1.0
        /// Its place in the insert order, taken once its audio is final.
        var turn: InsertTurns.Ticket?
    }

    /// How a job that no longer owns the pill ended. The pill belongs to the
    /// new recording, so the app reports these on their own.
    public enum DetachedResult: Equatable, Sendable {
        case outcome(DictationOutcome)
        /// Pasted, with a note the user should see, such as the writer's
        /// fallback ("Inserted as heard: …").
        case insertedWithNotice(String)
        case draftNotice(String)
        case failure(DictationFailure)
    }
    public var onDetachedResult: ((DetachedResult) -> Void)?
    /// The Mac pill mirrors drafts where the host can't draw a reliable
    /// underline. Match by job, never by text or by the current recording.
    public enum Preview: Equatable, Sendable {
        case draft(String), final(String), saved(String), clear
    }
    public var onPreview: ((UUID, Preview) -> Void)?
    /// Published so the sleep guard holds the Mac awake until they finish.
    @Published public private(set) var hasBackgroundJobs = false

    /// Jobs still being transcribed after a newer recording took the pill.
    private var detached: [UUID: Session] = [:] {
        didSet { if hasBackgroundJobs != !detached.isEmpty { hasBackgroundJobs = !detached.isEmpty } }
    }
    private var detachedTasks: [UUID: Task<Void, Never>] = [:]
    private let insertTurns = InsertTurns()

    /// A quiet peak on AudioLevelCurve's scale. Live words can outweigh it.
    nonisolated static let silencePeakThreshold: Float = 0.06
    /// Clips shorter than this can't contain a word — never sent to the API
    /// (dogfood: a 0.19s blip got uploaded, errored, and showed as Failed).
    static let minimumSendableDuration: Double = 0.2
    /// Up to this length a clip is sent only when it was clearly spoken. A
    /// short word ("Hi") released at once can be this short now that recording
    /// stops at key-up, while an accidental tap in a room is quieter.
    static let shortClipDuration: Double = 0.4
    /// ≈ −37 dBFS RMS: above room tone (about 0.1 in a −52 dBFS room), below
    /// any spoken word, which peaks near 1.
    static let shortClipSpeechPeak: Float = 0.3
    /// Zero frames on a hold shorter than this is an accidental blip, not an
    /// engine failure — the first buffer simply hadn't arrived yet.
    static let blipHoldThreshold: TimeInterval = 0.8
    /// Nothing rose this far above the room ⇒ nobody spoke, whatever the
    /// absolute peak says. Used to classify an empty transcript honestly.
    static let emptyTranscriptSNRThreshold: Double = 8
    /// A discard needs BOTH a quiet absolute peak and no separation from the
    /// room. This clause can only ever prevent a discard, never cause one.
    static let discardSNRThreshold: Double = 6

    /// The in-flight transcription task — cancelled when the user cancels the
    /// session (audit L8: Esc previously left the network work running).
    private var inFlightTask: Task<Void, Never>?

    /// Folders of the session in progress and of jobs still transcribing in
    /// the background — Delete All must not sweep them (audit L7).
    public var activeSessionFolders: [URL] { [session?.folder].compactMap { $0 } + detached.values.map(\.folder) }

    /// `didSet` rather than a teardown call at each exit, because there are a
    /// dozen places that clear this — four early returns in `completeFinalize`
    /// alone (blip, zero frames, sub-0.4s, digital silence), plus cancel, error
    /// and warming paths. Every one of them must stop the screen collector.
    private var session: Session? {
        didSet {
            guard oldValue?.id != session?.id else { return }
            if oldValue != nil, let collector = screenContextCollector {
                screenContextCollector = nil
                collector.cancel()
            }
            // A stream nothing used closes now: it bills while open.
            live?.cancel()
            live = nil
        }
    }
    /// The dictation streaming to the realtime transcriber or uploading
    /// while it is recorded, until key-up hands it to the job or the session ends.
    private var live: LiveDictation?
    private var capture: AudioCapturing?
    /// The engine start running off the main actor, for the capture it starts.
    /// A stop waits for it: stopping an engine mid-start races its build.
    private var starting: Task<Error?, Never>?
    private typealias CaptureStop = Task<(AudioCaptureResult, Error?), Never>
    /// A fresh engine can start during an ordinary drain. A reused engine
    /// must wait for its own drain, and no two graph builds can overlap.
    private var draining: [ObjectIdentifier: (task: CaptureStop, includesStart: Bool)] = [:]
    /// The first audio arrived before the start returned; `audioFlowing`
    /// follows `.recording`, which the start tone and pill rely on.
    private var firstAudioWhileWarming = false
    /// When the user let go; the gap to the audio's end is the finalize stage.
    private var finalizeRequestedAt: Date?
    /// The engine stop a finalize started, until its result is used.
    /// The stop's result, and the error of a start it waited for.
    private var pendingStop: CaptureStop?
    #if os(macOS)
    let inputBoundary = DictationInputBoundary()
    #endif
    private var screenContextCollector: ScreenContextCollector?
    /// How loud the room is, measured for every dictation.
    private var noiseFloor = NoiseFloorEstimator()
    /// Why the last session ended with no speech — the pill copy differs, nothing
    /// else does, so this rides alongside the outcome instead of widening the
    /// state machine for a string.
    public private(set) var lastSilenceReason: SilenceReason = .noSpeech
    /// Space-lock (or UI hands-free) that arrived while the engine was still
    /// coming up — applied on engineStarted, cleared when the session ends.
    private var pendingLockIn = false

    /// Release the Talk key's toggle before a second press can reach transcription.
    public var onVoiceStop: (() -> Void)?
    /// Fired after every meta.json write — the app mirrors sessions into HistoryStore.
    public var onSessionUpdate: ((SessionMeta, URL) -> Void)?
    /// Fired when a session's artifacts were discarded entirely (blips, no-speech,
    /// short cancels) — the app removes its History row. Disk mirrors the UI:
    /// what History doesn't show, we don't store.
    public var onSessionDiscard: ((UUID) -> Void)?

    /// Where the time after key-up went, for the session log.
    /// Fired once per completed session, after the result was handed over.
    public var onStageTimes: ((DictationSteps) -> Void)?

    /// Cancelled recordings at least this long stay recoverable in History —
    /// an accidental Esc after minutes of dictation must not destroy the words.
    nonisolated static let cancelKeepThreshold: Double = 10

    private let audioFactory: @MainActor () -> AudioCapturing
    private let transcription: TranscriptionServicing
    private let insertion: TextInserting
    private let contextProvider: @MainActor () -> DictationContext
    /// Injectable clock, so hold-duration classification and each
    /// dictation's step times are testable.
    private let now: () -> Date
    /// Injectable because the real check reads whatever field the host
    /// machine has focused.
    private let passwordFieldFocused: @MainActor () -> Bool

    public init(
        audioFactory: @escaping @MainActor () -> AudioCapturing,
        transcription: TranscriptionServicing,
        insertion: TextInserting,
        contextProvider: @escaping @MainActor () -> DictationContext = { DictationContext() },
        now: @escaping () -> Date = Date.init,
        passwordFieldFocused: @escaping @MainActor () -> Bool = { PasswordField.isFocused }
    ) {
        self.audioFactory = audioFactory
        self.transcription = transcription
        self.insertion = insertion
        self.contextProvider = contextProvider
        self.now = now
        self.passwordFieldFocused = passwordFieldFocused
    }

    // MARK: - Hotkey entry point

    #if os(macOS)
    public func hotkeyPresses(from engine: EventTapEngine) -> AsyncStream<DictationHotkey> {
        inputBoundary.presses(from: engine)
    }

    public func isPendingBegin(_ press: DictationHotkey) -> Bool {
        guard press.intent == .begin, let id = press.sessionID else { return false }
        return inputBoundary.pendingBegin == id
    }

    /// The app can refuse a press before the coordinator sees it, for
    /// example while the screen is locked or the mic is unavailable.
    @discardableResult
    public func refuseHotkey(_ press: DictationHotkey, resetGrammar: Bool = true) -> Bool {
        guard press.intent == .begin, let id = press.sessionID else { return false }
        return inputBoundary.refuse(id, resetGrammar: resetGrammar)
    }

    public func resetHotkeyUnlessPending() {
        inputBoundary.resetUnlessPending()
    }

    @discardableResult
    public func handle(_ press: DictationHotkey) -> Bool {
        guard let id = press.sessionID else { return false }
        if press.intent == .begin {
            guard isPendingBegin(press) else { return false }
            let accepted = beginSession(keyID: id)
            if !accepted { refuseHotkey(press) }
            return accepted
        }
        // The pill or a voice stop may have got there first. Never apply an
        // old key to the recording that replaced it while the stream waited.
        guard !press.asksToCancel, id == session?.id else { return false }
        return handle(press.intent)
    }
    #endif

    /// Returns whether the intent was ACCEPTED — a refused .begin (secure field,
    /// session already active) must reach the hotkey grammar, or the next press
    /// of the key would read as a stop.
    @discardableResult
    public func handle(_ intent: HotkeyIntent) -> Bool {
        switch intent {
        case .begin:
            return beginSession()
        case .lockIn:
            // Engine start is deferred a tick (and Bluetooth mics take longer):
            // a lock arriving during warming must not be dropped — latch it and
            // apply the moment the engine reports started.
            if state == .warming {
                pendingLockIn = true
                return true
            }
            return apply(.lockIn)
        case .finalize:
            finalizeSession()
            return true
        case .cancel:
            cancelSession()
            return true
        case .abortAccidental:
            handleAccidentalChord()
            return true
        }
    }

    /// The grammar only reports a chord within a second of its own press, so
    /// the session is young and cancelling it silently loses nothing. A session
    /// already in flight is never touched; the transcript is sacred.
    private func handleAccidentalChord() {
        switch state {
        case .warming, .recording:
            cancelSession()
        case .finalizing, .transcribing, .inserting:
            Log.session.info("accidental chord ignored — session in flight")
        default:
            break
        }
    }

    // MARK: - Session lifecycle

    @discardableResult
    private func beginSession(keyID: UUID? = nil) -> Bool {
        let overlaps = state == .transcribing || state == .inserting
        guard state == .idle || state.isTerminal || overlaps else {
            Log.session.info("begin ignored: session already active (\(String(describing: self.state), privacy: .public))")
            return false
        }
        // F18: never record a password. Only the focused field says so; the
        // system-wide secure-input flag doesn't block dictation (`PasswordField`).
        if passwordFieldFocused() {
            #if os(macOS)
            // A slow Accessibility check can span Stop and another begin.
            if let keyID, !inputBoundary.refuse(keyID) { return false }
            #endif
            coachingHint = "Can't dictate into a password field"
            Log.session.info("begin refused: a password field is focused")
            return false
        }
        let id = keyID ?? UUID()
        let startedAt = now()
        #if os(macOS)
        guard inputBoundary.begin(id: id, fromKey: keyID != nil, at: startedAt) else { return false }
        #endif
        // Only an accepted recording takes the foreground away from a job
        // still transcribing or checking the write in the previous field.
        if overlaps { detachInFlightSession() }
        state = .idle
        coachingHint = nil
        insertedNotice = nil
        pendingLockIn = false // never inherit a stale latch from a dead session
        audioFlowing = false
        toneReady = false
        firstAudioWhileWarming = false
        apply(.hotkeyBegin)

        do {
            let folder = try FileLayout.makeSessionFolder(id: id, now: startedAt)
            var meta = SessionMeta(id: id, startedAt: startedAt, status: .recording)
            var context = contextProvider()
            context.sessionID = id
            meta.tinyASR = context.tinyASR
            meta.targetAppBundleID = context.targetAppBundleID
            meta.targetAppName = context.targetAppName
            meta.write(to: folder)
            let collector = SettingsStore().screenContextEnabled
                ? ScreenContextCollector(vocabulary: DictionaryStore().vocabulary()) : nil
            context.screen = collector?.capture
            session = Session(id: id, folder: folder, startedAt: startedAt, context: context, meta: meta)
            screenContextCollector = collector
            collector?.start()

            noiseFloor = NoiseFloorEstimator()

            let capture = audioFactory()
            self.capture = capture
            #if os(macOS)
            if draining[ObjectIdentifier(capture)] == nil { _ = inputBoundary.attach(capture, context: context) }
            #endif
            capturesInFlight += 1
            // Prewarm-on-keydown: engine starts before grammar classification so
            // t=0 audio is never lost (VoiceInk #687 is the canonical race).
            Task { @MainActor [weak self] in
                await self?.startCaptureIfStillWarming(capture, sessionID: id, folder: folder)
            }
            return true
        } catch {
            Log.audio.error("session setup failed: \(error)")
            apply(.engineFailed(.audio))
            capture = nil
            discardSessionArtifacts()
            self.session = nil
            return false
        }
    }

    /// The job keeps running and inserts in its turn; the state machine and
    /// the pill move on to the new recording.
    private func detachInFlightSession() {
        guard let current = session else { return }
        detached[current.id] = current
        detachedTasks[current.id] = inFlightTask
        inFlightTask = nil
        session = nil
        state = .idle
        Log.session.info("new dictation while \(current.id.uuidString, privacy: .public) finishes in the background")
    }

    /// The deferred half of beginSession. The session may already be gone by
    /// the time this runs (Esc during warming, a blip release) — starting the
    /// mic for a dead session would record with no session to own the audio.
    private func startCaptureIfStillWarming(_ capture: AudioCapturing, sessionID: UUID, folder: URL) async {
        #if os(macOS)
        // A press can stall behind the previous start, too. Fail the press,
        // but never stop a graph mid-build or let a second start race it.
        let deadline = Task { @MainActor [weak self] in
            try await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.session?.id == sessionID,
                  self.state == .warming || self.state == .finalizing else { return }
            Log.audio.error("mic start timed out after 5 seconds")
            self.cancelSession(startTimedOut: true)
        }
        defer { deadline.cancel() }
        #endif
        for (id, release) in draining where release.includesStart || id == ObjectIdentifier(capture) {
            _ = await release.task.value
        }
        guard session?.id == sessionID, self.capture === capture, state == .warming else {
            Log.audio.info("engine start skipped — session moved on before the mic came up")
            return
        }
        #if os(macOS)
        // A reused recorder is ours only now. Stop may already be queued.
        guard let context = session?.context, inputBoundary.attach(capture, context: context) else { return }
        #endif
        // Never replace callbacks on a draining engine. Even after it stops,
        // its last callback may still be queued for the main actor.
        capture.onRMS = { [weak self] rms in
            Task { @MainActor [weak self] in
                guard let self, self.session?.id == sessionID, self.capture != nil else { return }
                self.ingest(rms: rms)
            }
        }
        capture.onFirstAudio = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.session?.id == sessionID, self.capture != nil else { return }
                if self.state == .warming {
                    self.firstAudioWhileWarming = true
                } else {
                    self.audioFlowing = true
                }
            }
        }
        capture.onToneReady = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.session?.id == sessionID, self.capture != nil else { return }
                self.toneReady = true
            }
        }
        capture.onDeviceChange = { [weak self] message in
            Log.audio.info("device change surfaced: \(message, privacy: .public)")
            Task { @MainActor [weak self] in
                guard let self, self.session?.id == sessionID, case .recording = self.state else { return }
                self.coachingHint = message
            }
        }
        capture.onWriteFailure = { [weak self] in
            Task { @MainActor [weak self] in
                guard self?.session?.id == sessionID else { return }
                self?.handleWriteFailure()
            }
        }
        capture.onEngineDied = { [weak self] message in
            Task { @MainActor [weak self] in
                guard self?.session?.id == sessionID else { return }
                self?.handleEngineDeath(message)
            }
        }
        transcription.warmUpWriter()
        // The stream is connected before the mic starts, so a warm engine's
        // first buffers reach it too.
        if let session {
            transcription.warmUpTranscriber()
            let stream = UsageMeter.$scope.withValue(UsageScope(activity: .dictation, sessionID: sessionID.uuidString)) {
                transcription.listen(context: session.context)
            }
            live = stream
            #if os(macOS)
            if let realtime = stream?.stream, let phrase = StopPhrase(UserDefaults.standard.string(forKey: SettingsStore.stopPhraseKey) ?? "") {
                realtime.observeStopPhrase(phrase) { [weak self] stop in
                    Task { @MainActor in
                        self?.stopByVoice(stop, sessionID: sessionID)
                    }
                }
            }
            #endif
            if let stream { capture.onSamples = { samples in stream.append(samples) } }
        }
        // Off the main actor: a cold start (a Bluetooth input, or a graph
        // rebuilt at the key press) blocks while the graph is built, and the
        // listening pill (dimmed until the first audio) could not draw until
        // it returned.
        let url = FileLayout.audioCAF(in: folder)
        let task = Task.detached(priority: .userInitiated) { () -> Error? in
            do { try capture.start(writingTo: url); return nil } catch { return error }
        }
        starting = task
        let failure = await task.value
        if starting == task { starting = nil }
        // A cancel or stop during the start took the capture over and stops it.
        guard session?.id == sessionID, self.capture === capture, state == .warming else {
            Log.audio.info("engine started after the session moved on — its stop releases it")
            return
        }
        do {
            if let failure { throw failure }
            apply(.engineStarted)
            if firstAudioWhileWarming {
                firstAudioWhileWarming = false
                audioFlowing = true
            }
            if pendingLockIn {
                pendingLockIn = false
                apply(.lockIn)
            }
        } catch {
            Log.audio.error("audio engine failed to start: \(error)")
            capture.onSamples = nil
            // Honest failure taxonomy: "Mic didn't start" is wrong advice on a
            // Mac with no input device at all. And zero frames were captured, so
            // there is NOTHING to store — a "Failed" History row with a dead-end
            // Retry would be a lie (blip/discard doctrine).
            let failure: DictationFailure =
                (error as? AudioCaptureEngine.CaptureError) == .noInputDevice ? .noMicrophone : .audio
            apply(.engineFailed(failure))
            // Release the failed engine + its open CAF handle (audit L19).
            _ = stopCapture()
            discardSessionArtifacts()
            self.session = nil
        }
    }

    /// All exit paths transfer ownership once, including failed starts and
    /// finalizations whose result a subsequent Esc takes over.
    private func stopCapture() -> CaptureStop {
        let engine = capture
        capture = nil
        guard let engine, draining[ObjectIdentifier(engine)] == nil else {
            // Cancelled while awaiting an earlier use of this same recorder.
            // No audio of our own, and neither its cutoff nor its result is ours.
            if engine != nil { capturesInFlight -= 1 }
            return Task { (AudioCaptureResult(framesWritten: 0, durationSeconds: 0), nil) }
        }
        let id = ObjectIdentifier(engine)
        let start = starting
        starting = nil
        let drain = Task.detached(priority: .userInitiated) {
            let startError = await start?.value ?? nil
            let result = await engine.stop()
            engine.onSamples = nil
            return (result, startError)
        }
        let stop = Task { @MainActor [weak self] in
            let result = await drain.value
            self?.draining[id] = nil
            self?.capturesInFlight -= 1
            return result
        }
        draining[id] = (stop, start != nil)
        return stop
    }

    // MARK: - Disk failure (F22)

    private func handleWriteFailure() {
        guard case .recording = state else { return }
        Log.audio.error("sustained CAF write failures — finalizing with what we have (F22)")
        updateMeta { $0.errorCode = "disk_write" }
        finalizeSession()
    }

    /// Engine died mid-recording and could not be revived: a pill that keeps
    /// "listening" while nothing records loses every word after the seam.
    /// Finalize with the partial audio — same shape as handleWriteFailure.
    private func handleEngineDeath(_ message: String) {
        guard case .recording = state else { return }
        Log.audio.error("audio engine died mid-recording (\(message, privacy: .public)) — finalizing with what we have")
        updateMeta { $0.errorCode = "engine_died" }
        // A mic that never delivered anything finalizes with zero frames, and
        // that failure has its own message; "dictating what was captured"
        // would promise text that does not exist.
        if message != AudioCaptureEngine.noAudioMessage {
            coachingHint = "\(message) — dictating what was captured"
        }
        finalizeSession()
    }

    private func ingest(rms: Float) {
        micRMS = rms
        noiseFloor.ingest(level: AudioLevelCurve.level(fromRMS: rms))
    }

    func stopByVoice(_ stop: VoiceStop, sessionID: UUID) {
        guard session?.id == sessionID, state == .recording(locked: true) else { return }
        onVoiceStop?()
        session?.context.voiceStop = stop
        if stop.body.isEmpty {
            // A crash while capture drains must not recover the command as speech.
            // Don't publish a History update while the audio file is still open.
            if var current = session {
                current.meta.voiceStop = stop
                current.meta.write(to: current.folder)
            }
            cancelSession()
            return
        }
        finalizeSession()
    }

    private func finalizeSession() {
        guard let sessionID = session?.id else { return }
        // The machine decides first; side effects only on an ACCEPTED finalize
        // (same pattern as cancelSession, audit #10). A second stop while a
        // session is in flight must not stop capture or clobber meta.
        guard apply(.finalize) else { return }
        if let stop = session?.context.voiceStop {
            updateMeta { $0.voiceStop = stop }
        }
        transcription.warmUpWriter()
        session?.context.recordingEndedAt = finalizeRequestedAt
        screenContextCollector?.stop()
        screenContextCollector = nil
        // Recording ends at key-up: no listening past it, even mid-word. stop()
        // only collects the buffer the HAL already holds (audio from before
        // key-up, at most one I/O buffer away) and tears the graph down, off the
        // main actor.
        let stop = stopCapture()
        pendingStop = stop
        micRMS = 0
        audioFlowing = false
        toneReady = false
        // Held until key-up, not until the stop returns: a stop that waits for
        // a slow start (a cold Bluetooth input) must not turn a blip into an error.
        let heldFor = (finalizeRequestedAt ?? now()).timeIntervalSince(session?.startedAt ?? now())
        #if os(macOS)
        // The key already requested the field. Even an empty answer is
        // final: asking again here could pick up a later field instead.
        let fieldRead = inputBoundary.fieldRead
        if fieldRead == nil, let context = session?.context, let pid = context.targetPID, let end = finalizeRequestedAt {
            context.focusedField?.pin(pid: pid, since: end)
        }
        #endif
        Task { @MainActor [weak self] in
            let (result, startError) = await stop.value
            #if os(macOS)
            await fieldRead?.value
            #endif
            // A cancel while the engine was stopping took the result over.
            guard let self, self.pendingStop == stop else { return }
            self.pendingStop = nil
            guard self.session?.id == sessionID else { return }
            self.completeFinalize(result: result, heldFor: heldFor, startError: startError)
        }
    }

    private func completeFinalize(result: AudioCaptureResult, heldFor: TimeInterval, startError: Error?) {
        guard var session else { return }

        guard result.framesWritten > 0 else {
            // The stop came during the start, and the start then failed: say
            // why, as a start that failed on its own would.
            if let startError {
                Log.audio.error("audio engine failed to start: \(startError)")
                let failure: DictationFailure =
                    (startError as? AudioCaptureEngine.CaptureError) == .noInputDevice ? .noMicrophone : .audio
                apply(.engineFailed(failure))
                discardSessionArtifacts()
                self.session = nil
                return
            }
            if heldFor < Self.blipHoldThreshold {
                // Accidental blip: released before the first buffer landed. Not an
                // error — and not worth storing (pill feedback only).
                lastSilenceReason = .noSpeech
                apply(.silenceOnly)
                discardSessionArtifacts()
                self.session = nil
                return
            }
            // Zero frames = nothing a Retry could ever transcribe. Show the
            // error in the pill, store no dead-end row (blip/discard doctrine).
            apply(.noAudioCaptured)
            discardSessionArtifacts()
            self.session = nil
            return
        }
        session.peakLevel = result.peakLevel
        self.session = session
        // Only meaningful together: a peak with no floor to compare it against
        // says nothing about the room, and would read as a measurement.
        let roomFloorDB = noiseFloor.floorDB
        let speechPeakDB = roomFloorDB == nil ? nil : noiseFloor.peakDB
        let separation = noiseFloor.measuredSNR
        updateMeta {
            $0.status = .recorded
            $0.audioDurationSeconds = result.durationSeconds
            $0.gapMarkers = result.gapMarkers
            // Recorded unconditionally — this is the data that will calibrate the
            // thresholds, and it has to exist before the behaviour that uses it.
            $0.noiseFloorDBFS = roomFloorDB
            $0.speechPeakDBFS = speechPeakDB
        }
        if let roomFloorDB, let speechPeakDB, let separation {
            Log.audio.info("room \(roomFloorDB, format: .fixed(precision: 1))dBFS, speech \(speechPeakDB, format: .fixed(precision: 1))dBFS, separation \(separation, format: .fixed(precision: 1))dB")
        }

        // Live words outweigh the meter, but the API still rejects clips under 0.2s.
        let heardSpeech = live?.stream?.heardSpeech == true
        let spokeClearly = heardSpeech || (result.peakIsTrustworthy && result.peakLevel >= Self.shortClipSpeechPeak)
        guard result.durationSeconds >= Self.shortClipDuration
                || (result.durationSeconds >= Self.minimumSendableDuration && spokeClearly) else {
            lastSilenceReason = .noSpeech
            apply(.silenceOnly)
            discardSessionArtifacts()
            self.session = nil
            return
        }
        // Without a measured room floor, silence is too uncertain to discard.
        let roseAboveRoom = (separation ?? .infinity) >= Self.discardSNRThreshold
        if !result.peakIsTrustworthy {
            Log.audio.info("peak unmeasured — uploading rather than guessing silence")
        } else if result.peakLevel < Self.silencePeakThreshold, !roseAboveRoom, !heardSpeech {
            lastSilenceReason = .noSpeech
            apply(.silenceOnly)
            discardSessionArtifacts()
            self.session = nil
            return
        }
        apply(.audioFinalized)

        // On the stored session: the local copy predates the meta written above.
        let ticket = insertTurns.take()
        self.session?.turn = ticket
        let sessionID = session.id
        let finalizeStartedAt = now()
        let requestedAt = finalizeRequestedAt ?? finalizeStartedAt
        let finalizeSeconds = finalizeStartedAt.timeIntervalSince(requestedAt)
        let usageScope = UsageScope(activity: .dictation, sessionID: sessionID.uuidString)
        let stream = live
        live = nil
        // Every dictation may draft also while
        // an earlier one's writer still runs: each swaps only its own text.
        inFlightTask = Task { [weak self] in
          var stage: DraftStage?
          // Every way out of the job frees the next one's turn, closes a
          // stream nothing used, and ends a draft. A job that ends without
          // written text first takes its draft back out (`withdraw`).
          defer {
              ticket.finish(); stream?.cancel(); stage?.end()
              if self?.drafting.removeValue(forKey: sessionID) != nil { self?.onPreview?(sessionID, .clear) }
          }
          await UsageMeter.$scope.withValue(usageScope) {
            guard let self else { return }
            if let draft = await self.insertion.draft(context: session.context) {
                stage = DraftStage(draft: draft, turn: ticket)
            }
            let heard: @MainActor @Sendable (String) -> Void = { [weak self, stage] text in
                guard let self, !Task.isCancelled, self.job(sessionID) != nil, !text.isEmpty,
                      self.drafting[sessionID] == nil else { return }
                self.drafting[sessionID] = (.now, stage)
                self.onPreview?(sessionID, .draft(text))
                stage?.show(text)
            }
            do {
                let audioURL = FileLayout.audioCAF(in: session.folder)
                let outcome: TranscriptionResult
                var stages: DictationSteps
                try Task.checkCancellation()
                outcome = try await self.transcription.transcribe(
                    audioURL: audioURL, durationSeconds: result.durationSeconds, context: session.context,
                    live: stream, onHeard: heard
                )
                stages = DictationSteps(finishRecording: finalizeSeconds,
                                        transcription: self.now().timeIntervalSince(finalizeStartedAt))
                let readyAt = self.now()
                guard !Task.isCancelled else {
                    await stage?.withdraw()
                    return
                }
                await self.completeTranscription(
                    sessionID: sessionID, outcome: outcome,
                    startedAt: requestedAt, readyAt: readyAt, stages: stages, draft: stage
                )
            } catch {
                await stage?.withdraw()
                guard !Task.isCancelled else { return }
                await self.failTranscription(sessionID: sessionID, error: error)
            }
          }
        }
    }

    private func completeTranscription(
        sessionID: UUID, outcome: TranscriptionResult, startedAt: Date, readyAt: Date, stages: DictationSteps,
        draft: DraftStage? = nil
    ) async {
        guard let waiting = job(sessionID) else { return } // stale completion
        if outcome.clearedByVoice {
            await draft?.withdraw()
            if session?.id == sessionID {
                apply(.cancel)
                session = nil
            } else {
                endDetached(sessionID)
            }
            try? FileManager.default.removeItem(at: waiting.folder)
            onSessionDiscard?(sessionID)
            return
        }
        var stages = stages
        updateMeta(sessionID) {
            $0.rawTranscript = outcome.rawTranscript
            $0.cleanedTranscript = outcome.cleanedTranscript
            $0.modelID = outcome.modelID
            $0.errorMessage = outcome.notice
            $0.status = .transcribing
        }
        // A draft in the field is swapped on its own, whatever earlier
        // dictations are still doing. Text with no draft waits its turn,
        // still .transcribing while an earlier job inserts, so a press now
        // can detach this one too.
        let shown = await draft?.shown() ?? .notInserted
        // A one-step provider can finish on the very same run-loop turn.
        // Give the underline a frame the user can actually see. A slower
        // writer has already spent this time, so adds no extra wait.
        // A queued keyboard offer may have started later than the transcript.
        if let start = draft?.offeredAt ?? drafting[sessionID]?.start {
            try? await Task.sleep(until: start + .milliseconds(300), clock: .continuous)
        }
        if shown == .notInserted || shown == .pending { await waiting.turn?.waitForPrevious() }
        guard !Task.isCancelled, let job = self.job(sessionID) else { // cancelled while waiting
            await draft?.withdraw()
            return
        }
        let isForeground = session?.id == sessionID
        if isForeground { apply(.transcriptReady) }

        // The transcript already in the field as a draft is swapped for the
        // written text; only a draft that never went in leaves the insert to
        // the ladder.
        let insertionOutcome: InsertionOutcome
        // The draft stayed in the field instead of the written text: History says so.
        var kept: KeptDraft?
        switch shown {
        case .shown, .pending:
            if await draft?.draft.replace(with: outcome.inserted) != true {
                kept = draft?.kept(otherwise: "the swap didn't happen")
            }
            insertionOutcome = .inserted
        case .lost:
            kept = draft?.kept(otherwise: "the draft couldn't be found again")
            insertionOutcome = .inserted
        case .unseen:
            kept = KeptDraft(reason: "the field never showed the paste", heard: nil)
            insertionOutcome = .inserted
        case .notInserted:
            draft?.end()
            insertionOutcome = await insertion.insert(outcome.inserted, context: job.context)
            if insertionOutcome == .unconfirmed {
                kept = KeptDraft(reason: "the field didn't confirm the final text", heard: nil)
            }
        }
        let draftNotice = kept.map { kept in
            let title = kept.heard == nil ? "Couldn't see the text land" : "Kept as heard"
            Log.insertion.notice("draft: \(String(describing: shown), privacy: .public), \(kept.reason, privacy: .public)")
            if kept.heard == nil, session?.id == sessionID { return Self.unseenDraftNotice }
            let recovery = session?.id == sessionID ? "Paste last has it" : "Saved in History"
            return "\(title): \(kept.reason). \(recovery)"
        }
        let insertedAt = now()
        let pipelineSeconds = insertedAt.timeIntervalSince(startedAt)
        // From the text being ready, so saving it to History counts here too.
        stages.insert = insertedAt.timeIntervalSince(readyAt)
        let status: SessionMeta.Status, event: DictationEvent, result: DictationOutcome
        switch insertionOutcome {
        case .inserted, .unconfirmed: (status, event, result) = (.inserted, .inserted, .inserted)
        case .frontmostChanged: (status, event, result) = (.awaitingChip, .frontmostChangedAwaitingChip, .awaitingChip)
        case .fellBackToClipboard: (status, event, result) = (.copiedToClipboard, .insertionFellBackToClipboard, .copiedToClipboard)
        case .blockedSecureField: (status, event, result) = (.heldSecure, .insertionBlockedSecure, .heldForSecureField)
        }
        updateMeta(sessionID) {
            $0.status = status; $0.pipelineSeconds = pipelineSeconds; $0.steps = stages
            // Never cleared here: an iPhone keyboard may have said so already (`recordKeptDraft`).
            if let kept { $0.keptDraft = kept }
        }
        // A slow earlier writer may finish after a later swap. Paste last
        // follows speech order; each result still has its own History row.
        if let turn = job.turn, turn.number > lastResultTurn {
            lastResultTurn = turn.number
            lastResult = outcome.cleanedTranscript
        }
        if drafting.removeValue(forKey: sessionID) != nil {
            let preview: Preview = if insertionOutcome == .blockedSecureField { .clear }
                else if kept == nil && insertionOutcome == .inserted { .final(outcome.cleanedTranscript) }
                else { .saved(outcome.cleanedTranscript) }
            onPreview?(sessionID, preview)
        }
        if session?.id == sessionID {
            // Set before the state changes, so observers of the state read it.
            // A writer warning can't tell the user which text stayed in the field.
            if insertionOutcome == .inserted || insertionOutcome == .unconfirmed {
                insertedNotice = draftNotice ?? outcome.notice
            }
            apply(event)
            session = nil
        } else {
            endDetached(sessionID)
            if let draftNotice {
                onDetachedResult?(.draftNotice(draftNotice))
            } else if shown == .shown, let draft {
                // A highlight can be offscreen or indistinguishable from
                // the underline. Confirm even an unchanged result explicitly.
                _ = draft.draft.highlightReplacement()
                if let notice = outcome.notice { onDetachedResult?(.draftNotice(notice)) }
                else { onDetachedResult?(.outcome(result)) }
            } else if case .inserted = insertionOutcome,
               let notice = outcome.notice {
                onDetachedResult?(.insertedWithNotice(notice))
            } else {
                onDetachedResult?(.outcome(result))
            }
        }
        reportStageTimes(stages, sessionID: sessionID, requestedAt: startedAt)
    }

    /// A keyboard left this dictation's draft in the field as heard
    /// (iPhone: it says so after the app sent the written text). A job
    /// still running keeps it in its meta. False once the job has ended:
    /// the caller marks its History row (`HistoryStore.markKept`).
    public func recordKeptDraft(_ kept: KeptDraft, sessionID: UUID) -> Bool {
        guard job(sessionID) != nil else { return false }
        updateMeta(sessionID) { $0.keptDraft = kept }
        return true
    }

    /// The session with this id, whether it owns the pill or was detached.
    private func job(_ id: UUID) -> Session? {
        session?.id == id ? session : detached[id]
    }

    private func endDetached(_ id: UUID) {
        detached[id] = nil
        detachedTasks[id] = nil
    }

    /// One line per dictation from key-up to the result, so a slow one can be
    /// blamed on the mic teardown, the transcript, the writing model or the
    /// typing. History shows the same steps.
    private func reportStageTimes(_ stages: DictationSteps, sessionID: UUID, requestedAt: Date) {
        func ms(_ seconds: TimeInterval?) -> String { seconds.map { "\(Int($0 * 1000))ms" } ?? "-" }
        let total: TimeInterval? = now().timeIntervalSince(requestedAt)
        Log.session.notice("timing \(sessionID.uuidString, privacy: .public): finalize \(ms(stages.finishRecording), privacy: .public), upload \(ms(stages.transcription), privacy: .public), insert \(ms(stages.insert), privacy: .public), key-up to done \(ms(total), privacy: .public)")
        onStageTimes?(stages)
    }

    private func failTranscription(sessionID: UUID, error: Error) async {
        // Queue only a local preflight block or an offline recording. A
        // provider rejection stays failed even if the key has since changed.
        if let reason = error as? TranscriptionError, reason == .offline || reason == .approvalRequired {
            guard job(sessionID) != nil else { return }
            updateMeta(sessionID) {
                $0.status = .queuedForRetry
                $0.errorCode = reason == .offline ? "offline" : "approval"
            }
            if reason == .approvalRequired {
                NotificationCenter.default.post(name: RetryQueue.waitingForApproval, object: nil)
            }
            if session?.id == sessionID {
                apply(reason == .approvalRequired ? .waitingForApproval : .queuedForRetry)
                session = nil
            } else {
                onDetachedResult?(.outcome(reason == .approvalRequired ? .waitingForApproval : .queuedForRetry))
                endDetached(sessionID)
            }
            return
        }
        if let job = detached[sessionID] {
            failDetached(job, error: error)
            return
        }
        guard session?.id == sessionID else { return }
        // Empty transcript: silence is judged by AUDIO ENERGY, not duration —
        // a long quiet hold is "no speech", never "Failed" (F9b; dogfood bug).
        // Speech energy present but no transcript = real failure, retryable (F9a).
        if case .some(.emptyTranscript) = error as? TranscriptionError {
            let peak = session?.peakLevel ?? 1.0
            let duration = session?.meta.audioDurationSeconds ?? 0
            // Energy decides; the duration escape hatch only covers true blips —
            // a LOUD "Hi!" with a dropped transcript is a real failure (F9a),
            // however short now that recording stops at key-up.
            if peak < Self.silencePeakThreshold || (duration < 0.6 && peak < Self.shortClipSpeechPeak) {
                lastSilenceReason = .noSpeech
                apply(.silenceOnly)
                discardSessionArtifacts()
                session = nil
                return
            }
            // Loud room, nothing rising above it. The model is right that there is
            // no speech here, and calling it a failure hands the user an error
            // earcon, a red pill and a Retry that can never succeed — for the same
            // gesture that reads as a soft "didn't catch that" in a quiet room.
            // Classify honestly, but KEEP the recording: a high absolute peak means
            // we might be wrong, and Retry has to still exist when we are.
            if let snr = noiseFloor.measuredSNR,
               snr < Self.emptyTranscriptSNRThreshold {
                Log.audio.info("empty transcript with only \(snr, format: .fixed(precision: 1))dB above the room — no speech, not a failure")
                // NOT .silent: HistoryStore's visible filter ends with
                // `AND status != 'silent'`, and RetentionPolicy treats .silent as
                // purge-eligible — so a .silent row is invisible AND its audio is
                // deleted, while the pill says "saved to History". .failed is in
                // the visible set and gets a Retry button, and "tooNoisy" is not
                // in retryableRecords()'s auto-drain list, so nothing re-uploads
                // on its own.
                updateMeta { $0.status = .failed; $0.errorCode = "tooNoisy" }
                lastSilenceReason = .tooNoisy
                apply(.silenceOnly)
                session = nil
                return
            }
        }
        let (failure, code, detail) = Self.classify(error)
        updateMeta { $0.status = .failed; $0.errorCode = code; $0.errorMessage = detail }
        apply(.transcriptFailed(failure))
        session = nil
    }

    /// A detached job has no pill of its own: a no-speech result is dropped
    /// quietly, and anything else is kept in History and reported.
    private func failDetached(_ job: Session, error: Error) {
        defer { endDetached(job.id) }
        if case .some(.emptyTranscript) = error as? TranscriptionError,
           job.peakLevel < Self.silencePeakThreshold
            || ((job.meta.audioDurationSeconds ?? 0) < 0.6 && job.peakLevel < Self.shortClipSpeechPeak) {
            try? FileManager.default.removeItem(at: job.folder)
            onSessionDiscard?(job.id)
            return
        }
        let (failure, code, detail) = Self.classify(error)
        updateMeta(job.id) { $0.status = .failed; $0.errorCode = code; $0.errorMessage = detail }
        onDetachedResult?(.failure(failure))
    }

    private static func classify(_ error: Error) -> (DictationFailure, String, String?) {
        let failure: DictationFailure
        let code: String
        var detail: String?
        switch error as? TranscriptionError {
        case .offline: failure = .network; code = "offline" // handled above
        case .approvalRequired: failure = .auth; code = "approval" // handled above
        case .badRequest(let message):
            failure = .badRequest; code = "bad_request"; detail = message
        case .modelUnavailable(let model, let message):
            failure = .modelAccess; code = "model"
            detail = message ?? "model \(model) not accessible"
        case .network: failure = .network; code = "network"
        case .auth: failure = .auth; code = "auth"
        case .rateLimitedDaily: failure = .quotaExhausted; code = "quota"
        case .noBalance: failure = .quotaExhausted; code = "no_balance"
        case .rateLimitedTransient: failure = .rateLimited; code = "rate_limit"
        case .timeout: failure = .timeout; code = "timeout"
        case .emptyTranscript: failure = .validation; code = "empty"
        case .safetyBlocked: failure = .safetyBlocked; code = "safety"
        case nil: failure = .network; code = "unknown"
        }
        return (failure, code, detail)
    }

    private func cancelSession(startTimedOut: Bool = false) {
        // The machine decides first; side effects only on an ACCEPTED cancel
        // (audit finding #10 — a rejected cancel must not corrupt meta/session).
        guard apply(startTimedOut ? .engineFailed(.noAudio) : .cancel) else {
            coachingHint = nil
            return
        }
        // A job waiting for the previous insert cannot unwind until that
        // ticket opens. Retire only the cancelled preview immediately.
        if let id = session?.id, let preview = drafting.removeValue(forKey: id) {
            preview.stage?.stopShowing()
            onPreview?(id, .clear)
        }
        screenContextCollector?.cancel()
        screenContextCollector = nil
        inFlightTask?.cancel() // stop the network work too (audit L8)
        inFlightTask = nil
        // The stream closes now, not after the engine drains: it bills while open.
        live?.cancel()
        live = nil
        micRMS = 0
        audioFlowing = false
        toneReady = false
        coachingHint = nil

        // Teardown is async (it drains the HAL tail), so the keep-or-discard
        // decision — which needs the real recorded duration — completes after it.
        // The pill already shows the cancellation or timeout.
        // A new recording may start while the stop drains, so the decision
        // is made for the session cancelled here, not whichever is current.
        let cancelled = session
        // ⌘Esc with a Command trigger: the ⌘ press already began finalizing,
        // so the real duration arrives with that stop, not from meta.
        if let stop = capture == nil ? pendingStop : stopCapture() {
            pendingStop = nil
            Task { @MainActor [weak self] in
                let (result, _) = await stop.value
                self?.completeCancel(cancelled, result: result, startTimedOut: startTimedOut)
            }
            return
        }
        completeCancel(cancelled, result: nil, startTimedOut: startTimedOut)
    }

    private func completeCancel(_ cancelled: Session?, result: AudioCaptureResult?, startTimedOut: Bool) {
        guard let cancelled else { return }
        let isCurrent = session?.id == cancelled.id
        guard var target = isCurrent ? session : cancelled else { return }
        // Post-finalize cancels have no live capture — fall back to the duration
        // finalizeSession already persisted, or Esc-during-transcription reads 0
        // and destroys a recording of ANY length (production pass 2, P0).
        let duration = result?.durationSeconds ?? target.meta.audioDurationSeconds ?? 0
        let hasTranscript = target.meta.rawTranscript != nil
        // A delayed start can supply audio after the user saw the mic error.
        let keepAudio = !startTimedOut && duration >= Self.cancelKeepThreshold
        if target.context.voiceStop?.body.isEmpty != true, hasTranscript || keepAudio {
            // Long cancels stay recoverable — History shows them with Retry.
            target.meta.status = .cancelled
            target.meta.audioDurationSeconds = target.meta.audioDurationSeconds ?? duration
            target.meta.write(to: target.folder)
            onSessionUpdate?(target.meta, target.folder)
            // Said once the duration is known, so a cancel that leaves no
            // trace never promises a row that is not there.
            if isCurrent, state == .cancelled { coachingHint = "Cancelled. Kept in History with Retry" }
        } else {
            // Blips and short deliberate cancels leave no trace: the pill already
            // gave feedback in the moment; hidden audio is pure liability.
            try? FileManager.default.removeItem(at: target.folder)
            onSessionDiscard?(target.id)
        }
        if isCurrent { session = nil }
    }

    /// Removes the session folder and asks the app to drop its History row.
    private func discardSessionArtifacts() {
        guard let session else { return }
        try? FileManager.default.removeItem(at: session.folder)
        onSessionDiscard?(session.id)
    }

    // MARK: - Machine plumbing

    @discardableResult
    private func apply(_ event: DictationEvent) -> Bool {
        guard let next = DictationStateMachine.transition(state, on: event) else {
            Log.session.debug("ignored event \(String(describing: event), privacy: .public) in \(String(describing: self.state), privacy: .public)")
            return false
        }
        // Stop, Cancel and startup failure (including timeout) end input
        // before any observer, writer warm-up or field lookup can block.
        #if os(macOS)
        if next == .finalizing || next == .transcribing || next.isTerminal {
            let pressedAt = inputBoundary.transition(to: next, drained: capturesInFlight == 0)
            if next == .finalizing { finalizeRequestedAt = pressedAt ?? now() }
        }
        #else
        if next == .finalizing || next.isTerminal {
            let end = DispatchTime.now().uptimeNanoseconds
            if let capture, draining[ObjectIdentifier(capture)] == nil { capture.endInput(at: end) }
            if next == .finalizing { finalizeRequestedAt = now() }
        }
        #endif
        state = next
        Log.session.info("state → \(String(describing: next), privacy: .public)")
        return true
    }

    private func updateMeta(_ mutate: (inout SessionMeta) -> Void) {
        guard let id = session?.id else { return }
        updateMeta(id, mutate)
    }

    private func updateMeta(_ id: UUID, _ mutate: (inout SessionMeta) -> Void) {
        guard var job = job(id) else { return }
        mutate(&job.meta)
        job.meta.write(to: job.folder)
        if session?.id == id { session = job } else { detached[id] = job }
        onSessionUpdate?(job.meta, job.folder)
    }
}
