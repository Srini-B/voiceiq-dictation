import AVFoundation
import Combine
import UIKit
import VoiceIQBridge
import VoiceIQCore
import VoiceIQInference

/// Composition root for the iOS app: the same dictation pipeline as macOS,
/// driven by keyboard commands instead of a hotkey, delivering to the keyboard
/// instead of the focused field.
@MainActor
final class AppModel: ObservableObject {
    let coordinator: DictationCoordinator
    let meetings: MeetingEngine
    let session = VoiceSession()
    private let hostReturn = HostReturn()
    let setup = SetupMonitor()
    let historyStore: HistoryStore?
    let transcription: CloudTranscriptionService
    private let sleepGuard: SessionSleepGuard

    /// Shown after the one-time bounce when the app could not send the user
    /// back on its own.
    @Published var showSwipeBack = false
    @Published var banner: String?

    private let store = SharedStore.shared
    private let inserter = KeyboardInserter()
    private var retryQueue: RetryQueue?
    private var recoveryScanner: RecoveryScanner?
    private var cancellables: Set<AnyCancellable> = []
    private var commandObserver: UUID?
    private var insertedObserver: UUID?
    private var keptDraftObserver: UUID?
    /// Commands acted on in this process. Guards against acting twice when a
    /// command arrives both by Darwin ping and by URL.
    private var processed: Set<UUID> = []
    private var lastActivityRequestID: UUID?
    /// The app the current dictation is for. A box so the coordinator's
    /// context closure can read it without capturing `self` during init.
    private let target = DictationTarget()
    private var lastLevelWrite = Date.distantPast
    private var previousState: DictationState = .idle
    /// A background start failed to open the microphone. Until the app has
    /// been in the foreground again, starts go through the app.
    private var needsForeground = false

    init() {
        FormattingSettingsMigration.splitWritingRulesOnce()
        FormattingSettingsMigration.removeLiveTranscriptionSettings()
        FileLayout.removeStaleFiles()
        SettingsStore().removeRetiredSettingsOnce()
        KeychainStore.followSyncedKey()
        let clients = CloudClients.keychain()
        transcription = CloudTranscriptionService(clients: clients)
        historyStore = try? HistoryStore.standard()
        UsageMeter.store = try? UsageStore.standard()
        meetings = MeetingEngine(
            clients: clients,
            localMeeting: LocalSpeechInference.transcribeMeeting
        )
        let inserter = self.inserter
        let session = self.session
        #if DEBUG && targetEnvironment(simulator)
        let dictationTranscription: TranscriptionServicing = SimulatedTranscription.make() ?? transcription
        #else
        let dictationTranscription: TranscriptionServicing = transcription
        #endif
        coordinator = DictationCoordinator(
            // Called once per dictation, before its capture engine starts.
            audioFactory: {
                session.useDictationInput()
                #if DEBUG
                if let simulated = SimulatedMicrophone.make() { return simulated }
                #endif
                return AudioCaptureEngine()
            },
            transcription: dictationTranscription,
            insertion: inserter,
            contextProvider: { [target] in
                DictationContext(
                    targetAppBundleID: target.host,
                    targetAppName: target.host.map(AppNames.displayName(for:)),
                    focusedField: target.fields.text
                )
            },
            localFactory: {
                LocalTranscriber.makeFromSettings(audioURL: $0, cloudOnColdLoad: KeychainStore.hasModelKey,
                                                  makeSession: LocalSpeechInference.makeSession)
            }
        )
        sleepGuard = SessionSleepGuard(dictation: coordinator, meetings: meetings)
        inserter.onDeliver = { [weak self] text, draftID in self?.deliver(text, replacing: draftID) }
        inserter.onDraft = { [weak self] draft in self?.session.showDraft(draft) }
        inserter.onWriting = { [weak self] id, writing in self?.session.setWriting(id, writing) }
        inserter.destination = { [target] in target.destination }
        // The load overlaps the recording; a load longer than the recording
        // is what the user waits for in "processing".
        LocalTranscriber.onLoadEvent = { event in
            let age = SessionDiagnostics.processAge
            switch event {
            case .loaded(let model, let seconds):
                Task {
                    SessionDiagnostics.note(String(format: "%@ loaded in %.1fs (%@, %@)", model.displayName, seconds,
                                                  age, await PreparedModelCache.describe()))
                }
            case .failed(let model, let seconds):
                Task {
                    SessionDiagnostics.note(String(format: "%@ failed to load after %.1fs (%@, %@)", model.displayName, seconds,
                                                  age, await PreparedModelCache.describe()))
                }
            case .stillLoading(let model, let waited):
                SessionDiagnostics.note(String(format: "%@ still loading %.0fs after the recording; sent to the cloud provider, load goes on",
                                              model.displayName, waited))
            case .notEnoughMemory(let model, let available):
                SessionDiagnostics.note(String(format: "%@ not loaded: %llu MiB free, under 1,000 MiB",
                                              model.displayName, available >> 20))
            }
        }

        // Commands already in the App Group belong to an earlier process. Only
        // a command named in a launch URL may still be acted on.
        store.handledCommandID = store.commands.last?.id
        lastActivityRequestID = store.activityRequest?.id

        bind()
        startHistoryServices()
        DictionaryBridge.start()
        WritingRulesSync.shared.start()
        let deviceName = UIDevice.current.name
        Task { await HistorySync.shared.start(deviceName: deviceName) }
        Task { await MeetingSync.shared.start() }
        MeetingFolderSync.shared.start()
        ActionButtonBridge.toggle = { [weak self] in await self?.toggleFromActionButton() }
        RecordingPlayer.voiceSessionIsActive = { [weak self] in self?.session.isActive ?? false }
        commandObserver = DarwinNotifier.observe(.command) { [weak self] in
            Task { @MainActor in self?.drainCommands() }
        }
        insertedObserver = DarwinNotifier.observe(.inserted) { [weak self] in
            Task { @MainActor in self?.session.resultSettled() }
        }
        keptDraftObserver = DarwinNotifier.observe(.keptDraft) { [weak self] in
            Task { @MainActor in self?.recordKeptDrafts() }
        }
    }

