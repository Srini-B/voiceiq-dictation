import AVFoundation
import Combine
import Foundation
import Network
import VoiceIQSpeech

@MainActor public final class MeetingEngine: ObservableObject {
    /// Notes reason at effort medium, and reasoning grows with the meeting.
    /// MEASURED 2026-11-28: AMI ES2004a (17 min) took 33–59 s, so a 2-hour
    /// call can need about 7 minutes; the notes run in the background.
    nonisolated static let notesDeadline: TimeInterval = 900

    /// The recorder: offering, recording, or free. Notes are made apart from
    /// it, so a stopped meeting never holds the recorder while it is written up.
    @Published public private(set) var phase: MeetingPhase = .idle
    /// Pause keeps the recording phase, ID and devices. Only the display
    /// clock moves forward on resume, never the meeting's calendar start.
    @Published public private(set) var pausedAt: Date?
    public private(set) var timerStart = Date()
    public var isPaused: Bool { pausedAt != nil }

    public func setPaused(_ paused: Bool) {
        guard isRecording, let mic, paused != isPaused else { return }
        let now = MeetingClock.now
        mic.clock.setPaused(paused, at: now)
        let date = Date()
        #if os(iOS)
        // A paused Stop saves only whole buffers that reached the file.
        let elapsed = paused ? mic.writtenDuration : mic.clock.snapshot.elapsed(at: now)
        #else
        if paused && micMute.missingBuffers { micMute.missingBuffers = false }
        let elapsed = mic.clock.snapshot.elapsed(at: now)
        #endif
        timerStart = date.addingTimeInterval(-elapsed)
        #if os(macOS)
        endState.resetCountdown()
        #endif
        if paused { endingAt = nil; asksToStop = false }
        pausedAt = paused ? date : nil
    }
    /// Meetings whose transcript and notes are being made in the background,
    /// with the step each is on (`.transcribing` or `.summarizing`).
    @Published public private(set) var processing: [MeetingID: MeetingStatus] = [:]
    public var onNotice: ((String) -> Void)?
    /// The notes for a stopped recording are saved. The caller shows the same
    /// success mark a finished dictation gets.
    public var onNotesReady: (() -> Void)?
    /// A call was noticed while idle. The caller decides whether to record; nothing starts on its own.
    public var onCallDetected: ((CallSource) -> Void)?
    /// Withdraw any visible or queued offer, including when detection is disabled.
    public var onCallEnded: (() -> Void)?
    public var autoDetect: Bool = false {
        didSet {
            if autoDetect { detector.start(); return }
            detector.stop()
            detectedSource = nil
            if case .callDetected = phase { phase = .idle }
            // A manual start can leave an offer queued behind dictation.
            if oldValue { onCallEnded?() }
        }
    }

    public let store: MeetingStore
    /// Both providers; the one Settings picks transcribes and writes each step.
    private let clients: CloudClients
    /// Whether the chosen provider has a key in use; read when a meeting is processed.
    private let hasKey: @Sendable () -> Bool
    /// The on-device speaker model, which splits the far side's voices
    /// (`farSideDiarizer`). The cloud provider always transcribes.
    private let localMeeting: LocalMeetingRunner?
    private lazy var detector = CallDetector()
    private var mic: MicTap?, system: SystemAudioTap?
    private var writeFailure: MeetingWriteFailure?
    private var currentFolder: URL?, currentMeta: MeetingMeta?
    public var recordingTitle: String {
        if let title = currentMeta?.calendarEvent?.title, !title.isEmpty { return title }
        return currentMeta?.source.map(Self.name) ?? "Meeting"
    }
    /// The end panel counts down to this deadline while the pill stays live.
    @Published public private(set) var endingAt: Date?
    /// An early question only. Ignoring it doesn't start a countdown.
    @Published public private(set) var asksToStop = false
    /// Whether to read speaker name tags off the screen while recording.
    #if os(macOS)
    private var screenNames: ScreenNameSampler?
    private var following: Task<Void, Never>?
    private var spaceWatch: Task<Void, Never>?
    @Published public private(set) var lowDiskSpace = false

