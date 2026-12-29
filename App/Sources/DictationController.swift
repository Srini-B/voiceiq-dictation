import AppKit
import ApplicationServices
import AVFoundation
import Combine
import VoiceIQCore

/// App-side glue: EventTapEngine → DictationCoordinator → pill HUD + earcons +
/// status item. All HUD timing lives here (experience spec is canonical).
@MainActor
final class DictationController {
    let coordinator: DictationCoordinator
    /// Idle-time capture-graph prewarming — the key press pays only start().
    private let warmEngines = WarmEnginePool()
    private let engine = EventTapEngine()
    private let globalShortcutEngine = GlobalShortcutEngine()
    private let hud = PillHUDController()
    private let earcons = EarconPlayer()
    private let outputMute = AudioOutputMute()
    private let mediaPause = MediaPause()
    private let transcriptionService: CloudTranscriptionService
    private let historyStore: HistoryStore?
    private let learner = EditLearner()
    private let meetings: MeetingEngine
    private let sleepGuard: SessionSleepGuard
    private lazy var meetingHUD = MeetingHUDController(meetings: meetings, hud: hud)
    private let updatePill = UpdatePillController()
    private var recoveryScanner: RecoveryScanner?
    private var retryQueue: RetryQueue?
    private var mainWindow: MainWindowController?
    private var onboardingWindow: OnboardingWindowController?
    private var activationObservers: [NSObjectProtocol] = []
    /// The app in front before VoiceiQ was activated.
    private var previousFrontmostApp: NSRunningApplication?
    private var cancellables: Set<AnyCancellable> = []

    private var sessionStartedAt: Date?
    private var cancelConfirmation = CancelConfirmation()
    private var elapsedTimer: Timer?
    private var slowTimer: Timer?
    private var dismissTask: Task<Void, Never>?
    /// A press refused for a denied microphone, waiting out the accidental-chord window.
    private var pendingMicrophoneRefusal: Task<Void, Never>?
    /// The start tone waits out `chordGrace`, so a press that turns out to be
    /// part of another app's shortcut stays silent. Modifiers pressed together
    /// for a shortcut arrive within it. The idea and the 40 ms come from Hex
    /// (MIT, Copyright (c) 2026 Christopher Langton, src/feedback.rs).
    private static let chordGrace: TimeInterval = 0.04
    /// The start tone waits for the microphone's first audio: it says "speak"
    /// only once capture runs, and its output never opens alongside a
    /// Bluetooth mic still starting. The idea comes from Hex (anomalyco/hex
    /// a270d1a3). Other audio is muted only after the tone.
    private var startTone = StartToneMute()
    /// Waits out the start tone, then mutes if still due. Leaving `.recording`
    /// cancels it, so it never mutes after the session ended.
    private var deferredMute: Task<Void, Never>?

    var onStatusChange: ((String) -> Void)?
    var onStatusItemState: ((StatusItemController.VisualState) -> Void)?

    init() {
        KeychainStore.migrateDevKeyFileIfPresent()
        KeychainStore.followSyncedKey()
        FileLayout.removeStaleFiles()
        SettingsStore().removeRetiredSettingsOnce()
        let clients = CloudClients.keychain()
        let service = CloudTranscriptionService(clients: clients)
        transcriptionService = service
        historyStore = try? HistoryStore.standard()
        UsageMeter.store = try? UsageStore.standard()
        meetings = MeetingEngine(
            clients: clients,
            localMeeting: LocalMeetingHelper.run
        )
        coordinator = DictationCoordinator(
            // Debug: a listed audio file plays in as the microphone (`FileAudioCapture`).
            audioFactory: { [warmEngines] () -> AudioCapturing in
                if let file = FileAudioCapture.fromDefaults() { return file }
                return warmEngines.take()
            },
            transcription: service,
            insertion: LearningInserter(learner: learner),
            contextProvider: {
                let app = NSWorkspace.shared.frontmostApplication
                // Wake Electron/Chromium a11y NOW, while the user is still
                // speaking — doing it after the transcript exists put a
                // cross-process stall between their words and seeing them.
                AccessibilityWaker.wakeIfNeeded(
                    bundleID: app?.bundleIdentifier, pid: app?.processIdentifier
                )
                let field = FocusedFieldCapture()
                if let pid = app?.processIdentifier {
                    let bundleID = app?.bundleIdentifier
                    Task.detached(priority: .userInitiated) {
                        AXInserter.captureFocusedField(pid: pid, bundleID: bundleID, into: field)
                    }
                }
                return DictationContext(
                    targetAppBundleID: app?.bundleIdentifier,
                    targetAppName: app?.localizedName,
                    targetPID: app?.processIdentifier,
                    focusedField: field
                )
            }
        )
        sleepGuard = SessionSleepGuard(dictation: coordinator, meetings: meetings)
    }

    private var needsOnboarding: Bool {
        // Completing the wizard is remembered. A permission that goes missing
        // later (macOS reset it, or a rebuilt unsigned binary lost its TCC
        // grant) is reported through the menu bar, not by re-running the
        // wizard on every launch.
        guard !SettingsStore().hasCompletedOnboarding else { return false }
        return !KeychainStore.hasModelKey
            || !KeystrokeAccess.isReady
            || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
    }

