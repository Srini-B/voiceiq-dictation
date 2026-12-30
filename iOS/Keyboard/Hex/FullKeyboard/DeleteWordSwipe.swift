import UIKit

/// Only the host caret moves during a drag. No text is rewritten to simulate selection.
@MainActor
final class DeleteWordSwipe {
    let touchID: Int
    private let engine: FullKeyboardEngine
    private let startX: CGFloat
    private let step: CGFloat
    private let before: String
    private let after: String?
    private let document: UUID?
    private var cuts: [String.Index] = []
    private var preview = ""
    private(set) var distance: CGFloat = 0
    private(set) var isActive = false

    init(engine: FullKeyboardEngine, touchID: Int, startX: CGFloat) {
        self.engine = engine
        self.touchID = touchID
        self.startX = startX
        step = max(1, engine.layout.letterWidth * 2)
        let target = engine.target
        document = target.documentIdentifier
        after = target.documentContextAfterInput
        before = engine.layout.isNumberPad || target.isSecureTextEntry == true || target.selectedText?.isEmpty == false
            ? "" : target.documentContextBeforeInput ?? ""
        cuts = [before.endIndex]
    }

    @discardableResult
    func move(to x: CGFloat) -> Bool {
        distance = max(0, startX - x)
        let wanted = Int((distance / step).rounded())
        guard !before.isEmpty, isActive || distance >= 10 else { return false }
        isActive = true
        while cuts.count <= wanted, let end = cuts.last,
              let length = Self.wordLength(before: String(before[..<end])) {
            var start = before.index(end, offsetBy: -length)
            // Leave the caret against the retained word, as in “Friday| after work”.
            while start > before.startIndex, before[before.index(before: start)] == " " {
                start = before.index(before: start)
            }
            cuts.append(start)
        }
        let text = String(before[cuts[min(wanted, cuts.count - 1)]...])
        if preview != text, matchesCursor() {
            let offset = preview.utf16.count - text.utf16.count
            preview = text
            engine.target.adjustTextPosition(byCharacterOffset: offset)
            engine.onSelectionStep?()
        }
        return true
    }

    private func matchesCursor() -> Bool {
        let target = engine.target
        return engine.canMoveDeleteCursor() && target.documentIdentifier == document
            && target.isSecureTextEntry != true && target.selectedText?.isEmpty != false
            && (target.documentContextBeforeInput ?? "") == before.dropLast(preview.count)
            && (target.documentContextAfterInput ?? "") == preview + (after ?? "")
    }

    func finish(liftX: CGFloat?) {
        guard !preview.isEmpty, matchesCursor() else { return }
        let shown = preview
        preview = ""
        let target = engine.target
        target.adjustTextPosition(byCharacterOffset: shown.utf16.count)
        // On cancellation only restore the caret. Never delete at an unverified position,
        // or add another word because of an unseen last movement on lift.
        guard let liftX, matchesCursor() else { return }
        let wanted = max(0, Int(((startX - liftX) / step).rounded()))
        let count = min(shown.count, before[cuts[min(wanted, cuts.count - 1)]...].count)
        guard count > 0 else { return }
        engine.commitHangulComposition()
        engine.typingLog?.edit("delete_word", [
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

    /// How many characters at the end of `before` make up its last word with the spaces and
    /// punctuation after it, as Option-Delete counts them ("Hello, world. " ends in
    /// "world. "); nil when nothing is before the cursor. Only spaces and punctuation go at once.
    static func wordLength(before: String) -> Int? {
        guard !before.isEmpty else { return nil }
        var count = 0
        var index = before.endIndex
        while index > before.startIndex, !isWordCharacter(before[before.index(before: index)]) {
            index = before.index(before: index)
            count += 1
        }
        while index > before.startIndex, isWordCharacter(before[before.index(before: index)]) {
            index = before.index(before: index)
            count += 1
        }
        return count
    }

    /// Letters, digits, emoji and the apostrophe inside "don't" belong to a word.
    private static func isWordCharacter(_ character: Character) -> Bool {
        if character.isLetter || character.isNumber || character == "_" { return true }
        if character == "'" || character == "’" { return true }
        return character.unicodeScalars.first?.properties.isEmojiPresentation == true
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