    // MARK: - Wiring

    private func bind() {
        // The session settings changed on another device (SettingsSync): an
        // idle session takes the new window, and the Live Activity follows.
        NotificationCenter.default.publisher(for: .gtSettingDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                switch note.object as? String {
                case "warmWindowSeconds": self?.session.warmWindowChanged()
                case "showsSessionActivity": self?.session.refreshActivity()
                default: break
                }
            }
            .store(in: &cancellables)
        coordinator.$state
            .sink { [weak self] state in self?.stateChanged(state) }
            .store(in: &cancellables)
        coordinator.$micRMS
            .sink { [weak self] rms in self?.micRMSChanged(rms) }
            .store(in: &cancellables)
        coordinator.$audioFlowing
            .sink { [weak self] flowing in
                // Fires before the property changes, so the value is passed on.
                guard let self, flowing else { return }
                switch self.coordinator.state {
                case .warming, .recording: self.showRecording()
                default: break
                }
            }
            .store(in: &cancellables)
        coordinator.onSessionUpdate = { [weak self] meta, folder in
            self?.historyStore?.upsert(meta: meta, folder: folder)
            if SettingsStore().audioRetentionDays < 0, meta.rawTranscript != nil || meta.status == .silent {
                for audio in [FileLayout.audioCAF(in: folder), FileLayout.audioFLAC(in: folder), FileLayout.playbackFolder(in: folder)] {
                    try? FileManager.default.removeItem(at: audio)
                }
            }
        }
        coordinator.onSessionDiscard = { [weak self] id in
            self?.historyStore?.delete(id: id.uuidString, removeFolder: false)
        }
        coordinator.onStageTimes = { stages in
            // Splits "processed in" so a slow result can be blamed on the mic
            // teardown, the model request, or typing it in.
            var parts = [String(format: "finalize %.1fs", stages.finishRecording)]
            parts.append(String(format: "cloud transcribe %.1fs", stages.transcription))
            if let writing = stages.writing { parts.append(String(format: "writing %.1fs", writing)) }
            if let insert = stages.insert { parts.append(String(format: "insert %.1fs", insert)) }
            SessionDiagnostics.note(parts.joined(separator: ", "))
        }
        meetings.$phase.combineLatest(meetings.$pausedAt)
            .sink { [weak self] phase, pausedAt in
                guard let self else { return }
                self.session.meetingPausedAt = pausedAt
                if case .recording = phase {
                    self.session.meetingStartedAt = self.meetings.timerStart
                    self.session.refreshActivity()
                } else {
                    self.session.meetingStartedAt = nil
                }
            }
            .store(in: &cancellables)
        meetings.onNotice = { [weak self] message in self?.banner = message }
        session.onInterruptionBegan = { [weak self] in
            guard let self else { return }
            if case .recording = self.coordinator.state {
                Log.session.info("interruption — finalizing the dictation")
                self.session.holdBackgroundTime()
                self.coordinator.handle(.finalize)
            }
            if self.meetings.isRecording { self.meetings.stopRecording() }
        }
    }