    func start() {
        applyHotkeySettings()
        registerGlobalShortcuts()
        coordinator.onVoiceStop = engine.resetGrammar
        // Intents flow through one AsyncStream consumed sequentially — independent
        // Task hops have no ordering guarantee under load (audit L35).
        let (intentStream, continuation) = AsyncStream.makeStream(of: (HotkeyIntent, Bool).self)
        engine.onIntent = { intent, fromModifier in
            continuation.yield((intent, fromModifier))
        }
        // Return often sends and clears the field (chat, email), so an edit
        // made just before it is read now rather than after the settle wait.
        engine.onReturnKeyDown = { [learner] in
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
            learner.captureBeforeReturn(frontmostPID: pid)
        }
        Task { @MainActor [weak self] in
            for await (intent, fromModifier) in intentStream {
                guard let self else { break }
                if intent == .begin || intent == .cancel { self.fixTypedTextTask?.cancel() }
                // The event tap still sees the key at the lock screen; a
                // dictation there would record the room behind a locked Mac
                // (FluidVoice ignores it too, altic-dev/FluidVoice).
                if intent == .begin, Self.screenIsLocked {
                    self.engine.resetGrammar()
                    continue
                }
                // While a dictation records (hands-free from the pill), the press
                // is its stop: the refused-begin path below finalizes it.
                // A warming session counts too: it is already the pill's.
                var capturing = self.coordinator.state == .warming
                if case .recording = self.coordinator.state { capturing = true }
                // A refused press of a modifier trigger keeps its grammar
                // session open until the chord check ends, so ⌥-letter can
                // still abort it and stay silent. ⌘Esc, and a stop while the
                // pill's session records, still reach the coordinator: an
                // earlier dictation may be finalizing or transcribing.
                if self.pendingMicrophoneRefusal != nil {
                    switch intent {
                    case .begin:
                        // A new press: it is checked below on its own and must
                        // not inherit the old refusal's timer.
                        self.dropMicrophoneRefusal()
                    case .lockIn:
                        continue // arrives with the refused begin
                    case .abortAccidental:
                        self.dropMicrophoneRefusal()
                        continue
                    case .cancel:
                        self.dropMicrophoneRefusal()
                    case .finalize:
                        // Pressed again. The grammar is idle already; a reset
                        // here would wipe a press queued behind it.
                        self.dropMicrophoneRefusal()
                        guard capturing else {
                            self.reportMicrophoneOff(MicrophoneAccess.offNotice)
                            continue
                        }
                    }
                }
                if intent == .begin, !capturing, let notice = Self.microphoneBlocker {
                    if fromModifier {
                        // .begin comes at modifier-down, before the grammar can
                        // tell a dictation press from ⌥-letter: no recording now,
                        // and the notice and Settings wait for the chord check.
                        self.deferMicrophoneRefusal(notice)
                    } else {
                        // A combo or the middle button is a whole tap: no chord.
                        self.engine.resetGrammar()
                        self.reportMicrophoneOff(notice)
                    }
                    continue
                }
                // Only the keyboard's cancel asks: the pill's × is a deliberate
                // click, and the notice would cover it. The grammar has gone idle,
                // so the second ⌘Esc arrives as an external-session cancel and
                // the dictation key still stops and inserts.
                if intent == .cancel, case .recording = self.coordinator.state,
                   !self.cancelConfirmation.cancels(recordingSince: self.sessionStartedAt, now: Date()) {
                    self.showNotice("Press ⌘Esc again to cancel", for: CancelConfirmation.window, sound: nil)
                    continue
                }
                let accepted = self.coordinator.handle(intent)
                if !accepted, intent == .begin {
                    // Refused begin: the grammar armed a phantom session, so
                    // snap it back or the next press would read as a stop. When
                    // the refusal is a session the pill started (dot click, menu
                    // item), the press is that session's stop.
                    self.engine.resetGrammar()
                    if case .recording = self.coordinator.state {
                        self.coordinator.handle(.finalize)
                    }
                }
            }
        }

        NotificationCenter.default.addObserver(forName: .voiceIQPasteMissed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.showBackgroundNotice("The text didn't go in — copied, press ⌘V to paste", for: 5.0, sound: nil)
            }
        }

        NotificationCenter.default.addObserver(forName: .voiceIQDraftKept, object: nil, queue: .main) { [weak self] note in
            let message = note.object as? String ?? DictationCoordinator.withdrawKeptNotice
            Task { @MainActor in
                self?.showBackgroundNotice(message, for: 4.0, sound: nil)
            }
        }

