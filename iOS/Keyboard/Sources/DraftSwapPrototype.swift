#if DEBUG && targetEnvironment(simulator)
import UIKit

/// The document state the host pushed to the keyboard
/// (`_handleInputViewControllerState:`), the only text a swap may trust.
struct HostState {
    let before: String
    let after: String
    let marked: String?
    let selected: String?
    let documentID: String?
    let arrived: Date
}

/// Two candidate draft swaps, for the draft probe (`DraftProbe`). Debug
/// Simulator builds only. Each replaces only text the host has just reported
/// as sitting exactly before the cursor:
///
/// - P, plain draft: the transcript goes in with `insertText`; the swap syncs,
///   checks, presses Delete back to the earlier text, and inserts the written
///   text.
/// - H, marked draft: the transcript goes in as marked text; the swap sends
///   `unmarkText` alone in a turn, then does what P's swap does.
///
/// A sync asks the host for fresh state (`SyncMethod`) and waits for its push. Every decision
/// and every rule that stopped a swap is logged as a `proto` event.
@MainActor
final class DraftSwapPrototype {
    enum Mechanism: String { case plain = "P", marked = "H" }
    /// `adjust`: `adjustTextPosition(0)`. `flag`: the output's
    /// `requiresInputManagerSync`. `nudge`: the cursor one character back and
    /// forth again in the next turn (forward and back when the keyboard's copy
    /// shows text only after the cursor);
    /// the host pushes after each move, and the second push is used.
    /// `wait`: the cursor one character back, then, only if that push shows
    /// it moved back one character, forward again; the last push is used.
    enum SyncMethod: String { case adjust, flag, nudge, wait }

    private struct Draft {
        let mechanism: Mechanism
        let raw: String
        /// Nil when no draft went in (rule 1); the written text then goes in alone.
        let base: HostState?
        var marked: Bool
        var replaceable: Bool
    }

    var method = SyncMethod.nudge
    var timeout: TimeInterval = 0.15
    private var drafts: [String: Draft] = [:]
    private let proxy: () -> UITextDocumentProxy?
    private let probe: DraftProbe
    private let log: ([String: Any]) -> Void

    init(probe: DraftProbe, proxy: @escaping () -> UITextDocumentProxy?, log: @escaping ([String: Any]) -> Void) {
        self.probe = probe
        self.proxy = proxy
        self.log = log
    }

    func reset() { drafts = [:] }

    var holdsMarkedDraft: Bool { drafts.values.contains { $0.marked } }

    // MARK: - Sync

