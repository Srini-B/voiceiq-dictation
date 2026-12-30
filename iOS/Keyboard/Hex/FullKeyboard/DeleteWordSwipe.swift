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
    private typealias Cursor = (left: String, right: String)
    private var positions: [(context: Cursor, path: [Cursor])]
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
        positions = [((before, target.documentContextAfterInput ?? ""), [])]
    }

    @discardableResult
    func move(to x: CGFloat) -> Bool {
        let drag = min(CGFloat(line.count) * step, max(0, startX - x))
        guard !lostCursor, !line.isEmpty, isActive || drag >= 10 else { return false }
        let wanted = Int((drag / step).rounded())
        let initial = positions.count
        while positions.count - 1 != wanted {
            guard moveOne(left: positions.count - 1 < wanted) else { break }
        }
        guard !lostCursor else { return false }
        if positions.count != initial {
            isActive = true
            engine.onSelectionStep?()
        }
        distance = positions.count - 1 == wanted ? drag : CGFloat(positions.count - 1) * step
        return isActive
    }

    private func readCursor() -> Cursor? {
        let target = engine.target
        guard engine.canMoveDeleteCursor(), target.documentIdentifier == document,
              target.isSecureTextEntry != true, target.selectedText?.isEmpty != false else { return nil }
        return (target.documentContextBeforeInput ?? "", target.documentContextAfterInput ?? "")
    }

    private func retrace(_ path: [Cursor]) -> Bool {
        for expected in path.reversed() {
            engine.target.adjustTextPosition(byCharacterOffset: 1)
            guard let next = readCursor(), next == expected else {
                lostCursor = true
                return false
            }
        }
        return true
    }

    // A bounded window in "ababab" can look the same after one or three steps.
    // Cross one grapheme at a time, then retrace the exact snapshots on return.
    private func moveOne(left: Bool) -> Bool {
        let previous = positions[positions.count - 1]
        guard !lostCursor, let current = readCursor(), current == previous.context else {
            lostCursor = true
            return false
        }
        if !left {
            guard retrace(previous.path) else { return false }
            positions.removeLast()
            return true
        }
        guard let character = current.left.last else { return false }
        let moved = String(character)
        // The outer edge of a UTF-16 window can bisect a surrogate pair.
        let prefix = current.left.dropLast()
        let remaining = String(prefix.first == "\u{FFFD}" ? prefix.dropFirst() : prefix)
        let right = moved + current.right
        // A rolling UTF-16 window may reveal extra characters while shrinking in graphemes.
        let windowMaySlide = positions.count == 1 || current.left.count > before.count - (positions.count - 1)
        if windowMaySlide,
           current.left.hasSuffix(remaining), current.right.hasPrefix(moved),
           right.hasPrefix(current.right) { return false }
        // A host step can be a grapheme, scalar or UTF-16 unit. Only continue
        // through a split cluster if a strictly smaller prefix remains.
        var path = [current]
        var units = moved.utf16.count
        while units > 0 {
            engine.target.adjustTextPosition(byCharacterOffset: -1)
            guard let next = readCursor() else { lostCursor = true; return false }
            if next == path[path.count - 1] {
                path.removeLast()
                _ = retrace(path)
                return false
            }
            if next.left.hasSuffix(remaining), next.right.hasPrefix(moved),
               String(decoding: right.utf16.prefix(next.right.utf16.count), as: UTF16.self) == next.right {
                positions.append((next, path))
                return true
            }
            guard let split = (1..<units).reversed().first(where: { index in
                let prefix = String(decoding: moved.utf16.prefix(index), as: UTF16.self)
                let suffix = String(decoding: moved.utf16.dropFirst(index), as: UTF16.self)
                return next.left.hasSuffix(remaining + prefix) && next.right.hasPrefix(suffix)
            }) else { lostCursor = true; return false }
            units = split
            path.append(next)
        }
        return false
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
