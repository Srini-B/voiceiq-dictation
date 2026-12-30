import UIKit

/// Only the host caret moves during a drag. No text is rewritten to simulate selection.
@MainActor
final class DeleteRulerSwipe {
    let touchID: Int
    private let engine: FullKeyboardEngine
    private let startX: CGFloat
    private let step: CGFloat
    private let before: String
    private let line: String
    private let document: UUID?
    private var positions: [(left: String, right: String)]
    private(set) var lostCursor = false
    private(set) var distance: CGFloat = 0
    private(set) var isActive = false

    init(engine: FullKeyboardEngine, touchID: Int, startX: CGFloat) {
        self.engine = engine
        self.touchID = touchID
        self.startX = startX
        step = min(12, max(10, engine.layout.letterWidth / 3))
        let target = engine.target
        document = target.documentIdentifier
        before = engine.layout.isNumberPad || !engine.canMoveDeleteCursor() || target.isSecureTextEntry == true || target.selectedText?.isEmpty == false
            ? "" : target.documentContextBeforeInput ?? ""
        line = String(before.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? "")
        positions = [(before, target.documentContextAfterInput ?? "")]
    }

    @discardableResult
    func move(to x: CGFloat) -> Bool {
        let drag = max(0, startX - x)
        guard !lostCursor, !line.isEmpty, isActive || drag >= 10 else { return false }
        let requested = Int((drag / step).rounded())
        let wanted = min(line.count, requested)
        let initial = positions.count
        while positions.count - 1 != wanted {
            guard moveOne(left: positions.count - 1 < wanted) else { break }
        }
        guard !lostCursor else { return false }
        if positions.count != initial {
            isActive = true
            engine.onSelectionStep?()
        }
        distance = positions.count - 1 == requested ? drag : CGFloat(positions.count - 1) * step
        return isActive
    }

    private func readCursor() -> (left: String, right: String)? {
        let target = engine.target
        guard engine.canMoveDeleteCursor(), target.documentIdentifier == document,
              target.isSecureTextEntry != true, target.selectedText?.isEmpty != false else { return nil }
        return (target.documentContextBeforeInput ?? "", target.documentContextAfterInput ?? "")
    }

    // A bounded window in "ababab" can look the same after one or three steps.
    // Cross one grapheme at a time, then retrace the exact snapshots on return.
    private func moveOne(left: Bool) -> Bool {
        guard !lostCursor, let current = readCursor(), current == positions[positions.count - 1] else {
            lostCursor = true
            return false
        }
        guard let character = left ? current.left.last : current.right.first else { return false }
        let moved = String(character)
        let remaining = String(current.left.dropLast())
        let right = moved + current.right
        // Once the prefix has shrunk, another identical character still changes its length.
        if left, current.left.count >= before.count,
           current.left.hasSuffix(remaining), current.right.hasPrefix(moved),
           right.hasPrefix(current.right) { return false }
        engine.target.adjustTextPosition(byCharacterOffset: left ? -moved.utf16.count : moved.utf16.count)
        guard let next = readCursor() else { lostCursor = true; return false }
        guard next != current else { return false }
        if left {
            guard next.left.hasSuffix(remaining), next.right.hasPrefix(moved), right.hasPrefix(next.right) else {
                lostCursor = true
                return false
            }
            positions.append(next)
        } else {
            guard next == positions[positions.count - 2] else { lostCursor = true; return false }
            positions.removeLast()
        }
        return true
    }

    func finish(liftX: CGFloat?) {
        guard positions.count > 1 else { return }
        let shown = line.suffix(positions.count - 1)
        let target = engine.target
        while positions.count > 1 {
            guard moveOne(left: false) else { return }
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
