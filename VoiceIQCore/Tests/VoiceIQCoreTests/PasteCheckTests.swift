import XCTest
@testable import VoiceIQCore

final class PasteCheckTests: XCTestCase {
    private func reading(_ value: String, caret: Int, selected: Int = 0) -> PasteCheck.Reading {
        .init(value: value, caret: caret, selectionLength: selected)
    }

    func testTextThatAppearsHasLanded() {
        let before = reading("Hi ", caret: 3)
        XCTAssertEqual(PasteCheck.verdict(before: before, after: reading("Hi there", caret: 8), text: "there"), .landed)
    }

    func testReplacingASelectionHasLanded() {
        // "old" was selected and the paste replaced it: the field grew by 2, not 5.
        let before = reading("say old now", caret: 4, selected: 3)
        XCTAssertEqual(PasteCheck.verdict(before: before, after: reading("say hello now", caret: 9), text: "hello"), .landed)
    }

    func testAnUnchangedFieldIsAMiss() {
        let before = reading("draft", caret: 5)
        XCTAssertEqual(PasteCheck.verdict(before: before, after: before, text: "more words"), .missed)
    }

    func testOtherChangesSayNothing() {
        let before = reading("draft", caret: 5)
        // The app reformatted the field, or the user edited it: not a verdict either way.
        XCTAssertEqual(PasteCheck.verdict(before: before, after: reading("Draft", caret: 5), text: "more words"), .unknown)
        XCTAssertEqual(PasteCheck.verdict(before: before, after: nil, text: "more words"), .unknown)
        // A same-length change over the selection that isn't the dictation.
        let selected = reading("draft", caret: 0, selected: 5)
        XCTAssertEqual(PasteCheck.verdict(before: selected, after: reading("Draft", caret: 0), text: "hello"), .unknown)
        XCTAssertEqual(PasteCheck.verdict(before: selected, after: reading("Draft", caret: 5), text: "hello"), .unknown)
        // The selection already held the dictated words.
        let same = reading("hello draft", caret: 0, selected: 5)
        XCTAssertEqual(PasteCheck.verdict(before: same, after: reading("hello Draft", caret: 5), text: "hello"), .unknown)
    }

    #if os(macOS)
    func testReturnAfterPasteAppliesToEveryAppOrOnlyTheChosenOnes() {
        XCTAssertTrue(ReturnAfterPaste.applies(to: "com.tinyspeck.slackmacgap", apps: []))
        XCTAssertTrue(ReturnAfterPaste.applies(to: "com.tinyspeck.slackmacgap", apps: ["com.tinyspeck.slackmacgap"]))
        XCTAssertFalse(ReturnAfterPaste.applies(to: "com.apple.mail", apps: ["com.tinyspeck.slackmacgap"]))
        XCTAssertFalse(ReturnAfterPaste.applies(to: nil, apps: ["com.tinyspeck.slackmacgap"]))
    }
    #endif

    /// Chromium's offsets skip block breaks and count a blank line's <br>;
    /// AXStringForRange shares their space and fails past its end. Modelled
    /// on Gmail, measured 2026-12-02: "Hi Priya," Return Return "Thanks,"
    /// Return "Sam".
    func testAFieldsOffsetsDifferFromItsValue() {
        func field(_ text: String, clamps: Bool = false) -> (Int) -> String? {
            { length in
                let units = Array(text.utf16)
                guard length <= units.count || clamps else { return nil }
                return String(decoding: units.prefix(length), as: UTF16.self)
            }
        }
        XCTAssertTrue(PasteCheck.offsetsDiffer(value: "Hi Priya,\nThanks,\nSam", string: field("Hi Priya,\nThanks,Sam")),
                      "fewer offsets: block breaks count nothing")
        XCTAssertTrue(PasteCheck.offsetsDiffer(value: "A\nB", string: field("A\n\n\nB")), "more: blank lines' <br>s")
        XCTAssertTrue(PasteCheck.offsetsDiffer(value: "A\nB", string: field("A" + String(repeating: "\n", count: 66) + "B")),
                      "64 or more units more")
        XCTAssertTrue(PasteCheck.offsetsDiffer(value: "A\nB\nC", string: field("A\nBC\n")), "same length, other text")
        XCTAssertTrue(PasteCheck.offsetsDiffer(value: "A\nB", string: field("A\n\nB", clamps: true)), "clamping, more")
        XCTAssertTrue(PasteCheck.offsetsDiffer(value: "A\nB\nC", string: field("A\nBC", clamps: true)), "clamping, fewer")
        XCTAssertTrue(PasteCheck.offsetsDiffer(value: "A\nB", string: field("A\nB\n")), "same start, then a trailing break")
        // A field that won't split a surrogate pair still answers a probe of the whole first character.
        let wholeCharacters = field("😀\n\nB")
        XCTAssertTrue(PasteCheck.offsetsDiffer(value: "😀\nB", string: { $0 == 1 ? nil : wholeCharacters($0) }),
                      "an emoji first")
        XCTAssertFalse(PasteCheck.offsetsDiffer(value: "Line one\nLine two", string: field("Line one\nLine two")))
        XCTAssertFalse(PasteCheck.offsetsDiffer(value: "A\nB", string: field("A\nB", clamps: true)), "a field that clamps")
        XCTAssertFalse(PasteCheck.offsetsDiffer(value: "A\nB", string: { _ in nil }), "a field that doesn't answer")
        XCTAssertFalse(PasteCheck.offsetsDiffer(value: "AB", string: { _ in XCTFail("not read"); return nil }))
    }

    /// "Hi Priya," then Return reads "Hi Priya,\n" with the caret at 9; an
    /// empty body's lone "\n" is not a line's edge.
    func testACaretBeforeALineBreakIsALinesEdge() {
        XCTAssertTrue(PasteCheck.isBeforeALineBreak(reading("Hi Priya,\n", caret: 9)))
        XCTAssertTrue(PasteCheck.isBeforeALineBreak(reading("A\nB", caret: 1)))
        XCTAssertFalse(PasteCheck.isBeforeALineBreak(reading("\n", caret: 0)))
        XCTAssertFalse(PasteCheck.isBeforeALineBreak(reading("A\nB", caret: 2)))
        XCTAssertFalse(PasteCheck.isBeforeALineBreak(reading("A\nB", caret: 3)))
        XCTAssertTrue(PasteCheck.isBeforeALineBreak(reading("A\n\nB", caret: 2)), "a blank line above text")
        XCTAssertTrue(PasteCheck.isBeforeALineBreak(reading("\nSam", caret: 0)), "an empty first line above text")
        XCTAssertTrue(PasteCheck.endsALineOfText(reading("Hi Priya,\n", caret: 9)))
        XCTAssertFalse(PasteCheck.endsALineOfText(reading("A\n\nB", caret: 2)), "already on an empty line")
        XCTAssertFalse(PasteCheck.endsALineOfText(reading("\nSam", caret: 0)))
        XCTAssertFalse(PasteCheck.isBeforeALineBreak(reading("A\nB", caret: 1, selected: 1)), "a selection")
    }
}
