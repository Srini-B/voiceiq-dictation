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
    }

    @discardableResult
    func move(to x: CGFloat) -> Bool {
        distance = max(0, startX - x)
        let wanted = Int((distance / step).rounded())
        guard !line.isEmpty, isActive || (distance >= 10 && wanted > 0 && matchesCursor()) else { return false }
        isActive = true
        // Count whole graphemes for deletion, but move UIKit's caret in UTF-16 units.
        let text = String(line.suffix(wanted))
        if preview != text, matchesCursor(), moveCursor(to: text) {
            engine.onSelectionStep?()
        }
        return true
    }

    private func matchesCursor() -> Bool {
        let target = engine.target
        guard engine.canMoveDeleteCursor(), target.documentIdentifier == document,
              target.isSecureTextEntry != true, target.selectedText?.isEmpty != false else { return false }
        let left = target.documentContextBeforeInput ?? ""
        let right = target.documentContextAfterInput ?? ""
        if preview.isEmpty { return left == before && right == after }
        // A bounded proxy can expose more prefix and drop the far end on a left move.
        return left.count <= before.count && right.count >= after.count
            && left.hasSuffix(String(before.dropLast(preview.count))) && right.hasPrefix(preview)
            && (preview + after).hasPrefix(right)
    }

    private func moveCursor(to text: String) -> Bool {
        let previous = preview
        engine.target.adjustTextPosition(byCharacterOffset: previous.utf16.count - text.utf16.count)
        // Identical windows (e.g. repeated spaces) cannot confirm displacement.
        if matchesCursor() { return false }
        preview = text
        if matchesCursor() { return true }
        // A clamped move may stop partway. Only unwind a displacement we can verify.
        let low = min(previous.count, text.count)
        let high = max(previous.count, text.count)
        for count in (low + 1)..<high {
            preview = String(line.suffix(count))
            if matchesCursor() {
                engine.target.adjustTextPosition(byCharacterOffset: preview.utf16.count)
                break
            }
        }
        preview = ""
        return false
    }

    func finish(liftX: CGFloat?) {
        guard !preview.isEmpty, matchesCursor() else { return }
        let shown = preview
        let target = engine.target
        guard moveCursor(to: "") else { return }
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