    /// Asks the host for its state and waits up to `timeout` for the push.
    func sync(_ why: String, method: SyncMethod? = nil, timeout: TimeInterval? = nil) async -> HostState? {
        let timeout = timeout ?? self.timeout
        guard let proxy = proxy() else { return nil }
        let asked = Date()
        let seen = probe.pushCount
        var awaited = 1
        switch method ?? self.method {
        case .adjust:
            proxy.adjustTextPosition(byCharacterOffset: 0)
        case .nudge:
            // The keyboard's copy loses what it knew of the text before the
            // cursor after a long run of Deletes, so it only picks the
            // direction: forward first when it shows text after and none
            // before. In a field that is really empty both moves do nothing.
            let before = proxy.documentContextBeforeInput ?? "", after = proxy.documentContextAfterInput ?? ""
            let step = before.isEmpty && !after.isEmpty ? 1 : -1
            // In one turn the host nets the two moves out and pushes nothing.
            proxy.adjustTextPosition(byCharacterOffset: step)
            await turn(1)
            proxy.adjustTextPosition(byCharacterOffset: -step)
            awaited = 2
        case .wait:
            let copyBefore = proxy.documentContextBeforeInput ?? ""
            proxy.adjustTextPosition(byCharacterOffset: -1)
            while probe.pushCount == seen, Date().timeIntervalSince(asked) < timeout { await turn(5) }
            guard probe.pushCount > seen, let first = probe.lastPush else {
                log(["proto": "sync", "why": why, "answered": false, "latencyMs": ms(since: asked), "pushes": 0,
                     "note": "no push after -1", "copyBefore": copyBefore])
                return nil
            }
            let expected = String(copyBefore.dropLast())
            let moved = !copyBefore.isEmpty && String(expected.suffix(32)) == String(first.before.suffix(32))
            log(["proto": "firstPush", "why": why, "before": first.before, "after": first.after, "moved": moved,
                 "copyBefore": copyBefore, "latencyMs": Int(first.arrived.timeIntervalSince(asked) * 1000)])
            guard moved else {
                await turn(5)
                log(["proto": "sync", "why": why, "answered": true, "latencyMs": Int(first.arrived.timeIntervalSince(asked) * 1000),
                     "before": first.before, "after": first.after, "note": "first push not one back: no +1"])
                return first
            }
            proxy.adjustTextPosition(byCharacterOffset: 1)
            awaited = 2
        case .flag:
            let target = proxy as AnyObject
            _ = VIQProbePerform(target, "_willPerformOutputOperation")
            _ = VIQProbePerform(target, "_createControllerOutputIfNecessary")
            _ = VIQProbeSetValue(target, "_controllerOutput.requiresInputManagerSync", NSNumber(value: 1))
            _ = VIQProbePerform(target, "_didPerformOutputOperation")
        }
        while probe.pushCount < seen + awaited, Date().timeIntervalSince(asked) < timeout {
            await turn(5)
        }
        guard probe.pushCount >= seen + awaited, let state = probe.lastPush else {
            log(["proto": "sync", "why": why, "answered": false, "latencyMs": ms(since: asked), "pushes": probe.pushCount - seen])
            return nil
        }
        // Let the proxy apply the pushed state before anything reads it.
        await turn(5)
        log(["proto": "sync", "why": why, "answered": true, "latencyMs": Int(state.arrived.timeIntervalSince(asked) * 1000),
             "before": state.before, "after": state.after, "marked": state.marked as Any? ?? NSNull(),
             "selected": state.selected as Any? ?? NSNull(), "documentIdentifier": state.documentID as Any? ?? NSNull()])
        return state
    }

    // MARK: - Draft

    func begin(_ id: String, raw: String, mechanism: Mechanism) async {
        // A marked draft still held becomes plain first, alone in a turn.
        await unmarkHeld()
        guard let proxy = proxy() else { return }
        func noDraft(_ rule: String) {
            drafts[id] = Draft(mechanism: mechanism, raw: raw, base: nil, marked: false, replaceable: false)
            stop(id, rule)
        }
        if proxy.isSecureTextEntry == true { return noDraft("rule 1: secure field") }
        guard let base = await sync("base") else { return noDraft("rule 1: no sync") }
        if let selected = base.selected, !selected.isEmpty { return noDraft("rule 1: selection") }
        switch mechanism {
        case .plain: proxy.insertText(raw)
        case .marked: proxy.setMarkedText(raw, selectedRange: NSRange(location: raw.utf16.count, length: 0))
        }
        await turn(30)
        var draft = Draft(mechanism: mechanism, raw: raw, base: base, marked: mechanism == .marked, replaceable: true)
        if mechanism == .plain {
            // Rule 3: the host holds exactly the draft after the earlier text.
            let typed = await sync("typed")
            if typed == nil || !Self.holds(base.before + raw, typed!.before) || typed!.after != base.after {
                draft.replaceable = false
                drafts[id] = draft
                return stop(id, typed == nil ? "rule 3: no sync" : "rule 3: host changed the draft")
            }
        }
        drafts[id] = draft
        log(["proto": "typed", "id": id, "mechanism": mechanism.rawValue])
    }

    /// Before a VoiceiQ key: a marked draft becomes plain in a turn of its
    /// own, or the key's insert would replace it.
    func prepareForKey() async { await unmarkHeld() }