    private func startHistoryServices() {
        guard let historyStore else { return }
        let retry = OnDeviceFirstTranscription(cloud: transcription, makeSession: LocalSpeechInference.makeSession)
        let scanner = RecoveryScanner(store: historyStore, transcription: retry)
        scanner.onRecovered = { [weak self] text in
            self?.banner = RecoveryNotice.message(for: .relaunch, copied: false)
            self?.deliverRecovered(text)
        }
        recoveryScanner = scanner
        let queue = RetryQueue(store: historyStore, transcription: retry)
        queue.onDrained = { [weak self] texts in
            let count = texts.count
            self?.banner = count == 1 ? "A queued dictation is ready in History" : "\(count) queued dictations are ready in History"
        }
        retryQueue = queue
        Task { [session] in
            // A keyboard start can launch the app straight into a dictation.
            await scanner.scanAndRecover(sparing: { [weak self] in self?.coordinator.activeSessionFolders ?? [] })
            // Nothing recovered: the orphan must not attach to a later recovery.
            _ = session.takeOrphan()
            queue.start()
            Task.detached(priority: .utility) { RetentionPolicy().purge() }
        }
    }

    func retry(_ record: DictationRecord) async -> String? {
        guard let retryQueue else { return nil }
        switch await retryQueue.retrySingle(record) {
        case .recovered: return "Transcribed again"
        case .alreadyDone: return "Couldn't find this recording"
        case .stillOffline: return "Still offline. It will retry when you're back online."
        case .rateLimited(let wait): return "Rate limited. Retrying in \(Int(wait.rounded()))s."
        case .blocked(.notEnoughMemory): return "Not enough free memory. Close some apps and try again."
        case .blocked: return KeychainStore.hasModelKey ? "Check your \(SettingsStore().cloudProvider.displayName) key in Settings › Speech model" : "Set up the speech model in Settings › Speech model"
        case .failed: return record.rawTranscript != nil ? "Couldn't transcribe it again. The earlier text is kept." : "Retry failed"
        case .busy: return "Already retrying"
        }
    }

    // MARK: - Commands from the keyboard

    private func drainCommands() {
        // A Start tapped over a draft keeps it first; its ping may be lost.
        recordKeptDrafts()
        let commands = store.commands
        let start = commands.lastIndex { $0.id == store.handledCommandID }.map { $0 + 1 } ?? 0
        for command in commands[start...] where command.isFresh() && !processed.contains(command.id) {
            // Without a warm session the mic is closed and cannot be opened
            // from the background. Leave the command for the launch URL the
            // keyboard opens next.
            if command.action == .start, !canStartInPlace {
                if UIApplication.shared.applicationState != .active {
                    SessionDiagnostics.note("keyboard start left for the app (mic open: \(session.canRecordInBackground), needsForeground: \(needsForeground))")
                }
                continue
            }
            if command.action == .start, UIApplication.shared.applicationState != .active {
                SessionDiagnostics.note("keyboard start in place from the background")
            }
            accept(command)
            handle(command)
        }
        if let request = store.activityRequest, request.id != lastActivityRequestID,
           Date().timeIntervalSince(request.issuedAt) < KeyboardCommand.maximumAge {
            lastActivityRequestID = request.id
            handle(request)
        }
    }

