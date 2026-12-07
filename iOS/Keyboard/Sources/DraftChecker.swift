import UIKit
import VoiceIQObjC

/// Runs a `FieldCheck` against the field: makes each write alone in a run
/// loop turn, times its waits, and hands it what the host reports in
/// `textDidChange`, where the public context equals the pushed state
/// (`activities/2026-12-01-iphone-draft-place.md`, question 4).
@MainActor
final class DraftChecker<Check: FieldCheck> {
    private var check: Check
    private weak var controller: UIInputViewController?
    let documentID: UUID
    let startedAt = Date()
    private var timer: Timer?
    private var finished = false
    /// The keyboard went or left the field before the check ended.
    private(set) var abandoned = false
    private let onDone: (Check.Outcome) -> Void
    /// Each write and report with its time, for the session log.
    private(set) var trace: [String] = []

    init(_ check: Check, in controller: UIInputViewController, documentID: UUID,
         onDone: @escaping (Check.Outcome) -> Void) {
        self.check = check
        self.controller = controller
        self.documentID = documentID
        self.onDone = onDone
    }

    /// In the turn of the write that ended the draft.
    func start() {
        act(check.start())
    }

    /// The host reported its text.
    func hostTextChanged() {
        guard !finished, let reading = reading() else { return }
        note("push \(reading.before.count)|\(reading.after.count) marked \(reading.marked.map { $0.isEmpty ? "none" : "\($0.count)" } ?? "unreadable")")
        act(check.pushed(reading))
    }

    /// The keyboard is going or left the field: nothing more is written,
    /// except, while the keyboard still reaches the field (`putsBack`), the
    /// move that puts back a cursor the check moved.
    func abandon(_ reason: String, putsBack: Bool = false) {
        guard !finished else { return }
        abandoned = true
        if putsBack, check.owedMove != 0, let proxy {
            note("move \(check.owedMove) on leaving")
            proxy.adjustTextPosition(byCharacterOffset: check.owedMove)
        }
        finish(Check.abandoned(reason))
    }

    private func act(_ step: Check.Step) {
        guard !finished else { return }
        switch step {
        case .write(let write):
            timer?.invalidate()
            // Alone in a turn: the next one.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.finished else { return }
                guard let proxy = self.proxy, let prior = self.reading() else { return self.finish(Check.abandoned("the field is gone")) }
                self.perform(write, on: proxy)
                self.act(self.check.wrote(prior: prior))
            }
        case .wait(let seconds):
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.finished else { return }
                    guard let reading = self.reading() else { return self.finish(Check.abandoned("the field is gone")) }
                    let marked = reading.marked.map { $0.isEmpty ? "none" : "\($0.count)" } ?? "unreadable"
                    self.note("read \(reading.before.count)|\(reading.after.count) marked \(marked)")
                    self.act(self.check.elapsed(reading))
                }
            }
        case .listen:
            break
        case .done(let outcome):
            finish(outcome)
        }
    }

    private func finish(_ outcome: Check.Outcome) {
        finished = true
        timer?.invalidate()
        timer = nil
        onDone(outcome)
    }

    private var proxy: UITextDocumentProxy? {
        guard let proxy = controller?.textDocumentProxy,
              TypingLogTraits.documentIdentifier(of: proxy) == documentID else { return nil }
        return proxy
    }

    private func perform(_ write: DraftCheck.Write, on proxy: UITextDocumentProxy) {
        switch write {
        case .insert(let text): note("insert \(text.count)")
        default: note("\(write)")
        }
        switch write {
        case .clearMarked: proxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        case .unmark: proxy.unmarkText()
        case .insert(let text): proxy.insertText(text)
        case .move(let offset): proxy.adjustTextPosition(byCharacterOffset: offset)
        case .delete(let count): for _ in 0..<count { proxy.deleteBackward() }
        }
    }

    private func reading() -> DraftCheck.Reading? {
        guard let proxy else { return nil }
        return DraftCheck.Reading(before: proxy.documentContextBeforeInput ?? "",
                                  after: proxy.documentContextAfterInput ?? "",
                                  marked: Self.markedText(of: proxy))
    }

    /// The marked text the host last pushed: private (`markedText` on the
    /// proxy, `_UITextDocumentInterface`), nil where it can't be read.
    private static func markedText(of proxy: UITextDocumentProxy) -> String? {
        VQPrivateRuntime.object("markedText", of: proxy as AnyObject) as? String
    }

    private func note(_ line: String) {
        trace.append("\(Int(Date().timeIntervalSince(startedAt) * 1000))ms \(line)")
    }
}

extension DraftChecker where Check == DraftCheck {
    /// Whether a Delete went to the field during the check.
    var deleted: Bool { check.deleted }
}
