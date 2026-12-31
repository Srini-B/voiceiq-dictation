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
    /// The keyboard may not move the caret now (VoiceiQ: a pending dictation draft).
    private let cursorBlocked: Bool
    private(set) var distance: CGFloat = 0
    private(set) var isActive = false
    /// The ruler is on screen or on its way, at offset zero until the first step.
    private(set) var isShown = false
    /// The finger's latest x while the ruler is drawn for the first time; the caret
    /// stays put until `releaseHold()`.
    private(set) var heldX: CGFloat?
    /// The ruler owns the keyboard: other keys and a tap on lift are off.
    var ownsKeyboard: Bool { isActive || isShown }

    /// The verified suffix, with the original line as its base. Never infer it from pixels.
    var shownSuffix: Substring { line.suffix(positions.count - 1) }

    init(engine: FullKeyboardEngine, touchID: Int, startX: CGFloat) {
        self.engine = engine
        self.touchID = touchID
        self.startX = startX
        step = min(12, max(10, engine.layout.letterWidth / 3))
        let target = engine.target
        document = target.documentIdentifier
        cursorBlocked = !engine.layout.isNumberPad && !engine.canMoveDeleteCursor()
        before = engine.layout.isNumberPad || cursorBlocked || target.isSecureTextEntry == true || target.selectedText?.isEmpty == false
            ? "" : target.documentContextBeforeInput ?? ""
        line = String(before.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? "")
        positions = [((before, target.documentContextAfterInput ?? ""), [])]
    }

    /// Whether a move to `x` would take the first step. Moves nothing, but checks
    /// that the field is still as the touch found it, so a host edit made before
    /// the threshold never flashes the ruler.
    func wouldStart(at x: CGFloat) -> Bool {
        guard !lostCursor, !isActive, !line.isEmpty, startX - x >= 10 else { return false }
        return verifiedCursor() != nil
    }

    /// Shows the ruler before the caret moves, keeping the finger's latest x.
    func hold(at x: CGFloat) {
        isShown = true
        heldX = x
    }

    /// Ends the hold and returns the latest x to step to, if any.
    func releaseHold() -> CGFloat? {
        defer { heldX = nil }
        return heldX
    }

    @discardableResult
    func move(to x: CGFloat) -> Bool {
        // With the caret blocked there is no ruler, but a drag past the threshold is
        // not a hold either: end it before repeat starts, so it deletes nothing and
        // lifting doesn't tap (`lostCursor`). A draft can arrive after touch-down: on
        // an empty line, which no cursor check reaches, ask again now.
        let blocked = cursorBlocked || line.isEmpty && !engine.layout.isNumberPad && !engine.canMoveDeleteCursor()
        if blocked, !lostCursor, startX - x >= 10 {
            lostCursor = true
            return false
        }
        let drag = min(CGFloat(line.count) * step, max(0, startX - x))
        // Once the ruler shows, a rebound under the threshold is still checked.
        guard !lostCursor, !line.isEmpty, ownsKeyboard || drag >= 10 else { return false }
        let wanted = Int((drag / step).rounded())
        let initial = positions.count
        // The host can edit between samples even when the drag stays on one tick.
        if wanted == initial - 1, verifiedCursor() == nil { return false }
        while positions.count - 1 != wanted {
            guard moveOne(left: positions.count - 1 < wanted) else { break }
        }
        // A refused or delayed first step must never become a tap on lift.
        if wanted > 0, positions.count == 1 { lostCursor = true }
        guard !lostCursor else { return false }
        if positions.count != initial {
            isActive = true
            engine.onSelectionStep?()
        }
        distance = positions.count - 1 == wanted ? drag : CGFloat(positions.count - 1) * step
        return ownsKeyboard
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

    private func verifiedCursor() -> Cursor? {
        guard !lostCursor, let current = readCursor(), current == positions[positions.count - 1].context else {
            lostCursor = true
            return nil
        }
        return current
    }

    // A bounded window in "ababab" can look the same after one or three steps.
    // Cross one grapheme at a time, then retrace the exact snapshots on return.
    private func moveOne(left: Bool) -> Bool {
        guard let current = verifiedCursor() else { return false }
        if !left {
            guard retrace(positions[positions.count - 1].path) else { return false }
            positions.removeLast()
            return true
        }
        // A sliding window can regroup adjacent flags or start on a combining
        // accent. Take the character from the original line, never the new window.
        let index = line.index(line.endIndex, offsetBy: -positions.count)
        let moved = Array(String(line[index]).utf16)
        let source = Array(current.left.utf16)
        guard source.suffix(moved.count).elementsEqual(moved),
              let last = current.left.last, String(last).utf16.count <= moved.count,
              let first = line[index].unicodeScalars.first, first != "\u{FFFD}", first != "\u{200D}",
              !first.properties.isGraphemeExtend, !first.properties.isEmojiModifier else { return false }
        // A regional indicator on its own may be the clipped half of a flag.
        if (0x1F1E6...0x1F1FF).contains(first.value), moved.count == 2 { return false }
        let right = moved + Array(current.right.utf16)
        func matches(_ cursor: Cursor, remaining: Int) -> Bool {
            guard !cursor.right.isEmpty else { return false }
            // Decode only the visible units, including clipped surrogate pairs.
            let visible = right.dropFirst(remaining).prefix(cursor.right.utf16.count)
            guard String(decoding: visible, as: UTF16.self).utf16.elementsEqual(cursor.right.utf16) else { return false }
            let prefix = source.dropLast(moved.count - remaining)
            let expected = String(decoding: prefix.dropFirst(prefix.first == 0xFFFD ? 1 : 0), as: UTF16.self)
            return cursor.left.utf16.suffix(expected.utf16.count).elementsEqual(expected.utf16)
        }
        let known = before.dropLast(positions.count - 1).utf16.count
        let windowMaySlide = positions.count == 1 || source.count > known
        if windowMaySlide && matches(current, remaining: 0) { return false }
        // A host step can be a grapheme, scalar or UTF-16 unit. Only continue
        // through a split cluster if a strictly smaller prefix remains.
        var path = [current]
        var units = moved.count
        while units > 0 {
            engine.target.adjustTextPosition(byCharacterOffset: -1)
            guard let next = readCursor() else { lostCursor = true; return false }
            if next == path[path.count - 1] {
                path.removeLast()
                _ = retrace(path)
                return false
            }
            var candidates = (0..<units).filter { matches(next, remaining: $0) }
            // A lone emoji can leave replacement characters on both sides.
            // If the right side grew by exactly what the left lost, use that
            // displacement to distinguish the split from a whole character.
            let removed = source.count - next.left.utf16.count
            if candidates.count > 1, removed > 0, removed == next.right.utf16.count - current.right.utf16.count {
                candidates = candidates.filter { moved.count - $0 == removed }
            }
            guard candidates.count == 1, let split = candidates.first else {
                // A clipped window may split a flag the host crossed whole.
                // Reverse the last request even if no visible split matched.
                if retrace(path) {
                    while positions.count > 1, moveOne(left: false) {}
                }
                lostCursor = true
                return false
            }
            if split == 0 {
                // A rolling window can reveal the base of a clipped character
                // only after the move. Don't preview or delete just its suffix.
                let alphabetic = first.properties.isAlphabetic
                let possibleJoin = alphabetic && next.left.unicodeScalars.last?.properties.canonicalCombiningClass == .virama
                    || (alphabetic || first.properties.isEmoji) && next.left.utf16.last == 0x200D
                let hiddenBase = possibleJoin && before == line && line[..<index].unicodeScalars.allSatisfy {
                    $0 == "\u{FFFD}" || $0 == "\u{200D}" || $0.properties.isGraphemeExtend || $0.properties.isEmojiModifier
                }
                guard !hiddenBase,
                      (next.left + String(line[index])).count == next.left.count + 1 else {
                    _ = retrace(path)
                    return false
                }
                positions.append((next, path))
                return true
            }
            units = split
            path.append(next)
        }
        return false
    }

    func finish(liftX: CGFloat?) {
        guard positions.count > 1 else { return }
        let shown = shownSuffix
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