    /// Drafts a keyboard left in the field as heard: their dictations'
    /// History rows say so, with the reason (`KeptDraft`). Each draft this
    /// process offered is recorded once; reports for others are ignored.
    private func recordKeptDrafts() {
        store.reloadFromDisk()
        for report in store.keptDrafts {
            guard let draft = inserter.takeOfferedDraft(report.draftID) else { continue }
            // As on the Mac: no transcript is claimed in a field that was
            // cleared or changed around it, or that the keyboard left.
            let kept = KeptDraft(reason: report.reason, heard: report.isDraftInField ? draft.heard : nil)
            if !coordinator.recordKeptDraft(kept, sessionID: draft.sessionID) {
                historyStore?.markKept(id: draft.sessionID.uuidString, kept)
            }
            SessionDiagnostics.note("draft stayed as heard: \(report.reason)")
        }
    }

    private var canStartInPlace: Bool {
        guard session.isActive else { return false }
        if UIApplication.shared.applicationState == .active { return true }
        return session.canRecordInBackground && !needsForeground
    }

    private func accept(_ command: KeyboardCommand) {
        processed.insert(command.id)
        store.handledCommandID = command.id
    }

    private func handle(_ command: KeyboardCommand) {
        switch command.action {
        case .start:
            start(command)
        case .stop:
            stopDictation(in: command.field, surroundingText: command.surroundingText, at: command.issuedAt)
        case .cancel:
            coordinator.handle(.cancel)
        }
    }

    private func handle(_ request: ActivityRequest) {
        switch request.action {
        case .stopDictation:
            if coordinator.state.isCapturing { SessionDiagnostics.note("stopped from the Live Activity") }
            stopDictation()
        case .cancelDictation:
            SessionDiagnostics.note("cancelled from the Live Activity")
            coordinator.handle(.cancel)
        case .copyResult:
            copyWaitingResult()
        case .pauseMeeting, .resumeMeeting:
            guard case let .recording(_, since) = meetings.phase,
                  request.issuedAt >= (meetings.pausedAt ?? since) else { return }
            meetings.setPaused(request.action == .pauseMeeting)
        case .stopMeeting:
            meetings.stopRecording()
        case .endSession:
            endSession()
        }
    }

    /// Stop from the keyboard or the Live Activity. Before the microphone
    /// delivered any audio there is nothing to transcribe, so the start is
    /// cancelled quietly (Hex a2d940e3) instead of failing as "no audio".
    /// `field` is where a keyboard's Stop was tapped: the text goes there.
    /// `stoppedAt` is when it was tapped; the fields the keyboard is in after
    /// that are the ones a return is judged by (`Delivery.isFirstReturn`).
    private func stopDictation(in field: FieldIdentity? = nil, surroundingText: SurroundingText? = nil,
                               at stoppedAt: Date = Date()) {
        guard coordinator.state.isCapturing else { return }
        target.fields.stoppedAt = stoppedAt
        if let field {
            target.fields.stoppedIn = field
            target.fields.text.set(nil, surroundingText: surroundingText)
            session.dictationField = target.destination
        }
        coordinator.handle(coordinator.audioFlowing ? .finalize : .cancel)
    }

    /// Starts the command's dictation, or posts why it can't and returns that.
    @discardableResult
    private func start(_ command: KeyboardCommand) -> String? {
        if let problem = startBlocker() {
            session.post(notice: problem)
            return problem
        }
        // A refused start leaves the dictation in progress its own target.
        let previous = target.fields
        target.fields = .init(host: command.hostBundleID, origin: command.field)
        target.fields.text.set(nil, surroundingText: command.surroundingText)
        guard coordinator.handle(.begin) else {
            target.fields = previous
            let problem = coordinator.coachingHint ?? "Still working on the last one"
            session.post(notice: problem)
            return problem
        }
        session.dictationField = target.destination
        coordinator.handle(.lockIn)
        return nil
    }