        NotificationCenter.default.addObserver(forName: .pillStopTapped, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.coordinator.handle(.finalize)
            }
        }
        // The same intent ⌘Esc sends, so both discard alike.
        NotificationCenter.default.addObserver(forName: .pillCancelTapped, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.coordinator.handle(.cancel)
            }
        }
        NotificationCenter.default.addObserver(forName: .pillDotTapped, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.startHandsFree()
            }
        }
        // Settings must take effect the moment they're flipped — not on the next
        // unrelated pill transition (dogfood: resting-dot toggle "didn't work").
        NotificationCenter.default.addObserver(forName: .gtSettingDidChange, object: nil, queue: .main) { [weak self] note in
            let key = note.object as? String
            Task { @MainActor in
                self?.applySettingChange(key: key)
            }
        }
        learner.onLearned = { [weak self] entries in
            let terms = entries.map(\.term).joined(separator: ", ")
            self?.showBackgroundNotice("Learned \(terms) — see Dictionary", for: 4.0, sound: nil)
        }
        meetings.onNotice = { [weak self] message in
            self?.showBackgroundNotice(message, for: max(4.0, Double(message.count) / 8), sound: nil)
        }
        meetings.onMicrophoneOff = { [weak self] notice in
            guard let self, !Self.screenIsLocked else { return }
            self.reportMicrophoneOff(notice)
            // A start from the Meetings window or the menu works without
            // Accessibility, which leaves the pill hidden.
            self.hud.show()
        }
        meetings.onNotesReady = { [weak self] in
            guard let self else { return }
            // Notes finish in the background, so they can land while a
            // meeting offer is on the pill; the check must not replace it.
            if case .meetingPrompt = self.hud.model.state { return }
            switch self.coordinator.state {
            case .idle, .done, .cancelled, .failed: self.showSuccessBadge(words: nil)
            default: break
            }
        }
        meetingHUD.setPill = { [weak self] state in self?.setPill(state) }
        meetingHUD.dictationIsActive = { [weak self] in
            guard let self else { return false }
            switch self.coordinator.state {
            case .idle, .done, .cancelled, .failed: return false
            default: return true
            }
        }
        meetingHUD.restingPill = { [weak self] in
            self.map { $0.restingPill(for: $0.coordinator.state) } ?? .idleDot
        }
        meetingHUD.notice = { [weak self] message in
            self?.showBackgroundNotice(message, for: 4.0, sound: nil)
        }
        meetingHUD.bind()
        meetingHUD.notifications = MeetingNotifications(meetings: meetings) { [weak self] meeting in
            guard let self, !Self.screenIsLocked, !meetings.isRecording else { return }
            guard !meetingHUD.dictationIsActive() else {
                meetingHUD.notice("Dictation was active. Start recording from Meetings.")
                return
            }
            if meeting.join != nil {
                joinMeeting(meeting)
            } else {
                meetings.startRecording(event: meeting.event)
            }
        }
        meetings.autoDetect = SettingsStore().meetingDetectionEnabled

        updatePill.sessionIsActive = { [weak self] in self?.isInUse ?? false }
        updatePill.notice = { [weak self] message in
            self?.showBackgroundNotice(message, for: 4.0, sound: nil)
        }
        updatePill.bind()

        // A prewarmed graph is bound to the device it was built for — rebuild it
        // the moment the input moves, so the first dictation on new AirPods is
        // as fast as the last one on the old mic.
        AudioInputDevices.startMonitoringDefaultChanges()
        AudioInputDevices.startMonitoringDeviceChanges()
        rememberCurrentInputDevices()
        applyPreferredInputDevice()
        NotificationCenter.default.addObserver(forName: .voiceIQDefaultInputChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                Log.audio.info("default input changed — refreshing the warm capture graph")
                self?.warmEngines.refresh()
            }
        }
        NotificationCenter.default.addObserver(forName: .voiceIQInputDevicesChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleInputDevicesChanged() }
        }

        activationObservers = [
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                Task { @MainActor in self?.previousFrontmostApp = app }
            },
        ]

        bind()
        startHistoryServices()

        // F15: finalize gracefully when the Mac sleeps mid-recording (audit L1).
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if case .recording = self.coordinator.state {
                    Log.session.info("system sleeping — finalizing active dictation")
                    self.coordinator.handle(.finalize)
                }
            }
        }

        // Retention shouldn't depend on relaunches (audit L11): purge every 6h.
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            Task.detached(priority: .utility) {
                RetentionPolicy().purge()
            }
        }

        if needsOnboarding {
            presentOnboarding()
            reportSetupIncomplete() // the menu must be truthful even mid-wizard
        } else {
            activateEngine()
        }

        if FnUsageAdvisor.karabinerIsPresent() {
            Log.hotkey.warning("Karabiner-Elements detected — fn capture may conflict")
        }
    }

    /// True once engine.start() has succeeded — status-line rewrites must never
    /// paint "Ready" over an unstarted engine's attention message.
    private var engineActive = false

    private func activateEngine() {
        if engine.start() {
            _ = globalShortcutEngine.start()
            engineActive = true
            if !KeychainStore.hasModelKey {
                // New-user path: dictation can't work yet — say exactly where to go.
                onStatusChange?(Self.noProviderKeyStatus)
                onStatusItemState?(.attention)
            } else if !KeystrokeAccess.mayPost {
                // The key and AX insertion work; ⌘V, Return and typing don't.
                onStatusChange?(Self.postAccessStatus)
                onStatusItemState?(.attention)
                warmEngines.prewarmNext()
            } else {
                onStatusChange?("Ready — press \(SettingsStore().dictationTrigger.displayName) to dictate")
                // Clear a lingering attention icon (auth failure, missing key).
                onStatusItemState?(.idle)
                warmEngines.prewarmNext()
            }
            // The model starts as .idleDot and the idle → hidden mapping
            // arrives through bind() on a later main-queue hop. Paint the
            // resting state first or the dot flashes for a frame at launch.
            setPill(restingPill(for: coordinator.state))
            hud.show()
            // Only now does a pill exist to paint into.
            updatePill.announceIfJustUpdated()
            // Idle time, not insert time: Sauce's one-time keyboard-layout
            // lookup otherwise lands between transcript-ready and ⌘V.
            Task { @MainActor in PasteInserter.warmKeyboardLayout() }
            // Drops draft places past their 30 days now, not at the first draft.
            _ = MacDraftPlaces.shared
        } else {
            onStatusChange?("Grant Accessibility to enable the dictation key")
            onStatusItemState?(.attention)
        }
    }

    /// macOS 27.3+ without System & App Protection Override. The grant counts
    /// only after a restart, so the line says so.
    private static let postAccessStatus = "To paste, allow VoiceiQ in System & App Protection Override and restart it"

    private func presentOnboarding() {
        guard onboardingWindow == nil else {
            onboardingWindow?.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = OnboardingWindowController(
            onFinished: { [weak self] in
                guard let self else { return }
                SettingsStore().setHasCompletedOnboarding(true)
                self.onboardingWindow?.close()
            },
            onClosed: { [weak self] in
                guard let self else { return }
                self.onboardingWindow = nil
                // Unconditional: activateEngine handles every sub-state honestly
                // (no key → attention + Settings pointer; no AX → attention +
                // grant message). The old guard left the app INERT with the menu
                // stuck on "Starting up…" (production pass 2).
                self.activateEngine()
                if self.needsOnboarding {
                    self.reportSetupIncomplete()
                }
            },
            // Try-It's reveal card reads the freshest record to show what the
            // cleanup pass did to the user's own words.
            latestRecord: { [historyStore] in historyStore?.records(limit: 1).first }
        )
        onboardingWindow = window
        window.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Names the first missing prerequisite — never leaves the construction
    /// placeholder ("Starting up…") in the menu bar.
    private func reportSetupIncomplete() {
        if !AXIsProcessTrusted() {
            onStatusChange?("Grant Accessibility to enable the dictation key")
        } else if !KeystrokeAccess.mayPost {
            onStatusChange?(Self.postAccessStatus)
        } else if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
            onStatusChange?("Allow microphone access in System Settings to dictate")
        } else {
            onStatusChange?(Self.noProviderKeyStatus)
        }
        onStatusItemState?(.attention)
    }

    private static var noProviderKeyStatus: String {
        "Add or approve your \(SettingsStore().cloudProvider.displayName) key in Settings → Advanced"
    }

    func applyHotkeySettings() {
        let settings = SettingsStore()
        engine.setTriggers(settings.dictationTriggers)
        globalShortcutEngine.reloadShortcuts()
    }

    private func applySettingChange(key: String?) {
        switch key {
        case "showIdleIndicator":
            // Re-apply only when resting — setPill maps idleDot ⇄ hidden by the
            // setting; never touch an active session's pill.
            if hud.model.state == .idleDot || hud.model.state == .hidden {
                setPill(.idleDot)
            }
        case "hidePillFromScreenSharing":
            hud.applyScreenSharingPrivacy()
        case "dictationTrigger":
            applyHotkeySettings()
            // The menu-bar status line names the key — keep it truthful, but
            // never overwrite an attention message ("Grant Accessibility…").
            if engineActive, KeychainStore.hasModelKey, KeystrokeAccess.mayPost {
                onStatusChange?("Ready — press \(SettingsStore().dictationTrigger.displayName) to dictate")
            }
        case "meetingDetection":
            meetings.autoDetect = SettingsStore().meetingDetectionEnabled
        case "preferredInputDeviceUID":
            applyPreferredInputDevice()
        case "accessibility":
            // Granted mid-onboarding: wake the engine so the Try-It screen works.
            if !engineActive {
                activateEngine()
            }
        case let key where KeychainStore.affectsModelKey(key):
            if KeychainStore.hasModelKey {
                // Covers the "I'll add it later" onboarding path, where the
                // engine was never started: a key arriving in Settings must
                // bring the whole app to life, not just flip a badge.
                // engine.start() is reentrant; hud.show() is idempotent.
                activateEngine()
            } else {
                reportSetupIncomplete()
            }
        default:
            break
        }
    }

    // MARK: - History, recovery, retry queue

    /// With "Copy recovered dictations" on, puts the recovered text on the
    /// clipboard. True only when it is there, so the pill never claims a copy
    /// that did not happen; the History row is written either way.
    private static func copyRecovered(_ texts: [String]) -> Bool {
        guard SettingsStore().copyRecoveredToClipboard,
              let text = RecoveryNotice.clipboardText(texts) else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            Log.history.error("Recovered dictation could not be copied to the clipboard")
            return false
        }
        return true
    }

    private func startHistoryServices() {
        guard let historyStore else {
            Log.history.error("HistoryStore unavailable — history features disabled")
            return
        }
        coordinator.onSessionDiscard = { id in
            historyStore.delete(id: id.uuidString, removeFolder: false)
        }
        coordinator.onSessionUpdate = { meta, folder in
            historyStore.upsert(meta: meta, folder: folder)
            // "Never keep audio": purge the moment a transcript exists (audit #2).
            if SettingsStore().audioRetentionDays < 0, meta.rawTranscript != nil || meta.status == .silent {
                for audio in [FileLayout.audioCAF(in: folder), FileLayout.audioFLAC(in: folder), FileLayout.playbackFolder(in: folder)] {
                    try? FileManager.default.removeItem(at: audio)
                }
            }
        }

        let scanner = RecoveryScanner(store: historyStore, transcription: transcriptionService)
        scanner.onRecovered = { [weak self] text in
            let copied = Self.copyRecovered([text])
            self?.showBackgroundNotice(RecoveryNotice.message(for: .relaunch, copied: copied), for: 4.0, sound: .success)
        }
        recoveryScanner = scanner

        let queue = RetryQueue(store: historyStore, transcription: transcriptionService)
        queue.onDrained = { [weak self] texts in
            let copied = Self.copyRecovered(texts)
            let message = RecoveryNotice.message(for: .queue(count: texts.count), copied: copied)
            self?.showBackgroundNotice(message, for: 4.0, sound: .success)
        }
        queue.onDrainBlocked = { [weak self] error in
            let message: String
            if error == .auth || error == .approvalRequired {
                let action = KeychainStore.hasModelKey ? "Check" : "Add or approve"
                message = "Queued dictations are waiting. \(action) your \(Self.providerName) key in Settings → Advanced."
            } else {
                message = "\(Self.providerName) quota or credit used up — queued dictations will retry later"
            }
            self?.showBackgroundNotice(message, for: 5.0, sound: nil)
        }
        retryQueue = queue

        // Both walk EVERY recording folder and read every meta.json. On the main
        // actor that grows without bound as history grows — and the hotkey is
        // already armed, so a key press would queue behind it.
        Task {
            await scanner.scanAndRecover(sparing: { [weak self] in self?.coordinator.activeSessionFolders ?? [] })
            queue.start()
            Task.detached(priority: .utility) {
                RetentionPolicy().purge()
            }
        }
    }

    /// The menu's button for the next calendar meeting.
    func joinMeeting(_ meeting: CalendarMeetings.Upcoming) {
        meetings.join(meeting)
        // Without Accessibility the pill was never shown, and a recording
        // started from the menu would have no Stop on screen.
        if meetings.isRecording { hud.show() }
    }

    func nextMeetingButton(for meeting: CalendarMeetings.Upcoming) -> NextMeetingButton? {
        meetings.nextMeetingButton(for: meeting)
    }

    func openHistory() {
        openMainWindow(section: .history)
    }

    /// The newest dictations, for the menu bar's Recent items.
    func recentDictations() -> [DictationRecord] {
        historyStore?.records(limit: 8) ?? []
    }

    func openSettings(section: String? = nil) {
        openMainWindow(section: section.flatMap(MainSection.init(rawValue:)) ?? .dictation)
    }

    func openDictionary() {
        openMainWindow(section: .dictionary)
    }

    /// The menu bar's Add to Dictionary…: the Dictionary pane, ready to type.
    func addToDictionary() {
        openMainWindow(section: .dictionary)
        mainWindow?.requestAddWord()
    }

    /// voiceiq://onboarding — re-run setup on demand (also drives headless UI checks).
    func presentOnboardingManually() {
        presentOnboarding()
    }

    private func openMainWindow(section: MainSection) {
        if mainWindow == nil {
            mainWindow = MainWindowController(
                store: historyStore,
                meetings: meetings,
                onRetry: { [weak self] record in
                    Task { @MainActor [weak self] in
                        guard let self, let queue = self.retryQueue else { return }
                        // Seconds pass before the new text arrives; say it started.
                        self.showNotice("Transcribing again…", for: 30.0, sound: nil)
                        switch await queue.retrySingle(record) {
                        case .stillOffline:
                            self.showNotice("Still offline — will retry automatically when you're back", for: 4.0, sound: nil)
                        case .rateLimited(let retryIn):
                            self.showNotice("\(Self.providerName) is rate limited — retrying in \(Int(retryIn.rounded()))s", for: 4.0, sound: nil)
                        case .busy:
                            self.showNotice("Already retrying your queued dictations…", for: 2.5, sound: nil)
                        case .failed:
                            self.showNotice(record.rawTranscript != nil
                                            ? "Couldn't transcribe it again — the earlier text is kept"
                                            : "Retry didn't work — the row has the details", for: 3.5, sound: nil)
                        case .recovered(let text):
                            let copied = Self.copyRecovered([text])
                            self.showNotice(RecoveryNotice.message(for: .retry, copied: copied), for: 3.5, sound: .success)
                        case .alreadyDone:
                            self.showNotice("Couldn't find this recording", for: 3.0, sound: nil)
                        case .blocked:
                            break // onDrainBlocked shows the notice
                        }
                    }
                },
                onDeleteAllHistory: { [weak self] in
                    guard let self else { return }
                    if let store = self.historyStore {
                        store.deleteAll(
                            removeFolders: true,
                            sparing: self.coordinator.activeSessionFolders
                        )
                    } else {
                        // No DB handle (quarantined at launch) must not turn the
                        // destructive button into a silent no-op — the folders
                        // are the actual data; sweep them directly.
                        let folders = (try? FileManager.default.contentsOfDirectory(
                            at: FileLayout.recordingsRoot, includingPropertiesForKeys: nil
                        )) ?? []
                        let active = Set(self.coordinator.activeSessionFolders.map(\.standardizedFileURL))
                        for folder in folders where folder.hasDirectoryPath && !active.contains(folder.standardizedFileURL) {
                            try? FileManager.default.removeItem(at: folder)
                        }
                    }
                    // Wiping history also forgets the paste-last buffer.
                    self.coordinator.clearLastResult()
                },
                onClosed: { [weak self] in self?.handBackActivation() }
            )
        }
        if let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = app
        }
        mainWindow?.show(section: section)
    }

    /// UI-initiated hands-free session (idle-dot click, menu item). The hotkey
    /// grammar stays idle for these; the pill's stop button ends them, and so
    /// does a press of the dictation key (its refused begin becomes the stop).
    func startHandsFree() {
        fixTypedTextTask?.cancel()
        // No session without a visible pill and a working stop path: before the
        // engine is active there is no pill surface and no fn stop gesture — a
        // hot mic with zero UI (production pass 2).
        guard engineActive else {
            if needsOnboarding {
                presentOnboarding()
            } else {
                NSSound.beep()
            }
            return
        }
        if let notice = Self.microphoneBlocker {
            // A key press refused just before is the same refusal: say it once.
            if pendingMicrophoneRefusal != nil {
                commitMicrophoneRefusal(notice)
            } else {
                reportMicrophoneOff(notice)
            }
            return
        }
        // Access came back within a refused press's chord window: the press's
        // refusal is stale, and its grammar session would read the next press
        // as a stop.
        if pendingMicrophoneRefusal != nil {
            dropMicrophoneRefusal()
            engine.resetGrammar()
        }
        coordinator.handle(.begin)
        coordinator.handle(.lockIn)
    }

    /// Cmd-Q mid-recording must not strand the words until next launch —
    /// finalize synchronously enough that the CAF is complete and meta says
    /// .recorded; next launch's RecoveryScanner picks the transcript up.
    func prepareForTermination() {
        fixTypedTextTask?.cancel()
        sleepGuard.stop()
        deferredMute?.cancel()
        outputMute.unmute()
        if case .recording = coordinator.state {
            Log.session.info("terminating — finalizing active dictation")
            coordinator.handle(.finalize)
        }
        mediaPause.resumeForTermination()
    }

    private var fixTypedTextTask: Task<Void, Never>?
    private var pastingLast = false
    private var typedTextTarget: NSRunningApplication?

    private func registerGlobalShortcuts() {
        globalShortcutEngine.onKeyDown = { [weak self] action in
            guard let self else { return }
            switch action {
            case .fixTypedText:
                typedTextTarget = nil
                guard !isInUse, !Self.screenIsLocked else { return }
                typedTextTarget = NSWorkspace.shared.frontmostApplication
            case .pasteLastTranscript:
                fixTypedTextTask?.cancel()
            case .meetingToggle:
                fixTypedTextTask?.cancel()
                self.meetingHUD.toggle()
            }
        }
        globalShortcutEngine.onKeyUp = { [weak self] action in
            guard let self else { return }
            switch action {
            case .pasteLastTranscript:
                Log.hotkey.info("paste-last shortcut fired")
                self.pasteLastTranscript()
            case .fixTypedText:
                guard let target = typedTextTarget else { return }
                typedTextTarget = nil
                guard !isInUse, !Self.screenIsLocked else { return }
                guard KeystrokeAccess.mayPost else {
                    hud.show()
                    showBackgroundNotice(KeystrokeAccess.fixTypedTextNotice, for: 6, sound: .error)
                    return
                }
                engine.setExternalSessionActive(true)
                fixTypedTextTask = Task { @MainActor in
                    defer {
                        self.fixTypedTextTask = nil
                        self.updateCancelShortcut(self.coordinator.state)
                    }
                    guard !Task.isCancelled else { return }
                    var waiting = false
                    let fixed = await FieldDraft.fixTypedText(in: target, using: self.transcriptionService) {
                        self.fixTypedTextTask?.isCancelled == false && !Self.screenIsLocked
                    } onDelay: {
                        guard self.fixTypedTextTask?.isCancelled == false, !Self.screenIsLocked else { return }
                        waiting = true
                        self.hud.show()
                        self.showBackgroundNotice("Waiting for the paste…", for: 3, sound: nil)
                    }
                    guard !Task.isCancelled, !Self.screenIsLocked else { return }
                    if !fixed || waiting {
                        self.hud.show()
                        self.showBackgroundNotice(fixed ? "Text fixed" : "Couldn’t fix this text", for: 4, sound: nil)
                    }
                }
            case .meetingToggle:
                break
            }
        }
    }

    /// Closing the main window leaves VoiceiQ active with nothing to show;
    /// give the activation back to the app the user came from.
    private func handBackActivation() {
        guard NSApp.isActive else { return }
        guard !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        let app = previousFrontmostApp.flatMap { $0.isTerminated ? nil : $0 }
            ?? Self.topmostForeignWindowOwner().flatMap { NSRunningApplication(processIdentifier: $0) }
        guard let app else {
            Log.hotkey.info("VoiceiQ has no main window; no app to hand focus back to")
            return
        }
        Log.hotkey.info("VoiceiQ has no main window; handing focus back to \(app.localizedName ?? "app", privacy: .public)")
        app.activate()
    }

    private static func topmostForeignWindowOwner() -> pid_t? {
        let own = ProcessInfo.processInfo.processIdentifier
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        return windows.first {
            let pid = $0[kCGWindowOwnerPID as String] as? pid_t
            return pid != nil && pid != own && (($0[kCGWindowLayer as String] as? Int) ?? 1) == 0
        }?[kCGWindowOwnerPID as String] as? pid_t
    }

    private func applyPreferredInputDevice() {
        guard let uid = SettingsStore().preferredInputDeviceUID,
              let device = AudioInputDevices.list().first(where: { $0.uid == uid }) else { return }
        _ = AudioInputDevices.setDefault(id: device.id)
    }

    private func handleInputDevicesChanged() {
        let devices = AudioInputDevices.list()
        let defaults = UserDefaults.standard
        let key = "seenInputDeviceUIDs"
        var seen = Set(defaults.stringArray(forKey: key) ?? [])
        if SettingsStore().preferredInputDeviceUID == nil,
           let device = devices.first(where: { !seen.contains($0.uid) }) {
            showNotice("New microphone detected: \(device.name)", for: 4.0, sound: nil)
        }
        seen.formUnion(devices.map(\.uid))
        defaults.set(Array(seen), forKey: key)
        applyPreferredInputDevice()
    }

    private func rememberCurrentInputDevices() {
        let defaults = UserDefaults.standard
        let key = "seenInputDeviceUIDs"
        guard defaults.object(forKey: key) == nil else { return }
        defaults.set(AudioInputDevices.list().map(\.uid), forKey: key)
    }

    func pasteLastTranscript() {
        fixTypedTextTask?.cancel()
        guard !pastingLast else { return }
        guard let text = coordinator.lastResult else {
            // A silent no-op reads as a broken menu item.
            showNotice("Nothing to paste yet — dictate something first", for: 2.5, sound: nil)
            return
        }
        pastingLast = true
        let app = NSWorkspace.shared.frontmostApplication
        Task { @MainActor [weak self] in
            defer { self?.pastingLast = false }
            await self?.fixTypedTextTask?.value
            guard app == NSWorkspace.shared.frontmostApplication else { return }
            let context = DictationContext(
                targetAppBundleID: app?.bundleIdentifier,
                targetAppName: app?.localizedName,
                targetPID: app?.processIdentifier
            )
            switch await InsertionCoordinator().insert(InsertionCoordinator.fitted(text, context: context), context: context) {
            case .inserted:
                break
            case .fellBackToClipboard where !KeystrokeAccess.mayPost:
                self?.showNotice(KeystrokeAccess.refusedNotice, for: 6.0, sound: nil)
            case .fellBackToClipboard, .frontmostChanged:
                self?.showNotice("Copied — press ⌘V to paste", for: 3.0, sound: nil)
            case .blockedSecureField:
                self?.showNotice("Password field — can't paste here", for: 3.0, sound: nil)
            }
        }
    }

    // MARK: - State → HUD/earcons (frame-synced: sound fires on the same tick)

    private func bind() {
        meetings.$phase.sink { [weak self] phase in
            switch phase {
            case .idle, .failed: break
            default: self?.fixTypedTextTask?.cancel()
            }
        }.store(in: &cancellables)
        meetings.$processing.sink { [weak self] jobs in
            if !jobs.isEmpty { self?.fixTypedTextTask?.cancel() }
        }.store(in: &cancellables)
        coordinator.$hasBackgroundJobs.sink { [weak self] active in
            if active { self?.fixTypedTextTask?.cancel() }
        }.store(in: &cancellables)
        coordinator.onDetachedResult = { [weak self] result in self?.reportDetached(result) }
        coordinator.$capturesInFlight
            .map { $0 > 0 }
            .removeDuplicates()
            .sink { [weak self] open in self?.hud.dictationMicIsOpen = open }
            .store(in: &cancellables)
        // Warming starts before capture setup. Cancelled captures can drain across the next press.
        coordinator.$state.combineLatest(coordinator.$capturesInFlight)
            .map { state, captures in state == .warming || captures > 0 }
            .removeDuplicates()
            .sink { [weak self] active in
                self?.meetings.excludingDictation = active && UserDefaults.standard.bool(forKey: SettingsStore.excludeMeetingDictationKey)
            }
            .store(in: &cancellables)
        coordinator.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.transition(to: state)
            }
            .store(in: &cancellables)

        coordinator.$micRMS
            .receive(on: DispatchQueue.main)
            .sink { [weak self] rms in
                self?.hud.model.level.rms = rms
            }
            .store(in: &cancellables)

        coordinator.$writingDraft
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] writing in self?.hud.model.writing = writing }
            .store(in: &cancellables)

        coordinator.$audioFlowing
            .receive(on: DispatchQueue.main)
            .sink { [weak self] flowing in self?.hud.model.micReady = flowing }
            .store(in: &cancellables)

        coordinator.$toneReady
            .receive(on: DispatchQueue.main)
            .sink { [weak self] ready in if ready { self?.playStartToneIfReady() } }
            .store(in: &cancellables)

        coordinator.$coachingHint
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hint in
                self?.showNotice(hint, for: 3.0, sound: nil)
            }
            .store(in: &cancellables)
    }

    private func playStartToneIfReady() {
        guard coordinator.toneReady, case .recording = coordinator.state,
              let pressedAt = startTone.firstAudio() else { return }
        let session = startTone.session
        let elapsed = ProcessInfo.processInfo.systemUptime - pressedAt
        let grace = max(0, Self.chordGrace - elapsed)
        let scheduled = earcons.playStart(after: grace) { [weak self] length in
            self?.muteAfterStartTone(session: session, length: length)
        }
        if scheduled {
            Log.audio.info("start tone: \((elapsed + grace) * 1000, format: .fixed(precision: 1))ms after press")
        } else {
            muteAfterStartTone(session: session, length: nil)
        }
    }

    /// Mutes other audio once the start tone of `session` has sounded for
    /// `length` (+50 ms), or at once when it did not play, if the mute is
    /// still due then.
    private func muteAfterStartTone(session: Int, length: TimeInterval?) {
        // A late callback from an earlier session must not replace this one's.
        guard session == startTone.session else { return }
        deferredMute?.cancel()
        deferredMute = Task { @MainActor [weak self] in
            if let length {
                try? await Task.sleep(nanoseconds: UInt64((length + 0.05) * 1_000_000_000))
            }
            guard let self, !Task.isCancelled else { return }
            self.deferredMute = nil
            guard self.startTone.toneEnded(session: session),
                  case .recording = self.coordinator.state,
                  SettingsStore().muteOtherAudioWhileDictating, !self.meetingIsRecording else { return }
            self.outputMute.mute()
        }
    }

    private func updateCancelShortcut(_ state: DictationState) {
        switch state {
        case .finalizing, .transcribing, .recording:
            engine.setExternalSessionActive(true)
        default:
            engine.setExternalSessionActive(fixTypedTextTask?.isCancelled == false)
        }
    }

    private func transition(to state: DictationState) {
        if case .recording = state {
            let settings = SettingsStore()
            // The mute silences the earcons too: with the start tone to come
            // or sounding, muteAfterStartTone mutes once it has finished.
            if startTone.recording(muteDue: settings.muteOtherAudioWhileDictating && !meetingIsRecording) {
                outputMute.mute()
            }
            // Audio that flowed while warming had no tone yet.
            playStartToneIfReady()
            if settings.pauseMediaWhileDictating, !meetingIsRecording {
                mediaPause.pause()
            }
        } else {
            startTone.leftRecording()
            deferredMute?.cancel()
            deferredMute = nil
            outputMute.unmute()
            mediaPause.resume()
        }
        // A session the key started can end elsewhere (the pill's stop or
        // cancel). Without this the grammar still thinks it is recording and
        // swallows the next press as a stop. Not while a refused press waits
        // out its chord check: that grammar session is the press's, and a
        // reset would hide a following ⌥-letter from the check.
        if state.isTerminal, pendingMicrophoneRefusal == nil {
            engine.resetGrammar()
        }
        dismissTask?.cancel()
        switch state {
        case .warming, .recording: break
        default:
            // Never after the stop, cancel or error sound. Covers .cancelled,
            // which also retracts a tone already sounding.
            earcons.cancelPendingStart()
        }

        updateCancelShortcut(state)

        // Background notices deferred during an active session flush once it ends.
        if case .idle = state { flushPendingNotice() }
        if state.isTerminal { flushPendingNotice() }

        switch state {
        case .idle:
            clearSlowTimer() // an in-flight dictation may have moved to the background
            setPill(restingPill(for: .idle))
            onStatusItemState?(restingStatus)
            meetingHUD.dictationBecameIdle()

        case .warming:
            sessionStartedAt = Date()
            // The tone plays on $toneReady, still no
            // sooner than chordGrace after the press.
            startTone.warming(pressedAt: ProcessInfo.processInfo.systemUptime, soundsOn: earcons.enabled)
            hud.repositionToActiveScreen() // follow the dictation display (audit L14)
            setPill(.listening(locked: false))
            startElapsedTimer()
            onStatusItemState?(.listening)

        case .recording(let locked):
            setPill(.listening(locked: locked))
            onStatusItemState?(.listening)

        case .finalizing:
            earcons.play(.stop)
            stopElapsedTimer()
            setPill(.processing)
            armSlowTimer()
            onStatusItemState?(.processing)

        case .transcribing, .inserting:
            setPill(.processing)
            onStatusItemState?(.processing)

        case .done(let outcome):
            clearSlowTimer()
            onStatusItemState?(restingStatus)
            handleOutcome(outcome)

        case .cancelled:
            clearSlowTimer()
            stopElapsedTimer()
            onStatusItemState?(restingStatus)
            // An accidental chord cancels within the grace or while the start
            // tone still sounds: take the tone back.
            earcons.retractStart()
            // Short accidental taps stay silent; deliberate cancels get the soft damp.
            if let startedAt = sessionStartedAt, Date().timeIntervalSince(startedAt) > 0.5 {
                earcons.play(.cancel)
            }
            setPill(restingPill(for: .idle))

        case .failed(let failure):
            clearSlowTimer()
            stopElapsedTimer()
            earcons.play(.error)
            // Key/permission problems persist beyond the toast — the menu bar
            // icon carries the attention state until resolved (audit L12).
            onStatusItemState?(failure == .auth || failure == .modelAccess ? .attention : restingStatus)
            if failure == .rateLimited {
                // The copy promises a retry; the path monitor never fires for a
                // throttle, so the queue needs a timed one.
                retryQueue?.scheduleDrain(after: TimeoutPolicy.rateLimitWait)
            }
            showError(Self.copy(for: failure))
        }
    }

    /// Anything an update relaunch would cut short: a dictation, a meeting
    /// (detected, recording, or making notes), or a History retry.
    private var isInUse: Bool {
        if fixTypedTextTask != nil || pastingLast { return true }
        switch coordinator.state {
        case .idle, .done, .cancelled, .failed: break
        default: return true
        }
        guard meetings.processing.isEmpty, retryQueue?.draining != true, !coordinator.hasBackgroundJobs else { return true }
        switch meetings.phase {
        case .idle, .failed: break
        default: return true
        }
        if case .meetingPrompt = hud.model.state { return true }
        return false
    }

    private var meetingIsRecording: Bool {
        if case .recording = meetings.phase { return true }
        return false
    }

    // Foreground transitions can arrive after a detached approval wait.
    private var restingStatus: StatusItemController.VisualState {
        KeychainStore.hasModelKey ? .idle : .attention
    }

    private static var approvalNotice: String {
        KeychainStore.hasModelKey ? "Saved to History. Queued for transcription."
            : "Saved to History. Add or approve your key in Settings → Advanced to transcribe."
    }

    private func handleOutcome(_ outcome: DictationOutcome) {
        switch outcome {
        case .inserted:
            if let notice = coordinator.insertedNotice {
                showNotice(notice, for: 4.0, sound: .success)
            } else {
                showSuccessBadge(words: coordinator.lastResult.map { $0.split(separator: " ").count })
            }
        case .copiedToClipboard where !KeystrokeAccess.mayPost:
            // macOS 27.3+ refused the paste; nothing else says why.
            showNotice(KeystrokeAccess.refusedNotice, for: 6.0, sound: .error)
            onStatusItemState?(.attention)
        case .copiedToClipboard:
            earcons.play(.success)
            showNotice("Copied — press ⌘V to paste", for: 4.0, sound: nil)
        case .awaitingChip:
            showNotice("You switched apps — press ⌘V to paste", for: 5.0, sound: nil)
        case .heldForSecureField:
            showNotice("Password field — saved to History", for: 4.0, sound: nil)
        case .queuedForRetry:
            showNotice("You're offline — saved to History", for: 4.0, sound: nil)
        case .waitingForApproval:
            showNotice(Self.approvalNotice, for: 5.0, sound: nil)
        case .silent:
            consecutiveSilentSessions += 1
            if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
                showNotice(MicrophoneAccess.offNotice, for: 5.0, sound: nil)
                onStatusItemState?(.attention)
            } else if MacLid.mutesDefaultInput {
                showNotice("The lid is closed, so the built-in mic is off — open it or connect a mic", for: 5.0, sound: nil)
            } else if coordinator.lastSilenceReason == .tooNoisy {
                // A loud room with nothing above it. The recording is kept, so say
                // where it went — this is the one no-speech case with a Retry.
                showNotice("Too noisy to make out speech — saved to History", for: 4.0, sound: nil)
            } else if consecutiveSilentSessions >= 2 {
                // Twice in a row is a muted/zero-volume mic, not a quiet user.
                showNotice("Didn't catch any speech — check your mic's input volume in System Settings", for: 5.0, sound: nil)
            } else {
                showNotice("Didn't catch any speech", for: 2.0, sound: nil)
            }
        }
        if case .silent = outcome {} else {
            consecutiveSilentSessions = 0
        }
    }

    /// Draft feedback sits above the newer dictation's pill. Other notices wait.
    private func reportDetached(_ result: DictationCoordinator.DetachedResult) {
        switch result {
        case .outcome(.inserted), .outcome(.silent): break
        case .draftNotice(let message): hud.showDraftNotice(message)
        case .insertedWithNotice(let notice): showBackgroundNotice(notice, for: 4.0, sound: .success)
        case .outcome(.copiedToClipboard) where !KeystrokeAccess.mayPost:
            showBackgroundNotice(KeystrokeAccess.refusedNotice, for: 6.0, sound: .error)
        case .outcome(.copiedToClipboard): showBackgroundNotice("Copied — press ⌘V to paste", for: 4.0, sound: .success)
        case .outcome(.awaitingChip): showBackgroundNotice("You switched apps — press ⌘V to paste", for: 5.0, sound: nil)
        case .outcome(.heldForSecureField): showBackgroundNotice("Password field — saved to History", for: 4.0, sound: nil)
        case .outcome(.queuedForRetry): showBackgroundNotice("You're offline — saved to History", for: 4.0, sound: nil)
        case .outcome(.waitingForApproval):
            if coordinator.state == .idle || coordinator.state.isTerminal, !KeychainStore.hasModelKey {
                onStatusItemState?(.attention)
            }
            showBackgroundNotice(Self.approvalNotice, for: 5.0, sound: nil)
        case .failure(let failure):
            // Same timed drain as a foreground throttle: nothing else retries it.
            if failure == .rateLimited { retryQueue?.scheduleDrain(after: TimeoutPolicy.rateLimitWait) }
            showBackgroundNotice(Self.copy(for: failure), for: 6.0, sound: .error)
        }
    }

    /// Consecutive no-speech outcomes — two in a row means the MIC is the
    /// problem, and the user deserves better advice than a shrug.
    private var consecutiveSilentSessions = 0

    // MARK: - Pill helpers

    private func setPill(_ state: PillState) {
        // "Only while dictating" preference: the resting dot becomes nothing.
        if case .idleDot = state, !SettingsStore().showIdleIndicator {
            hud.model.state = .hidden
        } else {
            hud.model.state = state
        }
        if case .processing = state {} else {
            hud.model.slow = false
        }
    }

    /// Notices about BACKGROUND events (retry drain, recovery)
    /// must never hijack an active session's pill — they wait for it to end.
    /// Session-critical notices (cap warning, device change) still interrupt.
    private var pendingNotice: (message: String, seconds: TimeInterval, sound: EarconPlayer.Earcon?)?

    /// The green check, for a pasted dictation and for saved meeting notes alike.
    private func showSuccessBadge(words: Int?) {
        earcons.play(.success)
        setPill(.success(words: words))
        dismissAfter(0.7)
    }

    private func showBackgroundNotice(_ message: String, for seconds: TimeInterval, sound: EarconPlayer.Earcon?) {
        switch coordinator.state {
        case .idle, .done, .cancelled, .failed:
            showNotice(message, for: seconds, sound: sound)
        default:
            pendingNotice = (message, seconds, sound)
        }
    }

    private func flushPendingNotice() {
        guard let notice = pendingNotice else { return }
        pendingNotice = nil
        // A background dictation's writer note that the foreground one just showed.
        if notice.message == coordinator.insertedNotice { return }
        // Give the terminal pill (success check / error chip) its moment first.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard let self else { return }
            // A later dictation may have shown the same note in the meantime.
            if notice.message == self.coordinator.insertedNotice { return }
            switch self.coordinator.state {
            case .idle, .done, .cancelled, .failed:
                self.showNotice(notice.message, for: notice.seconds, sound: notice.sound)
            default:
                // A new session started — re-queue for its end.
                self.pendingNotice = self.pendingNotice ?? notice
            }
        }
    }

    private func showNotice(_ message: String, for seconds: TimeInterval, sound: EarconPlayer.Earcon?) {
        if let sound {
            earcons.play(sound)
        }
        setPill(.notice(message))
        dismissAfter(seconds)
    }

    private func showError(_ message: String) {
        setPill(.error(message))
        dismissAfter(6.0)
    }

    private func dismissAfter(_ seconds: TimeInterval) {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            // Re-derive from coordinator state — a hardcoded .idleDot after the
            // 9-min cap warning stranded a HOT MIC behind the resting dot
            // (production pass 2, P0). Terminal/idle states still land on the dot.
            self.setPill(self.restingPill(for: self.coordinator.state))
        }
    }

    /// A recording meeting stands in for the idle dot; a dictation in flight
    /// always wins over it.
    private func restingPill(for state: DictationState) -> PillState {
        switch state {
        case .warming: return .listening(locked: false)
        case .recording(let locked): return .listening(locked: locked)
        case .finalizing, .transcribing, .inserting: return .processing
        default: return meetingHUD.restingState ?? .idleDot
        }
    }

    // MARK: - Timers

    private func startElapsedTimer() {
        hud.model.elapsed = 0
        elapsedTimer?.invalidate()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let startedAt = self.sessionStartedAt else { return }
                self.hud.model.elapsed = Date().timeIntervalSince(startedAt)
            }
        }
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    private func armSlowTimer() {
        slowTimer?.invalidate()
        slowTimer = Timer.scheduledTimer(withTimeInterval: TimeoutPolicy.slowStateUI, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hud.model.slow = true
            }
        }
    }

    private func clearSlowTimer() {
        slowTimer?.invalidate()
        slowTimer = nil
        hud.model.slow = false
    }

    /// A denied or restricted microphone records only silence, so a start is
    /// refused before any recording. Not yet asked still starts, so macOS
    /// shows its prompt. Debug audio files (`FileAudioCapture`) never use the mic.
    private static var microphoneBlocker: String? {
        if UserDefaults.standard.stringArray(forKey: FileAudioCapture.defaultsKey)?.isEmpty == false { return nil }
        return MicrophoneAccess.pressBlocker(micStatus: AVCaptureDevice.authorizationStatus(for: .audio))
    }

    /// The pill says why, the menu bar icon asks for attention and the
    /// Microphone pane opens. Nothing behind the lock screen, like a press there.
    private func reportMicrophoneOff(_ notice: String) {
        guard !Self.screenIsLocked else { return }
        Log.session.info("start refused — microphone access is off")
        showNotice(notice, for: 5.0, sound: .error)
        onStatusItemState?(.attention)
        NSWorkspace.shared.open(MicrophoneAccess.settingsURL)
    }

    /// Waits out the grammar's accidental-chord window (it reports a chord
    /// only within it), then reports the refused press.
    private func deferMicrophoneRefusal(_ notice: String) {
        pendingMicrophoneRefusal?.cancel()
        pendingMicrophoneRefusal = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(HotkeyTuning.interruptionWindow * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.commitMicrophoneRefusal(notice)
        }
    }

    /// The press was meant: close its grammar session and say why nothing records.
    private func commitMicrophoneRefusal(_ notice: String) {
        dropMicrophoneRefusal()
        engine.resetGrammar()
        reportMicrophoneOff(notice)
    }

    /// A chord or ⌘Esc: the grammar is idle already, and nothing is said.
    private func dropMicrophoneRefusal() {
        pendingMicrophoneRefusal?.cancel()
        pendingMicrophoneRefusal = nil
    }

    private static var screenIsLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return (session?["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    // MARK: - Copy

    private static var providerName: String { SettingsStore().cloudProvider.displayName }

    private static func copy(for failure: DictationFailure) -> String {
        switch failure {
        case .network: return "Couldn't reach \(providerName) — saved to History"
        case .auth:
            if !KeychainStore.hasModelKey { return "Add or approve \(SettingsStore().cloudProvider == .gemini ? "a Gemini" : "an AssemblyAI") key in Settings — recording saved to History" }
            return "\(providerName) key isn't working — saved to History"
        case .modelAccess:
            return (SettingsStore().cloudProvider == .assemblyAI ? SettingsStore().writingModelOverride != nil
                : SettingsStore().geminiWritingModelOverride != nil)
                ? "That model isn't available to your key — check Settings → Advanced. Saved to History"
                : "Your key can't use the dictation model yet — recording saved to History"
        case .badRequest: return "\(providerName) rejected the request — saved to History"
        case .rateLimited: return "Rate limited — History will retry it shortly"
        case .noMicrophone: return "No microphone found — connect one to dictate"
        case .quotaExhausted:
            return "\(providerName) credit or quota used up — saved to History"
        case .timeout: return "Timed out — saved to History"
        case .validation: return "Couldn't transcribe — saved to History"
        case .safetyBlocked: return "The API declined this one — saved to History"
        case .noAudio: return "Mic didn't start in time — try again"
        case .audio: return "Mic didn't start — try again"
        case .storage: return "Disk problem — couldn't save the audio"
        }
    }
}
