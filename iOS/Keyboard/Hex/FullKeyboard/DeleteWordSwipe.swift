import UIKit

/// Only the host caret moves during a drag. No text is rewritten to simulate selection.
@MainActor
final class DeleteRulerSwipe {
    let touchID: Int
    private let engine: FullKeyboardEngine
    private let startX: CGFloat
    private let step: CGFloat
    private let before: String
    private let after: String
    private let line: String
    private let document: UUID?
    private var cursor: (left: String, right: String)
    private(set) var lostCursor = false
    private var preview = ""
    private(set) var distance: CGFloat = 0
    private(set) var isActive = false

    init(engine: FullKeyboardEngine, touchID: Int, startX: CGFloat) {
        self.engine = engine
        self.touchID = touchID
        self.startX = startX
        step = min(12, max(10, engine.layout.letterWidth / 3))
        let target = engine.target
        document = target.documentIdentifier
        after = target.documentContextAfterInput ?? ""
        before = engine.layout.isNumberPad || !engine.canMoveDeleteCursor() || target.isSecureTextEntry == true || target.selectedText?.isEmpty == false
            ? "" : target.documentContextBeforeInput ?? ""
        line = String(before.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? "")
        cursor = (before, after)
    }

    @discardableResult
    func move(to x: CGFloat) -> Bool {
        distance = max(0, startX - x)
        let wanted = Int((distance / step).rounded())
        guard !line.isEmpty, isActive || distance >= 10 else { return false }
        // Count whole graphemes for deletion, but move UIKit's caret in UTF-16 units.
        let text = String(line.suffix(wanted))
        if preview != text, moveCursor(to: text) {
            isActive = true
            engine.onSelectionStep?()
        }
        return isActive
    }

    private func readCursor() -> (left: String, right: String)? {
        let target = engine.target
        guard engine.canMoveDeleteCursor(), target.documentIdentifier == document,
              target.isSecureTextEntry != true, target.selectedText?.isEmpty != false else { return nil }
        return (target.documentContextBeforeInput ?? "", target.documentContextAfterInput ?? "")
    }

    private func moveCursor(to text: String) -> Bool {
        guard !lostCursor, let current = readCursor(), current == cursor else { return false }
        // Only the outer ends of a proxy window may slide. Verify the actual
        // characters crossing the caret, not the lengths of the two windows.
        func matches(_ position: (left: String, right: String), at candidate: String) -> Bool {
            if candidate.isEmpty { return position == (before, after) }
            let delta = candidate.count - preview.count
            if delta > 0 {
                let moved = String(candidate.prefix(delta))
                return position.left.hasSuffix(String(current.left.dropLast(delta)))
                    && position.right.hasPrefix(moved) && (moved + current.right).hasPrefix(position.right)
            }
            let moved = String(preview.prefix(-delta))
            return position.right.hasPrefix(String(current.right.dropFirst(-delta)))
                && position.left.hasSuffix(moved) && (current.left + moved).hasSuffix(position.left)
        }
        // Don't enter a run of identical characters if both windows could stay unchanged.
        if matches(current, at: text) && (text + after).hasPrefix(current.right)
            && current.left.hasSuffix(String(before.dropLast(text.count))) { return false }
        engine.target.adjustTextPosition(byCharacterOffset: preview.utf16.count - text.utf16.count)
        guard let next = readCursor() else { lostCursor = true; return false }
        guard next != current else { return false }
        // A clamped move can stop partway. Keep that verified position for cancellation.
        let direction = text.count > preview.count ? -1 : 1
        for count in stride(from: text.count, to: preview.count, by: direction) {
            let candidate = String(line.suffix(count))
            if matches(next, at: candidate), next.right.hasPrefix(candidate),
               (candidate + after).hasPrefix(next.right), next.left.hasSuffix(String(before.dropLast(count))) {
                cursor = next
                preview = candidate
                return true
            }
        }
        lostCursor = true
        return false
    }

    func finish(liftX: CGFloat?) {
        guard !preview.isEmpty else { return }
        let shown = preview
        let target = engine.target
        while !preview.isEmpty {
            guard moveCursor(to: "") else { return }
        }
        // On cancellation only restore the caret. Never delete at an unverified position,
        // or add another character because of an unseen last movement on lift.
        guard let liftX else { return }
        let wanted = max(0, Int(((startX - liftX) / step).rounded()))
        let count = min(shown.count, wanted)
        guard count > 0 else { return }
        engine.commitHangulComposition()
        engine.typingLog?.edit("delete", [
            TypingLogField("deleted", .string(String(shown.suffix(count)))),
            TypingLogField("src", .string("delete_swipe")),
        ])
        engine.forgetTextAroundKeys()
        engine.withOwnEdit {
            for _ in 0..<count { target.deleteBackward() }
        }
        engine.textDidChange()
        engine.autocorrect.noteDeleteAcrossCorrection(beforeDelete: before, afterDelete: engine.textBefore)
        engine.onEdit?()
    }

}

@MainActor
extension FullKeyboardEngine {
    /// The delete key held down, per `repeatDelay`: one character a tick, two once it
    /// accelerates, whole words after `wordDeleteAfter`.
    func repeatDelete(heldFor: TimeInterval) {
        if heldFor >= Self.wordDeleteAfter {
            deleteWordBackward()
        } else if heldFor >= Self.fastRepeatAfter {
            deleteBackward(takesSwipeBack: false, source: "repeat_fast")
            deleteBackward(takesSwipeBack: false, source: "repeat_fast")
        } else {
            deleteBackward(takesSwipeBack: false, source: "repeat")
        }
    }
}
