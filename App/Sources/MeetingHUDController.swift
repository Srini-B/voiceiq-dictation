import Combine
import Foundation
import VoiceIQCore

/// Puts meetings on the pill: the "record it?" offer when a call is noticed,
/// the recording clock, and the Option-M toggle.
///
/// Dictation owns the pill while a dictation runs. This controller only paints
/// when dictation is resting, and `DictationController` asks `restingState`
/// when it returns to rest so a recording meeting shows again afterwards.
@MainActor
final class MeetingHUDController {
    private let meetings: MeetingEngine
    private let hud: PillHUDController
    private var cancellables: Set<AnyCancellable> = []
    private var pendingPrompt: CallSource?
    private var promptDismiss: Task<Void, Never>?
    private var offerCheck: Task<Void, Never>?
    var notifications: MeetingNotifications?

    /// Set by DictationController: paint a pill state (honours the idle-dot preference).
    var setPill: ((PillState) -> Void) = { _ in }
    /// Set by DictationController: is a dictation using the pill right now.
    var dictationIsActive: () -> Bool = { false }
    /// Set by DictationController: the pill to return to after a notice ends.
    var restingPill: () -> PillState = { .idleDot }
    var notice: ((String) -> Void) = { _ in }

    /// How long the offer stays up before it folds away on its own.
    static let promptSeconds: TimeInterval = 30

    init(meetings: MeetingEngine, hud: PillHUDController) {
        self.meetings = meetings
        self.hud = hud
        hud.model.meetings = meetings
        hud.model.meetingLevels = { [weak meetings] in
            guard let meetings, let levels = meetings.liveLevels else { return nil }
            return (meetings.micMute.isMuted ? nil : levels.mic, levels.call)
        }
    }

    /// The pill state that stands in for the idle dot while a meeting records.
    var restingState: PillState? {
        if let until = meetings.endingAt { return .meetingEnding(until: until) }
        if meetings.isRecording {
            return .meetingRecording(since: meetings.timerStart, pausedAt: meetings.pausedAt,
                                     micMute: meetings.micMute, lowDiskSpace: meetings.lowDiskSpace)
        }
        if !meetings.processing.isEmpty { return .meetingNotes }
        return nil
    }

    func bind() {
        meetings.onCallDetected = { [weak self] source in
            guard let self else { return }
            withdrawOffer()
            offerCheck = Task { [weak self] in
                guard let self else { return }
                let offered = await notifications?.alreadyOffered(source) == true
                guard !Task.isCancelled, meetings.phase == .callDetected(source) else { return }
                if offered { meetings.dismissDetectedCall(quiet: false) } else { offer(source) }
            }
        }
        meetings.onCallEnded = { [weak self] in self?.withdrawOffer() }

        meetings.$phase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in self?.phaseChanged(phase) }
            .store(in: &cancellables)
        meetings.$endingAt.combineLatest(meetings.$micMute, meetings.$lowDiskSpace, meetings.$pausedAt)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshRecording() }
            .store(in: &cancellables)
        meetings.$processing
            .map(\.isEmpty)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.processingChanged() }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        center.addObserver(forName: .pillMeetingAccepted, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.accept() }
        }
        center.addObserver(forName: .pillMeetingDismissed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.dismiss() }
        }
        center.addObserver(forName: .pillMeetingStopTapped, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.meetings.stopRecording() }
        }
        center.addObserver(forName: .pillMeetingMuteTapped, object: nil, queue: .main) { [weak self] note in
            guard let displayed = note.object as? RecordingMic else { return }
            Task { @MainActor in
                self?.meetings.toggleMicMute(displayed: displayed)
            }
        }
        center.addObserver(forName: .pillMeetingKeepTapped, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.meetings.keepRecordingAfterCallEnd() }
        }
        // Posted only by the pill's confirmed Discard.
        center.addObserver(forName: .pillMeetingDiscardTapped, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.meetings.discardRecording() }
        }
    }

    /// Option-M.
    func toggle() {
        Log.hotkey.info("meeting toggle shortcut fired")
        meetings.toggleRecording()
    }

    /// Dictation finished and the pill is free again: show anything held back.
    func dictationBecameIdle() {
        guard let source = pendingPrompt else { return }
        pendingPrompt = nil
        offer(source)
    }

    private func offer(_ source: CallSource) {
        guard meetings.phase == .callDetected(source) else { return }
        guard !dictationIsActive() else { pendingPrompt = source; return }
        setPill(.meetingPrompt(MeetingEngine.name(source)))
        promptDismiss?.cancel()
        promptDismiss = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.promptSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.dismiss(quiet: false)
        }
    }

    private func withdrawOffer() {
        offerCheck?.cancel()
        pendingPrompt = nil
        promptDismiss?.cancel()
        if case .meetingPrompt = hud.model.state { setPill(restingPill()) }
    }

    private func accept() {
        promptDismiss?.cancel()
        meetings.acceptDetectedCall()
    }

    private func dismiss(quiet: Bool = true) {
        promptDismiss?.cancel()
        pendingPrompt = nil
        meetings.dismissDetectedCall(quiet: quiet)
        if case .meetingPrompt = hud.model.state { setPill(restingPill()) }
    }

    private func refreshRecording() {
        guard !dictationIsActive(), meetings.isRecording, let state = restingState else { return }
        if case .notice = hud.model.state { return }
        setPill(state)
    }

    /// Notes started or finished. Saved notes replace "Making notes…" with the
    /// success check (`onNotesReady`), which this leaves alone; failed ones
    /// fold back to the resting pill.
    private func processingChanged() {
        guard !dictationIsActive() else { return }
        switch hud.model.state {
        case .idleDot, .hidden, .meetingNotes:
            let next = restingPill()
            // As a recording: without Accessibility the pill may be hidden (a Redo notes with the window closed).
            if next == .meetingNotes { hud.show() }
            setPill(next)
        default: break
        }
    }

    private func phaseChanged(_ phase: MeetingPhase) {
        switch phase {
        case .recording:
            // Recording from the Meetings window or a calendar card never
            // showed the pill without Accessibility; it needs its Stop.
            hud.show()
            // A notice posted as recording starts keeps its
            // seconds; its dismissal lands on the recording pill.
            refreshRecording()
        case .idle, .failed:
            // Notes are made in the background; the pill is free at once and
            // shows the check only when they are saved.
            if !dictationIsActive() {
                switch hud.model.state {
                case .meetingRecording, .meetingEnding: setPill(restingPill())
                default: break
                }
            }
        case .callDetected:
            break
        }
    }
}