    /// A call app can start a helper mid-call (Chrome's audio service after a
    /// crash) or move to another mic; every few seconds the recording follows.
    private static func follow(_ source: CallSource, mic: MicTap, system: SystemAudioTap) -> Task<Void, Never> {
        Task.detached(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let call = CallDetector.processes(for: source) else { continue }
                system.follow(processes: call.objects)
                if let device = call.inputDevice { mic.use(device: device) }
            }
        }
    }

    /// A start was refused because microphone access is off. The caller says
    /// why, as a refused dictation does (`MicrophoneAccess.offNotice`).
    public var onMicrophoneOff: ((String) -> Void)?
    /// Read at every start; tests set it.
    var microphoneStatus: () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }

    @Published public private(set) var micMute: RecordingMic = .live

    private var dictationInput: DictationInputBoundary?
    private var dictationDrain: AnyCancellable?

    /// Share the tap's Stop boundary. Only buffers without a host time
    /// need to stay silent through the end of the drain.
    public func followDictation(_ coordinator: DictationCoordinator) {
        dictationInput = coordinator.inputBoundary
        dictationInput?.attachMeeting(mic)
        dictationDrain = coordinator.$capturesInFlight.filter { $0 == 0 }.sink { [weak self] _ in
            self?.mic?.finishDictationDrain()
        }
    }

    public func toggleMicMute(displayed: RecordingMic) {
        guard isRecording, let mic, micMute.acceptsToggle(from: displayed) else { return }
        mic.toggleMute(displayed: displayed)
    }

    private var endWatch: Task<Void, Never>?
    private var endState = CallEndWatch()

    /// A recording started from a detected call stops on its own once the call
    /// is over, after a countdown the user can stop or cancel. The rules follow
    /// FluidVoice's (altic-dev/FluidVoice, `MeetingEndCountdown`); the code is ours.
    private func watchForCallEnd(_ source: CallSource, mic: MicTap, system: SystemAudioTap) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let prompting = self?.endingAt != nil || self?.asksToStop == true
                try? await Task.sleep(for: .seconds(prompting ? 1 : 5))
                guard let self, !Task.isCancelled else { return }
                if isPaused { continue }
                let start = timerStart
                let signal = await Task.detached { CallDetector.endSignal(for: source) }.value
                // A stop during the query cancelled this watcher and cleared
                // the countdown; don't set it again.
                guard !Task.isCancelled else { return }
                if isPaused || start != timerStart { continue }
                let now = Date()
                let heard = max(mic.sound.lastSound, system.sound.lastSound)
                if endState.update(signal, now: now, lastSound: heard) {
                    stopRecording()
                    return
                }
                if asksToStop != endState.asksToStop { asksToStop = endState.asksToStop }
                if endingAt != endState.deadline {
                    endingAt = endState.deadline
                    if let endingAt {
                        Log.meeting.info("call ended — stopping in \(Int(endingAt.timeIntervalSince(now)), privacy: .public)s unless kept")
                    } else { Log.meeting.info("call end cancelled — recording continues") }
                }
            }
        }
    }
    #endif

    /// Keep recording applies to the early question and the countdown.
    public func keepRecordingAfterCallEnd() {
        guard endingAt != nil || asksToStop else { return }
        asksToStop = false
        endingAt = nil
        #if os(macOS)
        endState.keepRecording()
        #endif
    }

    /// The call the detector currently sees, whether or not it was accepted.
    @Published public private(set) var detectedSource: CallSource?

    public init(clients: CloudClients, store: MeetingStore = MeetingStore(),
                hasKey: @escaping @Sendable () -> Bool = { KeychainStore.loadAPIKey() != nil },
                localMeeting: LocalMeetingRunner? = nil) {
        self.clients = clients; self.store = store
        self.hasKey = hasKey; self.localMeeting = localMeeting
        detector.onChange = { [weak self] source in self?.detected(source) }
        failInterruptedRecordings()
        watchForService()
    }

    private let network = NWPathMonitor()
    private var online = false
    private var serviceObserver: AnyCancellable?

    /// Meetings that waited for the cloud provider go again at launch, when the network
    /// comes back, when a key is saved or approved or when the provider changes.
    private func watchForService() {
        network.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let cameOnline = path.status == .satisfied && !self.online
                self.online = path.status == .satisfied
                if !self.online { self.waitingRetry?.cancel(); self.waitingRetry = nil }
                if cameOnline { self.transcribeWaiting() }
            }
        }
        network.start(queue: .main)
        serviceObserver = KeychainStore.serviceChanges.sink { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in self?.transcribeWaiting() }
        }
    }

    public func transcribeWaiting() {
        guard hasKey() else { return }
        waitingRetry?.cancel()
        waitingRetry = nil
        waitingDelay = .seconds(300)
        retryWaitingSteps()
    }

    /// Sends again every meeting that failed only for want of the cloud provider, from
    /// the step that failed: the notes alone keep transcript edits and work
    /// for a synced meeting without audio; a transcript step (also Redo
    /// transcript and notes) transcribes the recording again.
    private func retryWaitingSteps() {
        for meta in store.list() where !isBusy(meta.id) {
            guard let step = meta.waitsForService else { continue }
            guard case .failed = meta.status else { continue }
            Log.meeting.info("meeting \(meta.id.uuid.uuidString, privacy: .public) waited for the cloud provider; sending it again")
            switch step {
            case .notes: regenerateNotes(id: meta.id)
            case .transcript: retry(id: meta.id)
            }
        }
    }

    /// The provider can come back, or a quota reset, while the network stays up,
    /// which no path change reports. So a meeting waiting with a key and a
    /// network goes again after 5 minutes, then 10, 20, up to an hour apart.
    private(set) var waitingRetry: Task<Void, Never>?
    private(set) var waitingDelay: Duration = .seconds(300)

    func scheduleWaitingRetry(online: Bool) {
        // Offline, the path change brings the meeting back; a timer would
        // only re-encode the audio and repeat the notice.
        guard waitingRetry == nil, online else { return }
        let delay = waitingDelay
        waitingDelay = min(waitingDelay * 2, .seconds(3600))
        waitingRetry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.waitingRetry = nil
            if self.online, self.hasKey() { self.retryWaitingSteps() }
        }
    }

    /// A meeting still marked `.recording`, `.transcribing` or `.summarizing`
    /// at launch belonged to a process that died (quit, or iOS ended it in the
    /// background); nothing will ever finish it, so the list would show
    /// "Recording" or "Making notes" forever. It fails with Retry and a reason
    /// that says which step was cut off; one that was writing its notes keeps
    /// its transcript and Retry writes only the notes. A waiting meeting also
    /// keeps waiting (`waitsForService`) and goes again on its own.
    ///
    /// Only Stop records a meeting's length, so a cut-off recording takes its
    /// tracks' length. So does a failed one that builds before 0.8.0
    /// recovered with a length of 0, listed as "0 s". A done one waits for
    /// `MeetingStore.measureDoneMeetings`: saved here before sync's first
    /// fetch, the repair would count as an edit and win over another
    /// device's newer edit to that meeting.
    private func failInterruptedRecordings() {
        for var meta in store.list() {
            let interrupted = meta.status == .recording || meta.status == .transcribing || meta.status == .summarizing
            var measured = false
            if meta.durationSeconds == 0, meta.importedFrom == nil, meta.status != .done, let length = store.trackLength(id: meta.id), length > 0 {
                meta.durationSeconds = length
                // The old recovery set the end from a length of 0.
                if meta.endedAt == meta.startedAt { meta.endedAt = nil }
                measured = true
            }
            // A local recording can't resume transcription in a cloud-only build.
            // Notes can still resume from the saved transcript without audio.
            let needsTranscript: Bool
            switch meta.status {
            case .recording, .transcribing: needsTranscript = true
            case .summarizing, .done: needsTranscript = false
            case .failed(let reason):
                needsTranscript = meta.waitsForService == .transcript ||
                    (meta.waitsForService == nil && meta.failedStep == .transcript && reason != LegacyOfflineRoute.notice && reason != Self.undeletedReason)
            }
            if meta.tinyASR != nil, needsTranscript {
                meta.waitsForService = nil
                meta.failedStep = .transcript
                meta.status = .failed(LegacyOfflineRoute.notice)
            } else if interrupted {
                // Retry resumes the step that was cut off, not one an earlier failure left marked.
                let step: ServiceStep = meta.status == .summarizing ? .notes : .transcript
                meta.failedStep = step
                if meta.waitsForService != nil { meta.waitsForService = step }
                meta.status = .failed(Self.interruptedReason(meta.status))
            } else if !measured {
                continue
            }
            meta.endedAt = meta.endedAt ?? meta.startedAt.addingTimeInterval(meta.durationSeconds)
            try? store.save(meta: meta)
        }
    }

    /// A discarded recording whose files stayed. Its banner has no Retry:
    /// beside this, Retry reads as retrying the delete.
    nonisolated public static let undeletedReason = "This recording was discarded, but its files could not be deleted. Delete it from the list."

    /// What the meeting shows after the app closed on it, by the step it was on.
    static func interruptedReason(_ status: MeetingStatus) -> String {
        switch status {
        case .recording: return "VoiceiQ closed while recording. What was recorded is saved. Press Retry to transcribe it."
        case .summarizing: return "VoiceiQ closed while writing the notes. The transcript is saved. Press Retry to write them."
        default: return "VoiceiQ closed while transcribing. The recording is saved. Press Retry to transcribe it."
        }
    }

    public var isRecording: Bool { if case .recording = phase { return true }; return false }

    /// How loud the mic and the call are right now, 0 to 1; nil when not
    /// recording. iPhone's call level is always 0: it hears the room only.
    public var liveLevels: (mic: Float, call: Float)? {
        guard !isPaused, let mic, let system else { return nil }
        return (mic.sound.level, system.sound.level)
    }

    /// Option-M: start when nothing is recording, stop when something is.
    public func toggleRecording() {
        switch phase {
        case .recording: stopRecording()
        case .idle, .callDetected, .failed: startRecording(source: detectedSource)
        }
    }

    /// The pill's Accept button.
    public func acceptDetectedCall() {
        guard case let .callDetected(source) = phase else { return }
        startRecording(source: source)
    }

    /// The pill's dismiss. The same call is not offered again. With `quiet`
    /// (the × button, not the offer timing out), neither is the next call from
    /// that app or site for 30 minutes, so a dropped and rejoined huddle stays
    /// quiet. FluidVoice holds back a dismissed app for 30 minutes too
    /// (altic-dev/FluidVoice, `MeetingAutoDetector`).
    public func dismissDetectedCall(quiet: Bool = true) {
        guard case let .callDetected(source) = phase else { return }
        if quiet { quietUntil[Self.offerKey(source)] = Date().addingTimeInterval(Self.dismissedQuiet) }
        phase = .idle
    }

    static let dismissedQuiet: TimeInterval = 30 * 60
    private var quietUntil: [String: Date] = [:]
    private static func offerKey(_ source: CallSource) -> String {
        switch source { case let .app(bundleID, _): return bundleID; case let .browser(_, host): return host }
    }

    /// `event`: the calendar meeting the user chose to record (Join and
    /// Record); otherwise the one under way now, when the calendar is on.
    /// `joining`: the call that meeting links to, whose window speaker names
    /// are read from once it opens.
    /// False only when the microphone is off and nothing was tried.
    @discardableResult
    public func startRecording(source: CallSource? = nil, event: CalendarMeetings.Event? = nil,
                               joining: CalendarMeetings.Upcoming.Join? = nil) -> Bool {
        if case .recording = phase { return true }
        #if os(macOS)
        // A denied or restricted mic records silence: the meeting would hold
        // the far side alone, with nothing of "You", and say so only in the
        // notes. Not yet asked still starts, so macOS shows its prompt.
        if let notice = MicrophoneAccess.pressBlocker(micStatus: microphoneStatus()) {
            Log.meeting.info("meeting not started — microphone access is off")
            // The offer is answered: the same call is not offered again.
            if case .callDetected = phase { phase = .idle; onCallEnded?() }
            onMicrophoneOff?(notice)
            return false
        }
        #endif
        let id = MeetingID(), now = Date()
        var meta = MeetingMeta(id: id, startedAt: now, source: source)
        if SettingsStore().calendarForMeetings { meta.calendarEvent = event ?? CalendarMeetings.event(at: now, source: source) }
        do {
            let folder = try store.create(meta: meta)
            let failure = MeetingWriteFailure { [weak self] in
                guard let self, currentMeta?.id == id else { return }
                stopRecording()
            }
            #if os(macOS)
            let call = source.flatMap(CallDetector.processes(for:))
            let mic = MicTap(url: folder.appendingPathComponent("mic.caf"), device: call?.inputDevice,
                             failure: failure, source: source) { [weak self] snapshot in
                guard let self, currentMeta?.id == id else { return }
                var current = snapshot
                if isPaused { current.missingBuffers = false }
                micMute = current
            }
            dictationInput?.attachMeeting(mic)
            let system = SystemAudioTap(url: folder.appendingPathComponent("system.caf"), processes: call?.objects ?? [], failure: failure, clock: mic.clock)
            #else
            let mic = MicTap(url: folder.appendingPathComponent("mic.caf"))
            mic.failure = failure
            let system = SystemAudioTap(url: folder.appendingPathComponent("system.caf"))
            #endif
            // Mic first. MEASURED 2026-09-26 (macOS 26.5, built-in mic): with the
            // tap's aggregate device already running, `AudioDeviceStart` on the
            // mic blocked the main thread for 9 s to forever while coreaudiod
            // retried "StartIOThread ... Error: 0x3C" every 14 s (4 of 7 runs).
            // Mic-then-tap started in 40 ms in every run and the tap still
            // delivered system audio.
            try mic.start()
            do { try system.start() } catch { _ = mic.stop(); throw error }
            self.mic = mic; self.system = system
            currentFolder = folder; currentMeta = meta
            writeFailure = failure
            #if os(macOS)
            spaceWatch = RecordingSpace.watch(folder) { [weak self] space in
                guard let self, currentMeta?.id == id else { return }
                switch space {
                case .normal, .low: lowDiskSpace = space == .low
                case .critical: finishRecording(diskFull: true)
                }
            }
            screenNames = ScreenNameSampler(source: source, joining: joining?.bundleIDs)
            screenNames?.clock = mic.clock
            screenNames?.start()
            if let source {
                endState = CallEndWatch()
                if let call {
                    following = Self.follow(source, mic: mic, system: system)
                    let initial = call.endSignal(for: source, locked: CallDetector.screenLocked())
                    _ = endState.update(initial, now: now, lastSound: now)
                }
                endWatch = watchForCallEnd(source, mic: mic, system: system)
            }
            #endif
            timerStart = Date().addingTimeInterval(-mic.clock.snapshot.elapsed(at: MeetingClock.now))
            phase = .recording(id, since: now)
        } catch { fail(id, error) }
        return true
    }

    public func stopRecording() {
        finishRecording(diskFull: false)
    }

    private func finishRecording(diskFull: Bool) {
        guard case let .recording(id, _) = phase, let folder = currentFolder, var meta = currentMeta else { return }
        #if os(macOS)
        spaceWatch?.cancel(); spaceWatch = nil; lowDiskSpace = false
        following?.cancel(); following = nil
        endWatch?.cancel(); endWatch = nil
        micMute = .live
        #endif
        asksToStop = false
        endingAt = nil
        let micDuration = mic?.stop() ?? 0, systemDuration = system?.stop() ?? 0
        mic = nil; system = nil; currentFolder = nil; currentMeta = nil
        defer { pausedAt = nil }
        meta.endedAt = Date(); meta.durationSeconds = max(micDuration, systemDuration)
        #if os(macOS)
        let samples = screenNames?.stop()
        screenNames = nil
        #else
        let samples: [ScreenNameSample]? = nil
        #endif
        let writeFailed = writeFailure?.occurred == true
        writeFailure = nil
        if diskFull || writeFailed {
            let reason = writeFailed ? "Recording stopped because VoiceiQ couldn’t write audio. Some audio may be missing."
                                     : "Recording stopped because disk space was low."
            do {
                try store.saveForRetry(meta, reason: reason + " Free up space, then press Retry to transcribe the recording.",
                                       samples: samples)
                phase = .idle
                onNotice?(writeFailed ? "Recording stopped · Couldn’t write audio" : "Recording stopped · Low disk space")
            } catch {
                phase = .idle
                onNotice?("Recording stopped · Free up space and reopen VoiceiQ")
            }
            return
        }
        if let samples { try? store.save(screenSamples: samples, id: id) }
        try? mark(&meta, .transcribing)
        phase = .idle
        Task { await UsageMeter.$scope.withValue(UsageScope(activity: .meeting, sessionID: id.uuid.uuidString)) {
            await process(id: id, folder: folder, meta: meta)
        } }
    }

    /// Ends the recording and deletes it: no transcript, no notes, no audio
    /// kept. Only for an explicit, confirmed Discard. A meeting still
    /// recording never goes to iCloud, so nothing half-made was sent; the
    /// delete is sent like any other. From Hex (anomalyco/hex `01e5209b`).
    public func discardRecording() {
        guard case let .recording(id, _) = phase, var meta = currentMeta else { return }
        writeFailure = nil
        #if os(macOS)
        spaceWatch?.cancel(); spaceWatch = nil; lowDiskSpace = false
        following?.cancel(); following = nil
        endWatch?.cancel(); endWatch = nil
        micMute = .live
        _ = screenNames?.stop(); screenNames = nil
        #endif
        asksToStop = false
        endingAt = nil
        let micDuration = mic?.stop() ?? 0, systemDuration = system?.stop() ?? 0
        mic = nil; system = nil; currentFolder = nil; currentMeta = nil
        // Lists reload on the phase change, so the folder goes first: deleted
        // after it, the iPhone list kept a "Processing" row for it.
        defer { phase = .idle; pausedAt = nil }
        do {
            try store.delete(id: id)
            Log.meeting.info("meeting \(id.uuid.uuidString, privacy: .public) discarded")
            onNotice?("Recording discarded")
        } catch {
            // The audio stays and the meeting is listed, so nothing goes without the user knowing.
            Log.meeting.error("discarded meeting could not be deleted: \(String(describing: error), privacy: .public)")
            meta.endedAt = Date(); meta.durationSeconds = max(micDuration, systemDuration)
            meta.status = .failed(Self.undeletedReason)
            try? store.save(meta: meta)
            onNotice?("Couldn't delete the recording — see \(MeetingFailure.listName)")
        }
    }

    /// Transcribes again from the audio and writes new notes. A retry after a
    /// failure reuses the finished windows; `fresh` (Redo transcript) hears
    /// the whole meeting again.
    public func retry(id: MeetingID, fresh: Bool = false) {
        guard !isBusy(id), let folder = store.folder(for: id), let meta = store.list().first(where: { $0.id == id }) else { return }
        // Only the notes failed (waiting, or for a reason such as no gateway
        // balance, also on Redo notes): the saved transcript, and any edits to it, stay.
        if !fresh, (meta.waitsForService ?? meta.failedStep) == .notes { return regenerateNotes(id: id) }
        guard meta.tinyASR == nil else {
            onNotice?(LegacyOfflineRoute.notice)
            return
        }
        if fresh { Self.dropTranscriptCaches(folder) }
        processing[id] = .transcribing
        Task { await UsageMeter.$scope.withValue(UsageScope(activity: .meeting, sessionID: id.uuid.uuidString)) {
            await process(id: id, folder: folder, meta: meta)
        } }
    }

    /// New notes from the saved transcript, using the speaker names typed since.
    public func regenerateNotes(id: MeetingID) {
        guard !isBusy(id), var meta = store.list().first(where: { $0.id == id }),
              let transcript = try? store.loadTranscript(id: id), !transcript.isEmpty else { return }
        processing[id] = .summarizing
        Task { await UsageMeter.$scope.withValue(UsageScope(activity: .meeting, sessionID: id.uuid.uuidString)) {
            do {
                try mark(&meta, .summarizing)
                guard hasKey() else { throw MeetingFailure.noKey }
                let notes = try await writeNotes(transcript: transcript, meta: &meta)
                try finish(id: id, meta: &meta, transcript: transcript, notes: notes)
            } catch { saveFailure(id: id, meta: &meta, error: error) }
        } }
    }

    /// Recording, or already being written up.
    public func isBusy(_ id: MeetingID) -> Bool {
        if case .recording(id, _) = phase { return true }
        return processing[id] != nil
    }

    /// Saves the step and publishes it, so the meeting shows what it is doing.
    private func mark(_ meta: inout MeetingMeta, _ status: MeetingStatus) throws {
        meta.status = status
        processing[meta.id] = status
        try store.save(meta: meta)
    }

    /// The words cached beside the audio by `MeetingTranscriber` (the
    /// `transcribe-*` windows), and the on-device transcriber builds before
    /// 0.7.18 had (`local-words-*`, and `speakers-*` from builds before 0.6).
    static func dropTranscriptCaches(_ folder: URL) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.hasPrefix("transcribe-") || name.hasPrefix("local-words-") || name.hasPrefix("speakers-") {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private func process(id: MeetingID, folder: URL, meta original: MeetingMeta) async {
        var meta = original
        do {
            let mic = try AudioMixer.speechStats(url: folder.appendingPathComponent("mic.caf"))
            let system = try AudioMixer.speechStats(url: folder.appendingPathComponent("system.caf"))
            guard mic.hasSpeech || system.hasSpeech else {
                Log.meeting.info("no speech in recording (mic \(String(format: "%.1f", mic.activeSeconds), privacy: .public)s, system \(String(format: "%.1f", system.activeSeconds), privacy: .public)s active) — skipping transcription")
                try finish(id: id, meta: &meta, transcript: [], notes: Self.emptyNotes(reason: "No speech was recorded."))
                return
            }
            try mark(&meta, .transcribing)
            guard hasKey() else { throw MeetingFailure.noKey }
            let speakerModel = localMeeting.map(Self.farSideDiarizer)
            let client = clients.active
            var transcriber = MeetingTranscriber(client: client, diarizeFarSide: speakerModel)
            // Only Retry after the explicit cost warning. Waiting jobs and
            // Split speakers again (a completed meeting) never opt in.
            transcriber.allowReplacingOldWindows = original.waitsForService == nil
                && original.status == .failed(MeetingFailure.replacementWarning(client.provider))
            let heard = try await transcriber.transcribe(folder: folder)
            meta.speakersUnsplit = MeetingTranscriber.farSideFailed(folder: folder) ? true : nil
            let room = try await SpeakerVoices.keep(heard, folder: folder, model: speakerModel)
            // Reads every meeting's voices, so off the main actor.
            let known = await Task.detached(priority: .utility) { [store] in KnownVoices(store: store, excluding: id) }.value
            let owned = room ? SpeakerVoices.findingOwner(heard, folder: folder, known: known) : heard
            let transcript = Self.corrected(owned, rules: DictionaryStore().replacementRules())
            // Named before the length check, so a short meeting's speakers are named too.
            let earlier = meta.screenNames
            meta.screenNames = ScreenSpeakerNames.byAddress(
                ScreenSpeakerNames.match(samples: store.loadScreenSamples(id: id) ?? [], transcript: transcript),
                transcript: transcript, invited: meta.calendarEvent?.attendees ?? [])
            meta.screenNames = SpeakerVoices.named(meta.screenNames, voices: SpeakerVoices.load(folder: folder),
                                                   known: known.people, typed: meta.speakerNames)
            meta.screenNames = SpeakerVoices.keepingCorrections(meta.screenNames, earlier: earlier, typed: meta.speakerNames)
            let words = transcript.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
            guard words >= Self.minimumSummarizableWords else {
                Log.meeting.info("transcript too short to summarize (\(words, privacy: .public) words)")
                try finish(id: id, meta: &meta, transcript: transcript, notes: Self.emptyNotes(reason: "Not enough speech to summarize."))
                return
            }
            try store.save(transcript: transcript, id: id)
            if let screen = meta.screenNames {
                Log.meeting.info("screen names: \(screen.speakers.count, privacy: .public) speakers named, \(screen.seen.count, privacy: .public) names seen")
                if screen.probablyMerged == true {
                    let heard = Set(transcript.map(\.speaker)).subtracting([MeetingSpeaker.you]).count
                    Log.meeting.notice("speakers probably merged: the call showed \(screen.remote ?? 0, privacy: .public) other people, the transcript has \(heard, privacy: .public) far-side speakers")
                }
            }
            try mark(&meta, .summarizing)
            try Task.checkCancellation()
            guard hasKey() else { throw MeetingFailure.noKey }
            let notes = try await writeNotes(transcript: transcript, meta: &meta)
            try finish(id: id, meta: &meta, transcript: transcript, notes: notes)
        } catch { saveFailure(id: id, meta: &meta, error: error) }
    }

    /// The on-device speaker model alone: it tells the far side's voices
    /// apart after the cloud provider transcribed them, and gives each speaker's
    /// voice for naming (`SpeakerVoices`), on the Mac and the iPhone. A
    /// missing model is downloaded without asking (on an iPhone on cellular
    /// data, once the user agrees): it is 21.6 MB, takes about a second, and
    /// nothing it hears leaves the device
    /// (activities/2026-11-26-meeting-speakers-hybrid.md). A download that
    /// failed before is tried again by the next meeting.
    /// Nil when the model cannot be had, or stays busy, within two minutes.
    /// Each meeting makes its own: once it gives nil, it gives nil at once
    /// for the rest of that meeting, so a declined cellular alert is not
    /// shown again and the meeting does not wait again.
    nonisolated static func farSideDiarizer(_ runner: @escaping LocalMeetingRunner) -> MeetingTranscriber.FarSideDiarizer {
        let unavailable = SpeakerModelUnavailable()
        return { audio in
            guard await !unavailable.isSet else { return nil }
            let id = UUID(), job = FarSideJob()
            var directory: URL?
            for attempt in 0..<60 {
                let (session, waiting) = await MainActor.run { () -> (URL?, Bool) in
                    let store = LocalModelStore.speakerDiarizer
                    // Asked once: on an iPhone on cellular data each ask is an alert.
                    // Waits while that alert is up; declined, or a download
                    // cancelled back to nothing, the meeting goes on without it.
                    @MainActor func download() -> (URL?, Bool) {
                        if attempt == 0 { store.download() }
                        if case .downloading = store.state { return (nil, true) }
                        return (nil, store.awaitsCellularAnswer)
                    }
                    switch store.state {
                    // Deleting the model stops the pass and waits for it before the files go.
                    case .ready:
                        if let session = store.acquireSession(id: id, cancel: { await job.cancel() }) { return (session, true) }
                        // Busy, or its files are gone and it reads as not downloaded now.
                        guard case .notDownloaded = store.state else { return (nil, true) }
                        return download()
                    // A download that failed before (offline, say) is tried again once per meeting.
                    case .notDownloaded, .failed: return download()
                    case .downloading: return (nil, true)
                    case .unsupported, .deleting: return (nil, false)
                    }
                }
                directory = session
                if directory != nil || !waiting { break }
                try await Task.sleep(for: .seconds(2))
            }
            guard let directory else {
                await unavailable.set()
                return nil
            }
            defer { Task { @MainActor in LocalModelStore.speakerDiarizer.releaseSession(id: id) } }
            return try await MeetingTranscriber.retryingSpeakerModel { cpuOnly in
                try await job.run {
                    try await runner(LocalMeetingRequest(diarizerDirectory: directory, audio: audio, cpuOnly: cpuOnly))
                }
            }
        }
    }

    /// The recording stays; the meeting is marked failed with a reason the
    /// Meetings list shows, and Retry runs it again with the keys stored then.
    private func saveFailure(id: MeetingID, meta: inout MeetingMeta, error: Error) {
        Log.meeting.error("meeting \(id.uuid.uuidString, privacy: .public) failed: \(String(describing: error), privacy: .public)")
        // `mark` saved the step that was running when it failed.
        let step: ServiceStep = meta.status == .summarizing ? .notes : .transcript
        let reason = MeetingFailure.reason(for: error, step: step)
        meta.status = .failed(reason)
        meta.waitsForService = MeetingFailure.waitsForService(error) ? step : nil
        meta.failedStep = step
        try? store.save(meta: meta)
        processing[id] = nil
        if meta.waitsForService != nil, hasKey() { scheduleWaitingRetry(online: online) }
        let failure = (error as? TranscriptionError) == .approvalRequired ? MeetingFailure.noKey : error as? MeetingFailure
        switch failure {
        case .incompatibleWindows: onNotice?(reason)
        case .noKey: onNotice?("\(MeetingFailure.noun) saved — \(step == .notes ? "its notes are written" : "it is transcribed") once you add or approve \(SettingsStore().cloudProvider == .gemini ? "a Gemini" : "an AssemblyAI") key")
        case nil where meta.waitsForService != nil: onNotice?("\(MeetingFailure.noun) saved — \(step == .notes ? "its notes are written" : "it is transcribed") when \(SettingsStore().cloudProvider.displayName) can be reached")
        case nil where step == .notes: onNotice?("\(MeetingFailure.noun) notes failed — see \(MeetingFailure.listName)")
        case nil: onNotice?("\(MeetingFailure.noun) transcript failed — see \(MeetingFailure.listName)")
        }
    }

    /// When the notes name every far-side voice but one and the invite names
    /// the last, that voice is named by elimination and the notes are written
    /// once more, so its tasks carry its name. MEASURED 2026-11-26: the first
    /// notes of a vendor call left "pull the usage numbers" without an owner.
    /// The name goes into `meta.screenNames`, so the transcript shows the
    /// name the notes were written with, and `finish` has nothing left to eliminate.
    private func writeNotes(transcript: [TranscriptSegment], meta: inout MeetingMeta) async throws -> MeetingNotes {
        let settings = SettingsStore(), dictionary = DictionaryStore()
        let provider = settings.cloudProvider, client = clients[provider], model = settings.writingModel(for: provider)
        let summaryLength = settings.meetingSummaryLength
        let write = { (meta: MeetingMeta) in
            try await client.meetingNotes(prompt: MeetingNotesPrompt.build(transcript: transcript, context: .init(
                startedAt: meta.startedAt, durationSeconds: meta.durationSeconds,
                app: meta.source.map(Self.name), names: meta.speakerNames, screenNames: meta.screenNames,
                ownerName: settings.meetingOwnerName, vocabulary: dictionary.sanitizedVocabulary(),
                spellings: dictionary.spellings(), writingRules: settings.customWritingRules,
                calendarEvent: meta.calendarEvent),
                summaryLength: summaryLength), transcript: transcript, model: model, deadline: MeetingEngine.notesDeadline)
        }
        let notes = try await write(meta)
        let named = ScreenSpeakerNames.byElimination(meta: meta, transcript: transcript, notes: notes)
        guard named != meta.screenNames else { return notes }
        meta.screenNames = named
        guard var again = try? await write(meta) else { return notes }
        // A name the first notes found (a self-introduction) stays when the rewrite leaves that speaker out.
        let renamed = Set((again.speakers ?? []).filter { $0.name != nil }.map(\.label))
        again.speakers = (again.speakers ?? []) + (notes.speakers ?? []).filter { $0.name != nil && !renamed.contains($0.label) }
        return again
    }

    /// The dictionary's wrong → right spellings, applied to what was heard.
    /// A meeting is transcribed without keyterms, which pull similar-sounding
    /// names toward the dictionary's (Karen became Karan on 2026-11-28), and
    /// fixed here, as dictation is. FluidVoice applies
    /// its replacements to meetings the same way (altic-dev/FluidVoice).
    nonisolated static func corrected(_ transcript: [TranscriptSegment], rules: [ReplacementEngine.Rule]) -> [TranscriptSegment] {
        transcript.map { segment in
            var segment = segment
            segment.text = ReplacementEngine.apply(rules, to: segment.text)
            return segment
        }
    }

    /// Fewer words than this and the notes model has nothing to work with; it
    /// would write a summary saying so, in whatever language the fragment is.
    static let minimumSummarizableWords = 8

    static func emptyNotes(reason: String) -> MeetingNotes {
        MeetingNotes(title: "No speech recorded", summary: reason, decisions: [], actions: [], notes: [])
    }

    private func finish(id: MeetingID, meta: inout MeetingMeta, transcript: [TranscriptSegment], notes: MeetingNotes) throws {
        try store.save(transcript: transcript, id: id)
        try store.save(notes: notes, id: id)
        meta.screenNames = ScreenSpeakerNames.byElimination(meta: meta, transcript: transcript, notes: notes)
        meta.title = notes.title; meta.status = .done; meta.notesSpeakerNames = meta.speakerNames
        if meta.waitsForService != nil { waitingDelay = .seconds(300) }
        meta.waitsForService = nil
        meta.failedStep = nil
        // Names typed while the notes were written stay, and show the notes as out of date.
        if let current = store.list().first(where: { $0.id == id }) { meta.speakerNames = current.speakerNames }
        try store.save(meta: meta)
        processing[id] = nil; onNotesReady?()
    }

    /// Detection only ever offers. A recording in progress is never stopped by
    /// the detector losing sight of the call (muting in Meet drops the mic
    /// capture it watches), and nothing starts until someone accepts. A
    /// different call seen while one is offered replaces the offer.
    func detected(_ source: CallSource?) {
        detectedSource = source
        if let source {
            if let until = quietUntil[Self.offerKey(source)], until > Date() {
                // A quiet app's call can replace another offer directly; that
                // offer's call is gone, so it must not stay up.
                if case .callDetected = phase { phase = .idle; onCallEnded?() }
                return
            }
            switch phase {
            case .idle, .failed, .callDetected: phase = .callDetected(source); onCallDetected?(source)
            case .recording: return
            }
        } else if case .callDetected = phase {
            phase = .idle
            onCallEnded?()
        }
    }
    private func fail(_ id: MeetingID, _ error: Error) {
        Log.meeting.error("meeting \(id.uuid.uuidString, privacy: .public) could not start: \(String(describing: error), privacy: .public)")
        try? store.delete(id: id)
        phase = .failed(id, String(describing: error)); onNotice?("Meeting recording failed")
    }
    public static func name(_ source: CallSource) -> String { switch source { case let .app(_, name): return name; case let .browser(_, host): return host } }
}