    private func startBlocker() -> String? {
        if let missing = setupBlocker() { return missing }
        if meetings.isRecording { return "Notes are recording" }
        switch coordinator.state {
        case .idle, .done, .cancelled, .failed: return nil
        case .recording, .warming: return nil
        default: return "Still working on the last one"
        }
    }

    /// What no dictation can start without. Either can be taken away after
    /// onboarding: the key deleted, or the microphone switched off in Settings
    /// (iOS then ends the app, so this is read fresh on the next launch).
    private func setupBlocker() -> String? {
        #if DEBUG && targetEnvironment(simulator)
        let hasSpeechModel = DictationRoute.isAvailable || SimulatedTranscription.make() != nil
        #else
        let hasSpeechModel = DictationRoute.isAvailable
        #endif
        if !hasSpeechModel { return Self.speechModelMissing(in: "VoiceiQ") }
        if AVAudioApplication.shared.recordPermission != .granted { return "Allow the microphone in VoiceiQ" }
        return nil
    }

    /// No key and the on-device model not ready: dictation waits for the
    /// free model, which `place` offers.
    private static func speechModelMissing(in place: String) -> String {
        if case .downloading = LocalModelStore.store(for: SettingsStore().localSpeechModel).state {
            return "The speech model is still downloading"
        }
        return "Set up the speech model in \(place) to dictate"
    }