    func swap(_ id: String, written: String) async {
        let started = Date()
        guard let proxy = proxy() else { return }
        guard var draft = drafts[id] else {
            proxy.insertText(written)
            return stop(id, "no draft: written text alone")
        }
        guard let base = draft.base else {
            proxy.insertText(written)
            log(["proto": "done", "id": id, "result": "written alone", "tookMs": ms(since: started)])
            return
        }
        guard draft.replaceable else { return stop(id, "kept: not replaceable") }
        if draft.marked {
            proxy.unmarkText()
            await turn(30)
            draft.marked = false
            drafts[id] = draft
        }
        // Rule 4.
        guard let now = await sync("swap") else { return stop(id, "rule 4: no sync") }
        if now.documentID != base.documentID { return stop(id, "rule 4: other document") }
        if let selected = now.selected, !selected.isEmpty { return stop(id, "rule 4: selection") }
        if !Self.holds(base.before + draft.raw, now.before) { return stop(id, "rule 4: draft not before the cursor") }
        if now.after != base.after { return stop(id, "rule 4: text after changed") }

        // Rule 5. Positions are Unicode scalars of `known`; a Delete removes
        // at most one grapheme cluster, often one scalar.
        let known = Array((base.before + draft.raw).unicodeScalars)
        let keep = Self.commonPrefix(draft.raw, written)
        let target = base.before.unicodeScalars.count + keep.unicodeScalars.count
        var length = known.count
        var deletes = 0
        while length > target {
            let clusters = String(String.UnicodeScalarView(known[target..<length])).count
            for _ in 0..<clusters { proxy.deleteBackward() }
            deletes += clusters
            await turn(20)
            // The host applies a long run of Deletes before it answers: allow
            // 2 ms a Delete on top of the usual wait.
            let wait = timeout + 0.002 * Double(clusters)
            guard let after = await sync("delete", timeout: wait) else { return stop(id, "rule 5: no sync", deletes: deletes) }
            if after.after != base.after { return stop(id, "rule 5: text after changed", deletes: deletes) }
            let lowest = max(0, length - 8 * clusters - 8)
            guard let found = stride(from: length, through: lowest, by: -1).first(where: {
                Self.holds(String(String.UnicodeScalarView(known[0..<$0])), after.before)
            }) else { return stop(id, "rule 5: text before is not the base plus a prefix of the draft", deletes: deletes) }
            if found == length { return stop(id, "rule 5: nothing moved", deletes: deletes) }
            length = found
        }
        // A Delete that went past the kept part: put the known tail back.
        let tail = length < target ? String(String.UnicodeScalarView(known[length..<target])) : ""
        let rest = String(written.dropFirst(keep.count))
        proxy.insertText(tail + rest)
        await turn(30)
        guard let final = await sync("final") else { return stop(id, "rule 5: no sync after insert", deletes: deletes) }
        let ok = Self.holds(base.before + written, final.before) && final.after == base.after
        drafts[id] = nil
        log(["proto": "done", "id": id, "result": ok ? "swapped" : "rule 5: result differs", "deletes": deletes,
             "restored": tail, "tookMs": ms(since: started)])
    }

    // MARK: - Helpers

    private func unmarkHeld() async {
        guard holdsMarkedDraft, let proxy = proxy() else { return }
        proxy.unmarkText()
        await turn(30)
        for key in drafts.keys where drafts[key]!.marked { drafts[key]!.marked = false }
    }

    private func stop(_ id: String, _ rule: String, deletes: Int = 0) {
        log(["proto": "stop", "id": id, "rule": rule, "deletes": deletes])
    }

    /// Whether the host's reported text before the cursor agrees with `known`.
    /// Hosts report a window of context: a longer report must end with
    /// `known`, a shorter one (at least 32 scalars) must end `known`.
    static func holds(_ known: String, _ reported: String) -> Bool {
        let known = Array(known.unicodeScalars), reported = Array(reported.unicodeScalars)
        if known == reported { return true }
        if reported.count > known.count { return reported.suffix(known.count).elementsEqual(known) }
        return reported.count >= 32 && known.suffix(reported.count).elementsEqual(reported)
    }

    /// The longest common prefix of `a` and `b`, in whole grapheme clusters.
    static func commonPrefix(_ a: String, _ b: String) -> String {
        String(zip(a, b).prefix { $0 == $1 }.map(\.0))
    }

    private func turn(_ milliseconds: Int) async {
        try? await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
    }

    private func ms(since date: Date) -> Int { Int(Date().timeIntervalSince(date) * 1000) }
}
#endif
