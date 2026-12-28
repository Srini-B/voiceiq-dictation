#if os(macOS)
import Foundation
import os

/// The tap can end input while a previous insert blocks the main actor.
/// The ordered consumer still owns the session transition and teardown.
public struct DictationHotkey: Sendable {
    public let intent: HotkeyIntent
    public let fromModifier: Bool
    public let asksToCancel: Bool
    let sessionID: UUID?
}

/// The only part of a recording shared with the event tap. Under the lock
/// we only stamp input, never start or stop hardware, read AX or touch UI.
struct DictationInputBoundary: Sendable {
    private struct State: Sendable {
        weak var engine: EventTapEngine?
        var pendingBegin: UUID?
        var id: UUID?
        var finalizing = false
        var startedAt: Date?
        var stoppedAt: Date?
        var confirmation = CancelConfirmation()
        var capture: AudioCapturing?
        var target: (pid: pid_t, field: FocusedFieldCapture)?
        var fieldRead: Task<Void, Never>?
        weak var meeting: MicTap?
        var exclusionStart: Double?

        mutating func end(at uptime: UInt64, keyStop: Date? = nil) {
            capture?.endInput(at: uptime)
            capture = nil
            if exclusionStart != nil {
                meeting?.excludeDictation(false, at: Double(uptime) / 1e9)
                exclusionStart = nil
            }
            finalizing = keyStop != nil
            // Don't wait for a previous job's AX read on the main actor,
            // and never do an AX call on the event tap itself. Even a Stop
            // before attach has a definitive answer: no identified field.
            if let keyStop {
                fieldRead = Task.detached(priority: .userInitiated) { [target] in
                    guard let target else { return }
                    target.field.pin(pid: target.pid, since: keyStop)
                }
            }
            target = nil
            startedAt = nil
        }
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func presses(from engine: EventTapEngine) -> AsyncStream<DictationHotkey> {
        let (stream, sender) = AsyncStream.makeStream(of: DictationHotkey.self)
        state.withLock { $0.engine = engine }
        engine.onIntent = { @Sendable [weak engine] intent, modifier in
            let press = state.withLock { input -> DictationHotkey in
                let uptime = DispatchTime.now().uptimeNanoseconds
                let now = Date()
                // The grammar is idle for a pill-started recording and after
                // a first long ⌘Esc. The next press is still Stop.
                let action = intent == .begin && input.startedAt != nil ? .finalize : intent
                var ask = false
                if action == .begin { input.pendingBegin = UUID() }
                // A second start cannot take over during the drain. Even
                // if both keys are queued, Escape belongs to that drain.
                // Once writing starts, a new press can own its own cancel.
                let id = action == .cancel && input.finalizing ? input.id : (input.pendingBegin ?? input.id)
                if action == .finalize || action == .cancel || action == .abortAccidental {
                    input.pendingBegin = nil
                    if let start = input.startedAt {
                        ask = action == .cancel && !input.confirmation.cancels(recordingSince: start, now: now)
                        if !ask {
                            input.end(at: uptime, keyStop: action == .finalize ? now : nil)
                            input.stoppedAt = now
                        }
                    }
                }
                return DictationHotkey(intent: action, fromModifier: modifier, asksToCancel: ask, sessionID: id)
            }
            if press.intent != intent { engine?.resetGrammar() }
            sender.yield(press)
        }
        return stream
    }

    var pendingBegin: UUID? { state.withLock { $0.pendingBegin } }

    /// A refused begin never owns a later ⌘Esc. The tap may already have
    /// received Stop and a new begin while the old one waited for the UI.
    func refuse(_ id: UUID, resetGrammar: Bool = true) -> Bool {
        state.withLock { input in
            guard input.pendingBegin == id else { return false }
            input.pendingBegin = nil
            if resetGrammar { input.engine?.resetGrammar() }
            return true
        }
    }

    func resetUnlessPending() {
        state.withLock { input in
            if input.pendingBegin == nil { input.engine?.resetGrammar() }
        }
    }

    /// A start queued behind a slow insert can already have its Stop in the
    /// queue. Don't start a mic for it, even if the password check took time.
    func begin(id: UUID, fromKey: Bool, at start: Date) -> Bool {
        let exclude = UserDefaults.standard.bool(forKey: SettingsStore.excludeMeetingDictationKey)
        return state.withLock { input in
            guard !fromKey || input.pendingBegin == id else { return false }
            input.pendingBegin = nil
            input.id = id
            input.finalizing = false
            input.startedAt = start
            input.stoppedAt = nil
            input.fieldRead = nil
            input.confirmation = CancelConfirmation()
            if exclude {
                let time = Double(DispatchTime.now().uptimeNanoseconds) / 1e9
                input.exclusionStart = time
                input.meeting?.excludeDictation(true, at: time)
            }
            return true
        }
    }

    /// Only after any earlier use of this recorder has finished draining.
    func attach(_ capture: AudioCapturing, context: DictationContext) -> Bool {
        state.withLock { input in
            guard input.startedAt != nil else { return false }
            input.capture = capture
            if let pid = context.targetPID, let field = context.focusedField { input.target = (pid, field) }
            return true
        }
    }

    var fieldRead: Task<Void, Never>? { state.withLock { $0.fieldRead } }

    /// A meeting can start in the middle of a dictation.
    func attachMeeting(_ mic: MicTap?) {
        state.withLock { input in
            guard input.meeting !== mic else { return }
            input.meeting = mic
            if let start = input.exclusionStart { mic?.excludeDictation(true, at: start) }
        }
    }

    /// The main actor closes every other exit and tells the tap when a
    /// second start can overlap. A tap that beat us already cut both tracks.
    func transition(to next: DictationState, drained: Bool) -> Date? {
        state.withLock { input in
            if input.startedAt != nil { input.end(at: DispatchTime.now().uptimeNanoseconds) }
            input.finalizing = next == .finalizing
            if next.isTerminal { input.id = nil }
            if drained, next != .transcribing { input.meeting?.finishDictationDrain() }
            return input.stoppedAt
        }
    }
}
#endif