/// Why a meeting has no transcript or notes, in words the Meetings list can
/// show. The raw error goes to the log.
public enum MeetingFailure: Error, Equatable {
    /// The chosen provider has no key in use.
    case noKey
    case incompatibleWindows

    static func replacementWarning(_ provider: CloudProvider) -> String {
        "The old speaker labels can’t be reused. Press Retry to send the recording to \(provider.displayName) again. You may be charged again."
    }

    static let fixHint = "The recording is saved. Press Retry after fixing this."
    /// Where keys live and what the list is called on each platform.
    #if os(macOS)
    static let keysPlace = "Settings → Advanced"
    static let listName = "Meetings", noun = "Meeting"
    #else
    static let keysPlace = "Settings › Provider keys"
    static let listName = "Notes", noun = "Note"
    #endif

    /// The provider was out of reach, not wrong: no key, offline, a timeout, a
    /// transport error, a 5xx or a per-minute rate limit. A rejected key, a
    /// 4xx, an unreadable answer or the daily quota fails the same way on
    /// every retry, so it needs the user instead.
    static func waitsForService(_ error: Error) -> Bool {
        switch error {
        case MeetingFailure.noKey: return true
        case let error as TranscriptionError:
            switch error {
            case .approvalRequired, .offline, .timeout, .rateLimitedTransient: return true
            // Both clients send a URLError code as its number, a 5xx as "http_5xx".
            case .network(let code): return Int(code) != nil || code.hasPrefix("http_5") || code == "transcript_server_error"
            default: return false
            }
        default: return false
        }
    }