    /// Keeps the user in the app, on the screen that fixes the problem,
    /// instead of opening a session that cannot record and sending them back.
    private func showSetupProblem() {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            banner = Self.speechModelMissing(in: "Settings › Speech model")
        case .undetermined:
            banner = "VoiceiQ needs the microphone to dictate"
            setup.requestMicrophone()
            NotificationCenter.default.post(name: .voiceIQShowKeyboardSetup, object: nil)
        default:
            banner = "Microphone access is off. Turn it on in Settings to dictate."
            NotificationCenter.default.post(name: .voiceIQShowKeyboardSetup, object: nil)
        }
    }

    // MARK: - Launch URLs

    func open(_ url: URL) {
        switch BridgeURL.parse(url) {
        case .start(let id, let host):
            startFromKeyboard(commandID: id, host: host)
        case .setup:
            // The keyboard opens this only when it runs without Full Access,
            // which it cannot report through the App Group itself. The earlier
            // "seen with Full Access" proof no longer holds.
            SharedStore.shared.keyboardSeenAt = nil
            setup.refresh()
            banner = nil
            NotificationCenter.default.post(name: .voiceIQShowKeyboardSetup, object: nil)
        case .settings:
            openAppSettings()
        case nil:
            break
        }
    }

    /// The one-time bounce: the keyboard found no live session and opened the
    /// app. Start the session while in the foreground, start the dictation,
    /// then send the user back.
    private func startFromKeyboard(commandID: UUID, host: String?) {
        SessionDiagnostics.note("keyboard start through the app (session active: \(session.isActive), host: \(host ?? "unknown"))")
        needsForeground = false
        if let problem = setupBlocker() {
            SessionDiagnostics.note("keyboard start refused: \(problem)")
            showSetupProblem()
            return
        }
        if !session.isActive {
            do {
                try session.begin()
            } catch {
                banner = "Couldn't start the microphone: \(error.localizedDescription)"
                return
            }
        }
        // Freshness is checked after the session starts, which can take a moment.
        if !processed.contains(commandID), let command = store.commands.first(where: { $0.id == commandID }),
           command.isFresh() {
            accept(command)
            // A refused start stays here, with the reason, instead of
            // returning to an app where nothing is recording.
            if let problem = start(command) {
                SessionDiagnostics.note("keyboard start refused: \(problem)")
                banner = problem
                return
            }
        }
        hostReturn.returnToHost(host, isRecording: { [weak self] in
            if case .recording = self?.coordinator.state { return true }
            return false
        }) { [weak self] returned in
            if !returned { self?.showSwipeBack = true }
        }
    }

    // MARK: - Action button

    /// `ToggleDictationIntent`: stop the dictation in progress, or start one
    /// for whatever app is in front. Runs in the background inside the
    /// audio-recording intent, so the session and its Live Activity can start
    /// here without opening VoiceiQ. The keyboard follows the shared snapshot.
    /// Returns why nothing started, for the intent to show; nothing else
    /// would, since no keyboard or Live Activity is on screen.
    func toggleFromActionButton() async -> String? {
        switch coordinator.state {
        case .recording, .warming:
            SessionDiagnostics.note("action button: stop")
            stopDictation()
            return nil
        default:
            break
        }
        if let problem = startBlocker() {
            SessionDiagnostics.note("action button: blocked (\(problem))")
            session.post(notice: problem)
            return problem
        }
        do {
            try session.begin(fromActionButton: true)
        } catch {
            SessionDiagnostics.note("action button: session did not start (\(error))")
            session.post(notice: "Couldn't start the microphone")
            return "Couldn't start the microphone"
        }
        SessionDiagnostics.note("action button: start")
        let previous = target.fields
        target.fields = .init()
        guard coordinator.handle(.begin) else {
            target.fields = previous
            let notice = coordinator.coachingHint ?? "Still working on the last one"
            session.post(notice: notice)
            return notice
        }
        session.dictationField = nil
        coordinator.handle(.lockIn)
        // The intent returns once recording is underway; iOS needs the Live
        // Activity up by then.
        for _ in 0..<20 {
            if case .recording = coordinator.state { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    // MARK: - Session controls in the app

    func startSession() {
        do { try session.begin() } catch {
            banner = "Couldn't start the microphone: \(error.localizedDescription)"
        }
    }

    func endSession() {
        if case .recording = coordinator.state {
            session.holdBackgroundTime()
            coordinator.handle(.finalize)
        }
        if meetings.isRecording { meetings.stopRecording() }
        session.end()
    }

    func startMeeting() {
        guard AVAudioApplication.shared.recordPermission == .granted else {
            showSetupProblem()
            return
        }
        if !session.isActive { startSession() }
        guard session.isActive else { return }
        if case .recording = coordinator.state { coordinator.handle(.finalize) }
        meetings.startRecording()
    }

    func stopMeeting() {
        meetings.stopRecording()
    }

    func appBecameActive() {
        if let since = processingSince {
            SessionDiagnostics.note(String(format: "app opened %.0fs into processing", Date().timeIntervalSince(since)))
        }
        needsForeground = false
        // Again here: at launch the Keychain may not have been readable yet.
        #if DEBUG
        // Where the build lacks the keychain group, the seeded key is device-only,
        // and keeping consent for it would undo the seed.
        if !ProcessInfo.processInfo.arguments.contains("-seedUnconsentedAssemblyAIKey") {
            KeychainStore.keepConsentForDeviceOnlyKey()
        }
        #else
        KeychainStore.keepConsentForDeviceOnlyKey()
        #endif
        setup.refresh()
        session.refreshActivity()
        drainCommands()
        DictionaryBridge.appBecameActive()
        WritingRulesSync.shared.refresh()
        SettingsSync.shared.refresh()
        Task { await HistorySync.shared.refresh() }
        Task { await MeetingSync.shared.refresh() }
        MeetingFolderSync.shared.refresh()
        ModelWarmer.warmIfSystemUpdated()
    }

    func appEnteredBackground() {
        showSwipeBack = false
        ModelWarmer.schedule()
        SettingsSync.shared.flush()
    }

    func prepareForTermination() {
        sleepGuard.stop()
        if case .recording = coordinator.state { coordinator.handle(.finalize) }
        if meetings.isRecording { meetings.stopRecording() }
        session.end()
        SettingsSync.shared.flush()
    }

    // MARK: - Pipeline → keyboard

    private var processingSince: Date?

    private func showRecording() {
        if session.recordingStartedAt == nil { session.recordingStartedAt = Date() }
        session.dictationPhase = .recording
    }

    private func stateChanged(_ state: DictationState) {
        defer { previousState = state }
        switch state {
        case .warming, .recording:
            if case .recording = state, !(previousState.isRecording),
               UIApplication.shared.applicationState != .active {
                SessionDiagnostics.note("microphone started from the background")
            }
            // "Recording" only once audio flows (Hex a2d940e3): a Bluetooth
            // route can take seconds after the engine starts.
            if coordinator.audioFlowing {
                showRecording()
            } else {
                session.dictationPhase = .starting
            }
        case .finalizing, .transcribing, .inserting:
            session.recordingStartedAt = nil
            session.dictationPhase = .processing
            if processingSince == nil { processingSince = Date() }
            // Capture has stopped once transcription starts (finalizing may
            // still drain buffers), so a Bluetooth dictation leaves call audio here.
            if case .transcribing = state, !(previousState == .transcribing) { session.useKeepAliveInput() }
        case .idle, .done, .cancelled, .failed:
            session.dictationField = nil
            if let since = processingSince {
                // How long the transcript and cleanup took, and where the app was.
                let place = UIApplication.shared.applicationState == .active ? "foreground" : "background"
                SessionDiagnostics.note(String(format: "processed in %.1fs (%@)", Date().timeIntervalSince(since), place))
                processingSince = nil
            }
            session.recordingStartedAt = nil
            session.dictationPhase = .warm
            session.releaseBackgroundTime()
            if state != previousState, case .failed(let failure) = state, Self.isMicrophoneFailure(failure),
               UIApplication.shared.applicationState != .active {
                // iOS refused the microphone to a backgrounded app. The next tap
                // opens the app once, which always works.
                SessionDiagnostics.note("background microphone start refused (\(failure)) with mic open \(self.session.canRecordInBackground); next dictation goes through the app")
                needsForeground = true
                session.post(notice: "Tap the mic again")
            } else if state != previousState, let message = Self.notice(for: state, coordinator: coordinator) {
                session.post(notice: message)
            }
        }
    }

    private func micRMSChanged(_ rms: Float) {
        let now = Date()
        guard now.timeIntervalSince(lastLevelWrite) > 0.06 else { return }
        lastLevelWrite = now
        session.addBar(VQWave.height(rms: rms))
    }

    /// A result with a destination waits for the keyboard in that field
    /// (`Delivery.route`), however long the user is away looking something
    /// up; it is never copied unasked, because the clipboard may hold what
    /// they went to fetch. A result no keyboard took part in has nowhere to
    /// wait for, so it keeps the clipboard fallback. `draftID` names the
    /// draft a keyboard typed, which this text replaces (`KeyboardInserter`).
    private func deliver(_ text: String, replacing draftID: UUID? = nil) {
        let delivery = Delivery(text: text, destination: target.destination, stoppedAt: target.fields.stoppedAt,
                                replacesDraft: draftID)
        // The snapshot holds one result. One that still waited for its field
        // is now only in History, so the keyboard says so.
        if let waiting = store.snapshot.delivery, waiting.destination != nil,
           waiting.isPending(handledID: store.insertedDeliveryID) {
            session.post(notice: "Previous dictation is in History")
            SessionDiagnostics.note("a waiting result was replaced; it is in History")
        }
        session.deliver(delivery)
        if let destination = delivery.destination {
            SessionDiagnostics.note("result ready; waits for the keyboard in \(destination.hostBundleID ?? "its field")")
        } else {
            copyIfNotTyped(delivery)
        }
    }

    /// The launch recovery transcribed the dictation iOS ended this app in
    /// the middle of. It goes to the field it was for, like any result, when
    /// the app was ended within `Delivery.pendingWindow`. The text is ready
    /// now: the keyboard the user opened the app from does not count as
    /// having been in another field since.
    private func deliverRecovered(_ text: String) {
        guard let orphan = session.takeOrphan(), !text.isEmpty,
              Date().timeIntervalSince(orphan.lastAlive) < Delivery.pendingWindow else { return }
        session.deliver(Delivery(text: text, destination: orphan.field))
        SessionDiagnostics.note("recovered dictation waits for the keyboard in \(orphan.field.hostBundleID ?? "its field")")
    }

    /// "Copy" in the Live Activity: the user wants the waiting result now,
    /// in a field the VoiceiQ keyboard is not in.
    private func copyWaitingResult() {
        guard let delivery = store.snapshot.delivery, delivery.isPending(handledID: store.insertedDeliveryID) else { return }
        store.insertedDeliveryID = delivery.id
        UIPasteboard.general.string = LineStart.dropped(from: delivery.text)
        DispatchQueue.main.async { [store, session] in
            store.appPasteboardChangeCount = UIPasteboard.general.changeCount
            session.resultSettled()
        }
        SessionDiagnostics.note("waiting result copied from the Live Activity")
    }

    /// A result no keyboard took part in (the Action button with no keyboard
    /// on screen): the first keyboard on screen types it. When none has
    /// shortly after, it goes on the clipboard.
    private func copyIfNotTyped(_ delivery: Delivery) {
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "Copy result") {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        let endTask = {
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
            task = .invalid
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.typedCheckDelay) { [store] in
            guard store.insertedDeliveryID != delivery.id else { return endTask() }
            // Handled: a keyboard opened later must not type it as well.
            store.insertedDeliveryID = delivery.id
            let before = UIPasteboard.general.changeCount
            UIPasteboard.general.string = LineStart.dropped(from: delivery.text)
            // UIPasteboard bumps changeCount at the end of the current event
            // loop, so read it on the next pass.
            DispatchQueue.main.async {
                defer { endTask() }
                // Not something the user copied: the keyboard must not offer
                // it for the dictionary.
                store.appPasteboardChangeCount = UIPasteboard.general.changeCount
                // Whether iOS took the write from the background; the Control
                // Center path on a keyboard-case iPad depends on it.
                let landed = UIPasteboard.general.changeCount != before
                let state = UIApplication.shared.applicationState == .active ? "foreground" : "background"
                SessionDiagnostics.note(landed
                    ? "result not typed by a keyboard; copied to the clipboard (\(state))"
                    : "result not typed by a keyboard; clipboard write refused (\(state))")
            }
        }
    }

    static let typedCheckDelay: TimeInterval = 2

    static func isMicrophoneFailure(_ failure: DictationFailure) -> Bool {
        switch failure {
        case .audio, .noMicrophone: return true
        default: return false
        }
    }

    static func notice(for state: DictationState, coordinator: DictationCoordinator) -> String? {
        switch state {
        case .failed(let failure):
            switch failure {
            case .auth: return KeychainStore.hasModelKey ? "\(SettingsStore().cloudProvider.displayName) key rejected. Check it in VoiceiQ." : "The speech model couldn't run. It's saved in History."
            case .notEnoughMemory: return "Not enough free memory. Close some apps and Retry from History."
            case .modelAccess: return "Model unavailable. Check Settings › Advanced."
            case .network: return "Couldn't reach the model. It's saved in History."
            case .rateLimited: return "Rate limited. Retry from History."
            case .quotaExhausted: return "\(SettingsStore().cloudProvider.displayName) credit or quota used up. It's in History."
            case .timeout: return "Timed out. Retry from History."
            case .audio, .noMicrophone, .noAudio: return "Microphone unavailable"
            case .storage: return "Storage is full"
            case .badRequest, .validation, .safetyBlocked: return "Couldn't transcribe. It's in History."
            }
        case .done(.inserted): return coordinator.insertedNotice // "Inserted as heard" when the writer failed
        case .done(.queuedForRetry): return "Offline. It will send when you're back."
        case .done(.silent): return "Didn't catch that"
        default: return nil
        }
    }
}

extension Notification.Name {
    static let voiceIQShowKeyboardSetup = Notification.Name("voiceIQShowKeyboardSetup")
}

private extension DictationState {
    var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }

    /// Warming or recording: a Stop ends it.
    var isCapturing: Bool {
        switch self {
        case .warming, .recording: return true
        default: return false
        }
    }
}