    /// `step` words it: a notes step keeps the transcript and writes notes again.
    static func reason(for error: Error, step: ServiceStep, provider: CloudProvider = SettingsStore().cloudProvider) -> String {
        let notes = step == .notes
        let name = provider.displayName
        let saved = notes ? "The transcript is saved and the notes are written" : "The recording is saved and is transcribed"
        let failed = notes ? "Writing notes failed" : "Transcription failed"
        switch error {
        case MeetingFailure.incompatibleWindows: return replacementWarning(provider)
        case MeetingFailure.noKey:
            return "\(listName) use your own \(name) account. Add or approve your \(name) key in \(keysPlace) to \(notes ? "write notes" : "transcribe them"). \(saved) once a key is approved."
        case let error as TranscriptionError:
            switch error {
            case .approvalRequired: return reason(for: MeetingFailure.noKey, step: step, provider: provider)
            case .auth:
                return "\(name) rejected the API key. Check it in \(keysPlace). \(fixHint)"
            case .rateLimitedDaily:
                return "The daily \(name) quota is used up. \(fixHint)"
            case .noBalance where provider == .gemini:
                return "Your Gemini project has no billing or its prepaid credit is spent. Turn on billing or add credit in Google AI Studio. \(fixHint)"
            case .noBalance:
                return "Your AssemblyAI account has no balance for this step. Notes are written on the LLM Gateway, which the free credit doesn't cover. \(fixHint)"
            case .rateLimitedTransient:
                return "Rate limited for too long. Try again in a few minutes. \(fixHint)"
            case .modelUnavailable(let model, _):
                return "Your key can't use \(model). \(fixHint)"
            case .offline:
                return "You were offline when the \(notes ? "notes were being written" : "meeting was transcribed"). \(saved) when you're back online."
            case .timeout, .network where waitsForService(error):
                return "Couldn't reach \(name). \(saved) when \(name) can be reached."
            case .network("output_truncated"):
                return "The notes for this meeting ran past the model's length limit. The transcript is saved."
            case .network:
                return "\(failed). \(fixHint)"
            case .safetyBlocked:
                return "The model declined to write notes for this meeting. \(fixHint)"
            case .badRequest, .emptyTranscript:
                return "\(failed). \(fixHint)"
            }
        default:
            return "\(failed): \(error.localizedDescription). \(fixHint)"
        }
    }
}

/// Set once the speaker model could not be had for a meeting.
private actor SpeakerModelUnavailable {
    private(set) var isSet = false
    func set() { isSet = true }
}

/// The far-side speaker pass, so deleting the speaker model can stop it and
/// wait for it: on the Mac cancelling kills its helper.
private actor FarSideJob {
    private var task: Task<LocalMeetingResult, Error>?
    private var cancelled = false

    func run(_ body: @escaping @Sendable () async throws -> LocalMeetingResult) async throws -> LocalMeetingResult {
        guard !cancelled else { throw CancellationError() }
        let task = Task { try await body() }
        self.task = task
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    func cancel() async {
        cancelled = true
        task?.cancel()
        _ = await task?.result
    }
}
