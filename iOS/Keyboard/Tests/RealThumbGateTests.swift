import SwiftUI
import UIKit
import XCTest
// Adapted from Hex 49feaee9 (MIT), using VoiceiQ’s field and English model.

@MainActor
final class RealThumbGateTests: XCTestCase {
    private var savedSystemMajorVersion = 0
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        savedSystemMajorVersion = KeyboardLanguage.systemMajorVersion
        KeyboardLanguage.systemMajorVersion = 27
        suiteName = "RealThumbGateTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() async throws {
        KeyboardLanguage.systemMajorVersion = savedSystemMajorVersion
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Helpers

    private func makeEngine(
        context: String = "",
        width: CGFloat = 402,
        execution: SuggestionWorker.Execution = .immediate,
        autocapitalization: UITextAutocapitalizationType = .none,
        model: TypingDecoderModel? = nil,
        step: TimeInterval = 0.08
    ) throws -> (target: Field, engine: FullKeyboardEngine, model: TypingDecoderModel) {
        let resolvedModel = try model ?? XCTUnwrap(TypingDecoderModel.bundled("en"))
        let target = Field(text: context)
        target.autocapitalizationType = autocapitalization
        let ac = AutocorrectEngine(checker: SystemTextChecker(), learnedWords: LearnedWordsStore(defaults: defaults))
        ac.contextModel = resolvedModel
        ac.decoder = TypingDecoder(model: resolvedModel)
        let engine = FullKeyboardEngine(suggestionExecution: execution, target: target, autocorrect: ac)
        engine.width = width
        engine.letterOdds = resolvedModel
        var now: TimeInterval = 1_000.0
        engine.clock = {
            now += step
            return now
        }
        engine.configureForField()
        return (target, engine, resolvedModel)
    }

    private func makeSwipePlane(
        context: String = "",
        width: CGFloat = 402,
        autocapitalization: UITextAutocapitalizationType = .none,
        model: TypingDecoderModel? = nil,
        step: TimeInterval = 0.08
    ) throws -> (target: Field, plane: KeyboardKeyPlaneView, model: TypingDecoderModel) {
        let (target, engine, resolvedModel) = try makeEngine(
            context: context,
            width: width,
            execution: .immediate,
            autocapitalization: autocapitalization,
            model: model,
            step: step
        )
        let plane = KeyboardKeyPlaneView(engine: engine)
        plane.swipe = SwipeTyping(engine: engine, model: resolvedModel)
        return (target, plane, resolvedModel)
    }

    private func tapCentered(_ text: String, on engine: FullKeyboardEngine, id: Int = 1) throws {
        for ch in text {
            let kind: KeyKind = ch == " " ? .space : .character(String(ch))
            let frame = try XCTUnwrap(engine.layout.key(kind), "missing key \(kind)").frame
            let pt = CGPoint(x: frame.midX, y: frame.midY)
            engine.touchBegan(id: id, at: pt)
            engine.touchEnded(id: id, at: pt)
        }
    }

    private func tapCentered(_ kind: KeyKind, on plane: KeyboardKeyPlaneView, id: Int, at timestamp: TimeInterval) throws {
        let frame = try XCTUnwrap(plane.engine.layout.key(kind), "missing key \(kind)").frame
        let pt = CGPoint(x: frame.midX, y: frame.midY)
        plane.began(id: id, sample: TypingLogTouchSample(point: pt, timestamp: timestamp))
        plane.ended(id: id, sample: TypingLogTouchSample(point: pt, timestamp: timestamp + 0.03))
    }

    func testDeleteStripFollowsVerifiedSuffixThroughReversalAndLift() throws {
        let original = "First line\nSee you Friday after working"
        let (field, plane, _) = try makeSwipePlane(context: original)
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let step = min(12, max(10, plane.engine.layout.letterWidth / 3))
        func sample(_ steps: CGFloat) -> TypingLogTouchSample {
            TypingLogTouchSample(point: CGPoint(x: key.midX - steps * step, y: key.midY), timestamp: 1)
        }
        var strip: AttributedString?
        plane.onDeletePreview = { slide in
            strip = slide.map { DeletePreviewStrip(suffix: $0.shownSuffix, width: 402).highlightedLine }
        }
        func highlighted() throws -> String {
            let text = try XCTUnwrap(strip)
            XCTAssertEqual(String(text.characters), "See you Friday after working")
            let run = try XCTUnwrap(text.runs.last)
            XCTAssertEqual(run.swiftUI.backgroundColor, KeyboardPalette.accent)
            XCTAssertEqual(run.swiftUI.foregroundColor, KeyboardPalette.onAccent)
            return String(text[run.range].characters)
        }
        plane.began(id: 1, sample: sample(0))
        plane.moved(id: 1, sample: sample(7))
        XCTAssertEqual(try highlighted(), "working")
        plane.moved(id: 1, sample: sample(3))
        let deletion = try highlighted()
        XCTAssertEqual(deletion, "ing")
        XCTAssertEqual(field.text, original)
        plane.ended(id: 1, sample: sample(3))
        XCTAssertNil(strip)
        XCTAssertEqual(field.text + deletion, original)

        plane.began(id: 2, sample: sample(0))
        plane.moved(id: 2, sample: sample(3))
        XCTAssertNotNil(strip)
        plane.cancelled(id: 2, sample: sample(3))
        XCTAssertNil(strip)
        XCTAssertEqual(field.documentContextBeforeInput, field.text)
        XCTAssertEqual(field.text + deletion, original)
    }

    func testDeleteStripRemainsThroughEditAndCommitsLastPreviewNotLiftPosition() throws {
        let (field, plane, _) = try makeSwipePlane(context: "after working")
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        func sample(_ distance: CGFloat) -> TypingLogTouchSample {
            TypingLogTouchSample(point: CGPoint(x: key.midX - distance, y: key.midY), timestamp: 1)
        }
        var visible: String?
        var edits: [String?] = []
        plane.deletePreviewDrawsLater = true
        plane.onDeletePreview = { visible = $0.map { String($0.shownSuffix) } }
        plane.engine.onEdit = { edits.append(visible) }
        for (id, lift) in [11, 0, 88].enumerated() {
            plane.began(id: id, sample: sample(0))
            plane.moved(id: id, sample: sample(33))
            let slide = try XCTUnwrap(plane.deleteSwipe)
            plane.deletePreviewDidAppear(slide)
            let shown = try XCTUnwrap(visible)
            let original = field.text
            XCTAssertEqual(shown, String(original.suffix(3)))
            plane.ended(id: id, sample: sample(CGFloat(lift)))
            XCTAssertEqual(edits, [shown], "Do not uncover suggestions during the edit")
            XCTAssertEqual(field.text + shown, original)
            XCTAssertNil(visible)
            edits.removeAll()
        }
    }

    func testDeleteStripFitsNearbyWholeWordsOnLongLineAndPreservesEmptyBoundary() throws {
        let line = String(repeating: "earlier words ", count: 10_000) + "yesterday after working"
        let width = ("day after working" as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17)]).width + 17
        for count in [0, 3] {
            let text = DeletePreviewStrip(suffix: line.suffix(count), width: width).highlightedLine
            XCTAssertEqual(String(text.characters), "after working")
            let run = try XCTUnwrap(text.runs.last)
            if count == 0 {
                XCTAssertEqual(text.runs.count, 1)
                XCTAssertNil(run.swiftUI.backgroundColor)
            } else {
                XCTAssertEqual(String(text[run.range].characters), "ing")
                XCTAssertEqual(run.swiftUI.backgroundColor, KeyboardPalette.accent)
            }
        }
    }

    func testDeleteStripKeepsWholeClustersEvenWhenHighlightOverflows() throws {
        let family = "👨‍👩‍👧‍👦"
        let accent = "e\u{301}"
        for ending in [family + accent, accent + family] {
            let line = "work " + ending
            for width: CGFloat in [20, 402] {
                let text = DeletePreviewStrip(suffix: line.suffix(2), width: width).highlightedLine
                XCTAssertEqual(String(text.characters), width == 20 ? ending : line)
                let run = try XCTUnwrap(text.runs.last)
                XCTAssertEqual(run.swiftUI.backgroundColor, KeyboardPalette.accent)
                XCTAssertEqual(Array(String(text[run.range].characters).utf16), Array(ending.utf16))
            }
        }
    }

    func testDeleteStripStaysOffWithoutContextOrInSecureFields() async throws {
        let (field, plane, _) = try makeSwipePlane(context: "working")
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let down = TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1)
        let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 33, y: key.midY), timestamp: 1.1)
        plane.onDeletePreview = { XCTAssertNil($0) }
        for id in 1...2 {
            field.contextLimit = id == 1 ? 0 : .max
            field.isSecureTextEntry = id == 2
            plane.began(id: id, sample: down)
            plane.moved(id: id, sample: left)
            try await Task.sleep(for: .milliseconds(880))
            XCTAssertEqual(field.text, "working", "A drag must stop repeat even without a preview")
            plane.ended(id: id, sample: left)
            XCTAssertEqual(field.text, "working")
        }
        field.contextLimit = 0
        field.isSecureTextEntry = false
        plane.began(id: 3, sample: down)
        defer { plane.cancelAllTouches() }
        try await Task.sleep(for: .milliseconds(880))
        XCTAssertNotEqual(field.text, "working", "A stationary hold still repeats")
    }

    func testDeleteRulerIsReadOnlyUntilLift() throws {
        let original = "See you Friday after work!"
        let (field, plane, _) = try makeSwipePlane(context: original)
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        func sample(_ steps: CGFloat) -> TypingLogTouchSample {
            let x = key.midX - steps * 11
            return TypingLogTouchSample(point: CGPoint(x: x, y: key.midY), timestamp: 1)
        }
        plane.began(id: 1, sample: sample(0))
        XCTAssertEqual(field.text, original)
        plane.moved(id: 1, sample: sample(1))
        XCTAssertEqual(field.documentContextAfterInput, "!")
        plane.moved(id: 1, sample: sample(3))
        XCTAssertEqual(field.documentContextAfterInput, "rk!")
        XCTAssertEqual(field.text, original)
        try tapCentered(.character("x"), on: plane, id: 2, at: 1.05)
        try tapCentered(.delete, on: plane, id: 3, at: 1.1)
        plane.moved(id: 1, sample: sample(2))
        XCTAssertEqual(field.documentContextAfterInput, "k!")
        XCTAssertEqual(field.text, original)
        plane.ended(id: 1, sample: sample(2))
        XCTAssertEqual(field.text, "See you Friday after wor")
        plane.began(id: 10, sample: sample(0))
        plane.moved(id: 10, sample: sample(10))
        plane.ended(id: 10, sample: sample(10))
        XCTAssertEqual(field.text, "See you Friday")

        for id in 4...6 {
            plane.began(id: id, sample: sample(0))
            plane.moved(id: id, sample: sample(2))
            switch id {
            case 4: plane.cancelled(id: id, sample: sample(2))
            case 5:
                plane.moved(id: id, sample: sample(0))
                XCTAssertTrue(try XCTUnwrap(plane.deleteSwipe).shownSuffix.isEmpty)
                plane.ended(id: id, sample: sample(0))
            default: plane.cancelAllTouches()
            }
            XCTAssertEqual(field.text, "See you Friday")
            XCTAssertEqual(field.documentContextAfterInput, "")
        }
        var previewVisible = false
        plane.onDeletePreview = { previewVisible = $0 != nil }
        plane.began(id: 7, sample: sample(0))
        plane.moved(id: 7, sample: sample(2))
        XCTAssertTrue(previewVisible)
        field.adjustTextPosition(byCharacterOffset: 2)
        field.insertText(" 🐙")
        plane.moved(id: 7, sample: sample(5))
        XCTAssertFalse(previewVisible, "A host edit must dismiss the ruler before lift")
        plane.ended(id: 7, sample: sample(2))
        XCTAssertEqual(field.text, "See you Friday 🐙")
        try tapCentered(.delete, on: plane, id: 8, at: 2)
        XCTAssertEqual(field.text, "See you Friday ")

        plane.began(id: 9, sample: sample(0))
        plane.moved(id: 9, sample: sample(2))
        plane.moved(id: 9, sample: sample(2.1))
        XCTAssertTrue(previewVisible)
        field.insertText("!")
        plane.moved(id: 9, sample: sample(2.2))
        XCTAssertFalse(previewVisible, "A move within the same tick must also detect a host edit")
        plane.ended(id: 9, sample: sample(2.2))
        XCTAssertEqual(field.text, "See you Frida!y ")
    }

    /// The ruler waits for its first frame (`deletePreviewDrawsLater`). A finger that
    /// rebounds under the threshold meanwhile still has the cursor checked when the
    /// frame lands, so a host edit made during the wait hides the ruler at once.
    func testDeleteRulerReboundDuringFirstFrameStillChecksTheCursor() throws {
        let original = "See you Friday after work!"
        let (field, plane, _) = try makeSwipePlane(context: original)
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        func sample(_ steps: CGFloat) -> TypingLogTouchSample {
            TypingLogTouchSample(point: CGPoint(x: key.midX - steps * 11, y: key.midY), timestamp: 1)
        }
        var previewVisible = false
        plane.deletePreviewDrawsLater = true
        plane.onDeletePreview = { previewVisible = $0 != nil }
        plane.began(id: 1, sample: sample(0))
        plane.moved(id: 1, sample: sample(1.5))
        XCTAssertTrue(previewVisible)
        let slide = try XCTUnwrap(plane.deleteSwipe)
        field.insertText("?")
        plane.moved(id: 1, sample: sample(0.5))
        plane.deletePreviewDidAppear(slide)
        XCTAssertEqual(plane.deleteSwipe?.lostCursor, true, "The rebound must still check the cursor")
        XCTAssertFalse(previewVisible, "A host edit during the first frame must hide the ruler")
        plane.ended(id: 1, sample: sample(0.5))
        XCTAssertEqual(field.text, original + "?")
    }

    /// A lift before the ruler's first frame steps only as far as both the last move
    /// and the lift reach: back at the start, no step and no haptic tick.
    func testDeleteRulerEarlyLiftStepsNoFurtherThanTheLift() throws {
        let original = "See you Friday after work!"
        let (field, plane, _) = try makeSwipePlane(context: original)
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        func sample(_ steps: CGFloat) -> TypingLogTouchSample {
            TypingLogTouchSample(point: CGPoint(x: key.midX - steps * 11, y: key.midY), timestamp: 1)
        }
        var ticks = 0
        plane.engine.onSelectionStep = { ticks += 1 }
        plane.deletePreviewDrawsLater = true
        plane.onDeletePreview = { _ in }

        plane.began(id: 1, sample: sample(0))
        plane.moved(id: 1, sample: sample(3))
        plane.ended(id: 1, sample: sample(0))
        XCTAssertEqual(ticks, 0, "A lift back at the start must take no step")
        XCTAssertEqual(field.text, original)
        XCTAssertEqual(field.documentContextAfterInput, "")

        plane.began(id: 2, sample: sample(0))
        plane.moved(id: 2, sample: sample(3))
        plane.ended(id: 2, sample: sample(1))
        XCTAssertEqual(ticks, 1, "A shorter lift must step only as far as the lift")
        XCTAssertEqual(field.text, "See you Friday after work")
        XCTAssertEqual(field.documentContextAfterInput, "")
    }

    func testDeleteRulerChecksHostMovement() throws {
        let (field, plane, _) = try makeSwipePlane(context: "first\nabcdefghi")
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let down = TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1)
        let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 130, y: key.midY), timestamp: 1.1)
        var ticks = 0
        plane.engine.onSelectionStep = { ticks += 1 }
        for limit in [0, 2, 9] {
            field.maxLeftMove = limit
            field.contextLimit = limit == 9 ? .max : 5
            plane.began(id: limit, sample: down)
            plane.moved(id: limit, sample: left)
            XCTAssertEqual(field.documentContextAfterInput, limit == 2 ? "efghi" : String("abcdefghi".suffix(limit)))
            XCTAssertEqual(plane.deleteSwipe?.isActive, limit > 0)
            plane.cancelled(id: limit, sample: left)
            XCTAssertEqual(field.documentContextAfterInput, "")
        }
        XCTAssertEqual(ticks, 2)
        field.contextLimit = 5
        plane.began(id: 10, sample: down)
        plane.moved(id: 10, sample: left)
        XCTAssertEqual(field.documentContextAfterInput, "efghi")
        plane.cancelled(id: 10, sample: left)
        XCTAssertEqual(field.documentContextAfterInput, "")
        // With the caret blocked (a pending draft) a drag past the threshold is
        // consumed: no ruler, no repeat, and no tap on lift.
        plane.engine.canMoveDeleteCursor = { false }
        plane.began(id: 11, sample: down)
        plane.moved(id: 11, sample: left)
        plane.ended(id: 11, sample: left)
        XCTAssertEqual(field.text, "first\nabcdefghi")
        try tapCentered(.delete, on: plane, id: 30, at: 1.2)
        XCTAssertEqual(field.text, "first\nabcdefgh", "A tap is still ordinary Delete")

        // A bounded window of identical letters cannot confirm even one step.
        plane.engine.canMoveDeleteCursor = { true }
        field.insertText("aaaaaaaaaaaa")
        field.adjustTextPosition(byCharacterOffset: -6)
        let one = TypingLogTouchSample(point: CGPoint(x: key.midX - 12, y: key.midY), timestamp: 2.1)
        plane.began(id: 12, sample: down)
        plane.moved(id: 12, sample: one)
        plane.cancelled(id: 12, sample: one)
        field.contextLimit = .max
        XCTAssertEqual(field.documentContextAfterInput, "aaaaaa")

        field.adjustTextPosition(byCharacterOffset: 5)
        let two = TypingLogTouchSample(point: CGPoint(x: key.midX - 22, y: key.midY), timestamp: 2.0)
        plane.began(id: 13, sample: down)
        plane.moved(id: 13, sample: two)
        XCTAssertEqual(field.documentContextAfterInput, "aaa")
        plane.moved(id: 13, sample: one)
        XCTAssertEqual(field.documentContextAfterInput, "aa")
        plane.cancelled(id: 13, sample: one)
        XCTAssertEqual(field.documentContextAfterInput, "a")

        let (pattern, keys, _) = try makeSwipePlane(context: "ababababababababab")
        pattern.adjustTextPosition(byCharacterOffset: -8)
        pattern.contextLimit = 5
        pattern.maxLeftMove = 1
        keys.began(id: 14, sample: down)
        keys.moved(id: 14, sample: one)
        keys.moved(id: 14, sample: two)
        keys.cancelled(id: 14, sample: two)
        pattern.contextLimit = .max
        XCTAssertEqual(pattern.documentContextAfterInput, "abababab")
        pattern.contextLimit = 5
        let three = TypingLogTouchSample(point: CGPoint(x: key.midX - 33, y: key.midY), timestamp: 3)
        keys.began(id: 15, sample: down)
        keys.moved(id: 15, sample: three)
        keys.ended(id: 15, sample: three)
        pattern.contextLimit = .max
        XCTAssertEqual(pattern.documentContextBeforeInput, "abababa")
        XCTAssertEqual(pattern.documentContextAfterInput, "abababab")
    }

    func testDeleteRulerStopsAtFieldBoundaryAndIgnoresTouchesAfterDisruption() throws {
        let (field, plane, _) = try makeSwipePlane(context: "aaaa")
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let down = TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1)
        let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 150, y: key.midY), timestamp: 1.1)
        plane.began(id: 1, sample: down)
        plane.moved(id: 1, sample: TypingLogTouchSample(point: CGPoint(x: key.midX - 49, y: key.midY), timestamp: 1.05))
        let boundary = try XCTUnwrap(plane.deleteSwipe?.distance)
        plane.moved(id: 1, sample: left)
        XCTAssertEqual(field.documentContextAfterInput, "aaaa")
        XCTAssertEqual(plane.deleteSwipe?.distance, boundary)
        XCTAssertTrue((40...48).contains(try XCTUnwrap(plane.deleteSwipe?.distance)))
        plane.cancelled(id: 1, sample: left)
        XCTAssertEqual(field.documentContextAfterInput, "")

        plane.engine.canMoveDeleteCursor = { field.documentContextAfterInput == "" }
        let frame = try XCTUnwrap(plane.engine.layout.key(.returnKey)).frame
        let held = TypingLogTouchSample(point: CGPoint(x: frame.midX, y: frame.midY), timestamp: 1)
        plane.began(id: 4, sample: held)
        plane.began(id: 2, sample: down)
        plane.moved(id: 2, sample: left)
        plane.ended(id: 4, sample: held)
        try tapCentered(.character("x"), on: plane, id: 3, at: 1.2)
        plane.ended(id: 2, sample: left)
        XCTAssertEqual(field.text, "aaaa")
    }

    func testDeleteRulerRetracesHostOffsetUnits() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        for last in ["!", "😀", "e\u{301}", "👍🏽", "🇺🇸", "👨‍👩‍👧‍👦"] {
            for unit in ["character", "utf16", "scalar"] {
                let (field, plane, _) = try makeSwipePlane(context: "ab" + last, model: model)
                if unit != "character" { field.utf16Cursor = field.text.utf16.count }
                field.snapsSurrogates = unit == "scalar"
                let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
                let down = TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1)
                let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 12, y: key.midY), timestamp: 1.1)
                plane.began(id: 1, sample: down)
                plane.moved(id: 1, sample: left)
                XCTAssertEqual(field.documentContextBeforeInput, "ab")
                XCTAssertEqual(field.documentContextAfterInput, last)
                plane.cancelled(id: 1, sample: left)
                XCTAssertEqual(field.documentContextBeforeInput, "ab" + last)
                XCTAssertEqual(field.documentContextAfterInput, "")
                plane.began(id: 2, sample: down)
                plane.moved(id: 2, sample: left)
                plane.ended(id: 2, sample: left)
                XCTAssertEqual(field.text, "ab")
                XCTAssertEqual(field.documentContextBeforeInput, "ab")
            }
        }

        let (field, plane, _) = try makeSwipePlane(context: String(repeating: "🐙", count: 8) + "aa", model: model)
        field.utf16Cursor = field.text.utf16.count
        field.contextLimit = 10
        field.afterLimit = 4
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 55, y: key.midY), timestamp: 1.1)
        plane.began(id: 3, sample: TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1))
        plane.moved(id: 3, sample: left)
        XCTAssertEqual(field.documentContextAfterInput, "🐙🐙")
        plane.cancelled(id: 3, sample: left)
        XCTAssertEqual(field.utf16Cursor, field.text.utf16.count)
    }

    func testDeleteRulerRetracesClippedClusters() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        for (text, limit, steps) in [("ab🇺🇸🇫🇷", 10, 2), ("e\u{301}abcdefghi", 10, 1),
                                     ("👍🏽👍🏽👍🏽👍🏽👍🏽aa", 10, 3), ("🇺🇸🇺🇸🇺🇸🇺🇸aa", 10, 4),
                                     ("ab👨‍👩‍👧‍👦", 13, 1)] {
            for snap in [false, true] {
                let (field, plane, _) = try makeSwipePlane(context: text, model: model)
                field.utf16Cursor = text.utf16.count
                field.snapsSurrogates = snap
                field.contextLimit = limit
                field.afterLimit = 4
                let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
                let down = TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1)
                let left = TypingLogTouchSample(point: CGPoint(x: key.midX - CGFloat(steps * 11), y: key.midY), timestamp: 1.1)
                plane.began(id: 1, sample: down)
                plane.moved(id: 1, sample: left)
                XCTAssertEqual(plane.deleteSwipe?.lostCursor, false, text)
                XCTAssertEqual(plane.deleteSwipe?.isActive, true, text)
                plane.cancelled(id: 1, sample: left)
                XCTAssertEqual(field.utf16Cursor, text.utf16.count, text)
                plane.began(id: 2, sample: down)
                plane.moved(id: 2, sample: left)
                field.refusesRightMove = true
                plane.moved(id: 2, sample: down)
                XCTAssertEqual(plane.deleteSwipe?.lostCursor, true, text)
                plane.ended(id: 2, sample: left)
                XCTAssertEqual(field.text, text)
            }
        }
    }

    func testRulerStopsBeforeClippedFamilyAndCrossesIntactEmoji() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        for (text, limit, steps, kept) in [("hello👨‍👩‍👧‍👦abcdefghi", 12, 11, "hello👨‍👩‍👧‍👦"),
                                          ("hello👨‍👩‍👧‍👦a", 10, 2, "hello👨‍👩‍👧‍👦"),
                                          ("hello👨‍👩‍👧‍👦", 8, 1, "hello👨‍👩‍👧‍👦"),
                                          ("hello👩🏽‍💻", 3, 1, "hello👩🏽‍💻"), ("hello👩🏽‍💻", 4, 1, "hello👩🏽‍💻"),
                                          ("hello🕵️‍♀️", 3, 1, "hello🕵️‍♀️"),
                                          ("helloக்\u{200D}ஷ", 1, 1, "helloக்\u{200D}ஷ"),
                                          ("helloக்\u{200D}ஷ", 2, 1, "helloக்\u{200D}ஷ"),
                                          ("helloகா", 1, 1, "helloகா"),
                                          ("helloக்ஷa", 2, 2, "helloக்ஷ"),
                                          ("தமிழ் ", Int.max, 1, "தமிழ்"), ("அம்மா", Int.max, 1, "அம்"),
                                          ("வணக்கம்!", Int.max, 1, "வணக்கம்"), ("a\u{200D} ", Int.max, 1, "a\u{200D}"),
                                          ("hello\u{1100}\u{1161}\u{11A8}", 1, 1, "hello\u{1100}\u{1161}\u{11A8}"),
                                          ("hello\u{1100}\u{1161}\u{11A8}", 2, 1, "hello\u{1100}\u{1161}\u{11A8}"),
                                          ("😀", Int.max, 1, ""), ("🇪🇪", Int.max, 1, ""),
                                          ("🇺🇸🇺🇸🇺🇸🇺🇸aa", 10, 4, "🇺🇸🇺🇸")] {
            for snap in [true, false] {
                let (field, plane, _) = try makeSwipePlane(context: text, model: model)
                field.utf16Cursor = text.utf16.count
                field.contextLimit = limit
                field.afterLimit = limit == 12 ? 4 : .max
                field.snapsSurrogates = snap
                let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
                let left = TypingLogTouchSample(point: CGPoint(x: key.midX - CGFloat(steps * 11), y: key.midY), timestamp: 1.1)
                plane.began(id: 1, sample: TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1))
                plane.moved(id: 1, sample: left)
                XCTAssertEqual(field.utf16Cursor, kept.utf16.count, text)
                plane.ended(id: 1, sample: left)
                XCTAssertEqual(field.text, kept, text)
            }
        }
    }

    func testUnconfirmedFirstStepNeverCommitsATap() throws {
        let (field, plane, _) = try makeSwipePlane(context: "ab🇺🇸🇫🇷")
        field.utf16Cursor = field.text.utf16.count
        field.snapsSurrogates = true
        field.contextLimit = 6
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let down = TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1)
        let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 12, y: key.midY), timestamp: 1.1)
        plane.began(id: 1, sample: down)
        plane.moved(id: 1, sample: left)
        XCTAssertEqual(field.documentContextAfterInput, "")
        plane.ended(id: 1, sample: left)
        XCTAssertEqual(field.text, "ab🇺🇸🇫🇷")

        let (delayed, keys, _) = try makeSwipePlane(context: "abc")
        delayed.maxLeftMove = 0
        keys.began(id: 2, sample: down)
        keys.moved(id: 2, sample: left)
        delayed.maxLeftMove = .max
        delayed.adjustTextPosition(byCharacterOffset: -1) // The host finally applies the request.
        keys.ended(id: 2, sample: left)
        XCTAssertEqual(delayed.text, "abc")
    }

    func testRefusedRollbackInsideFlagSkipsDeletion() throws {
        let text = "ab🇺🇸a"
        let (field, plane, _) = try makeSwipePlane(context: text)
        field.utf16Cursor = text.utf16.count
        field.stopsAtUnit = 4
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 22, y: key.midY), timestamp: 1.1)
        plane.began(id: 1, sample: TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1))
        plane.moved(id: 1, sample: left)
        XCTAssertEqual(field.utf16Cursor, 4)
        XCTAssertEqual(plane.deleteSwipe?.lostCursor, true)
        plane.ended(id: 1, sample: left)
        XCTAssertEqual(field.text, text)
    }

    func testUnmatchedWholeEmojiMoveIsReversedBeforeLift() throws {
        let text = "hello👨‍👩‍👧‍👦"
        let (field, plane, _) = try makeSwipePlane(context: text)
        field.utf16Cursor = text.utf16.count
        field.movesByGrapheme = true
        field.contextLimit = 8
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 11, y: key.midY), timestamp: 1.1)
        plane.began(id: 1, sample: TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1))
        plane.moved(id: 1, sample: left)
        XCTAssertEqual(field.utf16Cursor, text.utf16.count)
        XCTAssertEqual(plane.deleteSwipe?.lostCursor, true)
        plane.ended(id: 1, sample: left)
        XCTAssertEqual(field.text, text)
    }

    func testClippedFlagRestoresWholeCharacterMovement() throws {
        let text = "🇺🇸🇫🇷🇺🇸🇫🇷aa"
        let (field, plane, _) = try makeSwipePlane(context: text)
        field.utf16Cursor = text.utf16.count
        field.movesByGrapheme = true
        field.contextLimit = 8
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 33, y: key.midY), timestamp: 1.1)
        plane.began(id: 1, sample: TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1))
        plane.moved(id: 1, sample: left)
        plane.cancelled(id: 1, sample: left)
        XCTAssertEqual(field.utf16Cursor, text.utf16.count)
        XCTAssertEqual(field.text, text)
    }

    func testAmbiguousSurrogateWindowRestoresEarlierStepsAndSkipsDeletion() throws {
        for text in ["👨‍👩‍👧‍👦", "👨‍👩‍👧‍👦a"] {
            let (field, plane, _) = try makeSwipePlane(context: text)
            field.utf16Cursor = text.utf16.count
            field.afterLimit = 1
            let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
            let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 22, y: key.midY), timestamp: 1.1)
            plane.began(id: 1, sample: TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1))
            plane.moved(id: 1, sample: left)
            XCTAssertEqual(field.utf16Cursor, text.utf16.count)
            plane.ended(id: 1, sample: left)
            XCTAssertEqual(field.text, text)
            XCTAssertEqual(field.utf16Cursor, text.utf16.count)
        }
    }

    /// A pending dictation draft blocks the caret, so there is no ruler. A Delete drag
    /// past the threshold, held past the repeat delay and brought back to the start,
    /// must erase nothing: on b21a51e1 the drag was ignored and repeat wiped the field.
    func testBlockedCursorDeleteDragHeldPastRepeatErasesNothing() async throws {
        let original = "See you Friday after work!"
        let (field, plane, _) = try makeSwipePlane(context: original)
        plane.engine.canMoveDeleteCursor = { false }
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        func sample(_ steps: CGFloat) -> TypingLogTouchSample {
            TypingLogTouchSample(point: CGPoint(x: key.midX - steps * 11, y: key.midY), timestamp: 1)
        }
        plane.began(id: 1, sample: sample(0))
        defer { plane.cancelAllTouches() }
        plane.moved(id: 1, sample: sample(2))
        // Hold well past `repeatDelay` (0.36 s) and several repeat intervals.
        let hold = XCTestExpectation(description: "hold past repeat")
        hold.isInverted = true
        let result = await XCTWaiter.fulfillment(of: [hold], timeout: FullKeyboardEngine.repeatDelay + 0.5)
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(field.text, original, "Repeat must not run after a blocked drag")
        plane.moved(id: 1, sample: sample(0))
        plane.ended(id: 1, sample: sample(0))
        XCTAssertEqual(field.text, original, "Lifting must not tap")
    }

    /// Delete goes down on an empty line with the caret free, then a draft arrives
    /// and blocks it before the drag crosses the threshold: the drag still ends the
    /// touch, and lifting deletes nothing.
    func testDraftArrivingBeforeThresholdOnEmptyLineErasesNothing() throws {
        let original = "first\n"
        let (field, plane, _) = try makeSwipePlane(context: original)
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        func sample(_ steps: CGFloat) -> TypingLogTouchSample {
            TypingLogTouchSample(point: CGPoint(x: key.midX - steps * 11, y: key.midY), timestamp: 1)
        }
        plane.engine.canMoveDeleteCursor = { true }
        plane.began(id: 1, sample: sample(0))
        plane.engine.canMoveDeleteCursor = { false }
        plane.moved(id: 1, sample: sample(2))
        plane.ended(id: 1, sample: sample(2))
        XCTAssertEqual(field.text, original, "Lifting must not tap")
    }

    func testLetterEndsDeleteRepeatWithoutAnotherDeletion() async throws {
        let (field, plane, _) = try makeSwipePlane(context: "work!")
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let down = TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1)
        plane.began(id: 1, sample: down)
        defer { plane.cancelAllTouches() }
        let repeated = expectation(description: "first repeat")
        plane.onKeyDown = { [weak plane] kind in
            guard kind == .delete, let plane else { return }
            plane.onKeyDown = nil
            XCTAssertEqual(field.text, "work")
            do { try self.tapCentered(.character("s"), on: plane, id: 2, at: 1.5) }
            catch { XCTFail(String(describing: error)) }
            repeated.fulfill()
        }
        let result = await XCTWaiter.fulfillment(of: [repeated], timeout: 3)
        XCTAssertEqual(result, .completed)
        plane.ended(id: 1, sample: down)
        XCTAssertEqual(field.text, "works")
    }

    func testHeldDeleteDragWithSelectionDeletesOnlySelectionOnLift() async throws {
        let (field, plane, _) = try makeSwipePlane(context: "See you Friday")
        field.adjustTextPosition(byCharacterOffset: -6)
        field.selected = 6
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let down = TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1)
        let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 10, y: key.midY), timestamp: 1.1)
        plane.began(id: 1, sample: down)
        plane.moved(id: 1, sample: left)
        try await Task.sleep(for: .milliseconds(880))
        XCTAssertEqual(field.text, "See you Friday")
        XCTAssertEqual(field.selectedText, "Friday")
        plane.ended(id: 1, sample: left)
        XCTAssertEqual(field.text, "See you ")
    }

    func testDeleteLiftRolloverAndFieldReset() throws {
        let (field, plane, _) = try makeSwipePlane(context: "Friday work!?")
        let key = try XCTUnwrap(plane.engine.layout.key(.delete)).frame
        let down = TypingLogTouchSample(point: CGPoint(x: key.midX, y: key.midY), timestamp: 1)
        let left = TypingLogTouchSample(point: CGPoint(x: key.midX - 90, y: key.midY), timestamp: 1.1)
        plane.began(id: 1, sample: down)
        plane.ended(id: 1, sample: left)
        XCTAssertEqual(field.text, "Friday work!")
        plane.began(id: 2, sample: down)
        try tapCentered(.character("s"), on: plane, id: 3, at: 1.2)
        plane.ended(id: 2, sample: down)
        XCTAssertEqual(field.text, "Friday works")

        plane.began(id: 4, sample: down)
        plane.moved(id: 4, sample: left)
        plane.engine.configureForField()
        try tapCentered(.character("x"), on: plane, id: 5, at: 1.4)
        plane.ended(id: 4, sample: left)
        XCTAssertEqual(field.text, "Friday worksx")

        field.adjustTextPosition(byCharacterOffset: -6)
        field.selected = 6
        plane.began(id: 6, sample: down)
        plane.moved(id: 6, sample: left)
        plane.ended(id: 6, sample: left)
        XCTAssertEqual(field.text, "Friday ")

        let shift = try XCTUnwrap(plane.engine.layout.key(.shift)).frame
        plane.began(id: 7, sample: TypingLogTouchSample(point: CGPoint(x: shift.midX, y: shift.midY), timestamp: 2))
        plane.began(id: 8, sample: down)
        plane.moved(id: 8, sample: left)
        // Return the preview to zero. Lift alone no longer changes the shown range.
        plane.moved(id: 8, sample: down)
        plane.ended(id: 8, sample: down)
        plane.ended(id: 7, sample: left)
        try tapCentered(.character("a"), on: plane, id: 9, at: 2.2)
        XCTAssertEqual(field.text, "Friday a")

        plane.engine.shift = ShiftStateMachine(state: .locked)
        plane.began(id: 10, sample: down)
        try tapCentered(.shift, on: plane, id: 11, at: 3)
        plane.ended(id: 10, sample: down)
        try tapCentered(.character("b"), on: plane, id: 12, at: 3.2)
        XCTAssertEqual(field.text, "Friday B")

        let (sentence, auto, _) = try makeSwipePlane(context: "Hello. ", autocapitalization: .sentences)
        auto.began(id: 13, sample: down)
        try tapCentered(.shift, on: auto, id: 14, at: 4)
        auto.ended(id: 13, sample: down)
        try tapCentered(.character("a"), on: auto, id: 15, at: 4.2)
        XCTAssertEqual(sentence.text, "Hello.A")
    }

    private func drainStrip(on engine: FullKeyboardEngine) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            engine.suggestionWorker.queue.async {
                Task { @MainActor in
                    await Task.yield()
                    continuation.resume()
                }
            }
        }
    }

    private func swipeWord(_ word: String, on plane: KeyboardKeyPlaneView, id: Int, startTime: TimeInterval) {
        let points = SwipePath.through(word, keys: plane.engine.swipeKeys)
        guard let first = points.first, let last = points.last else { return }
        var t = startTime
        plane.began(id: id, sample: TypingLogTouchSample(point: first, timestamp: t))
        for pt in points.dropFirst() {
            t += 0.012
            plane.moved(id: id, sample: TypingLogTouchSample(point: pt, timestamp: t))
        }
        plane.ended(id: id, sample: TypingLogTouchSample(point: last, timestamp: t + 0.012))
    }

    // MARK: - Check 1: Cross-row neighbor-center & lower-half slip matrix

    func testCrossRowAdjacentMatrixCenterAndLowerHalfLandings() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        let p = TypingDecoder.Parameters.tuned(for: "en")
        let rows: [[Character]] = [Array("qwertyuiop"), Array("asdfghjkl"), Array("zxcvbnm")]
        var rowOf: [Character: Int] = [:]
        for (r, row) in rows.enumerated() {
            for ch in row { rowOf[ch] = r }
        }

        for width in [CGFloat(393), CGFloat(402)] {
            let layout = KeyboardLayout(width: width)
            let keys = try XCTUnwrap(TypingDecoder.Keys(layout: layout))
            let sx = Double(keys.pitch.width) * p.sigmaX
            let sy = Double(keys.pitch.height) * p.sigmaY

            var totalPairs = 0
            var downwardPairs = 0
            var upwardPairs = 0

            for (from, fromCenter) in keys.centres {
                guard let r0 = rowOf[from] else { continue }
                let fromKey = try XCTUnwrap(layout.key(.character(String(from))))
                let fromCode = Int(try XCTUnwrap(model.codes[from]))
                let dyOffset = 0.15 * fromKey.frame.height
                let lowPt = CGPoint(x: fromCenter.x, y: fromCenter.y + dyOffset)
                let highPt = CGPoint(x: fromCenter.x, y: fromCenter.y - dyOffset)
                XCTAssertTrue(fromKey.frame.contains(lowPt), "width \(width): lowPt outside '\(from)' frame")
                XCTAssertTrue(fromKey.frame.contains(highPt), "width \(width): highPt outside '\(from)' frame")

                let matrix = try XCTUnwrap(
                    TypingDecoder.tapCostMatrix(taps: [fromCenter, lowPt, highPt], model: model, keys: keys, parameters: p)
                )
                let centerRow = matrix[0]
                let lowRow = matrix[1]
                let highRow = matrix[2]

                XCTAssertEqual(centerRow[fromCode], 0, accuracy: 1e-12, "width \(width): '\(from)' center self-cost")
                XCTAssertEqual(lowRow[fromCode], 0, accuracy: 1e-12, "width \(width): '\(from)' lower-half self-cost")
                XCTAssertEqual(highRow[fromCode], 0, accuracy: 1e-12, "width \(width): '\(from)' upper-half self-cost")

                for (to, toCenter) in keys.centres {
                    guard let r1 = rowOf[to], abs(r0 - r1) == 1 else { continue }
                    let normDX = abs(fromCenter.x - toCenter.x) / keys.pitch.width
                    guard normDX <= 0.55 else { continue }
                    let toCode = Int(try XCTUnwrap(model.codes[to]))
                    let centerCost = centerRow[toCode]
                    let lowCost = lowRow[toCode]
                    let highCost = highRow[toCode]

                    // 1. Exact neighbor center stays within maxTapCost for all 50 directed cross-row pairs.
                    XCTAssertLessThanOrEqual(
                        centerCost, p.maxTapCost,
                        "width \(width): \(from)->\(to) center cost \(centerCost) > maxTapCost \(p.maxTapCost)"
                    )

                    // 2. Lower-half landing (dy = +0.15 * keyHeight) matches isotropic Gaussian budget
                    //    (a swipe-fitted narrow sigmaY like en.hxkg blows right past this budget).
                    let dx = Double(lowPt.x - toCenter.x) / sx
                    let dyTo = Double(lowPt.y - toCenter.y) / sy
                    let dySelf = Double(dyOffset) / sy
                    let expectedLow = 0.5 * (dx * dx + dyTo * dyTo) - 0.5 * (dySelf * dySelf)
                    XCTAssertEqual(
                        lowCost, expectedLow, accuracy: 1e-9,
                        "width \(width): \(from)->\(to) lower-half cost drifted from isotropic Gaussian"
                    )

                    if r1 > r0 {
                        // Moving lower on `from` moves closer to row below: strictly below maxTapCost and centerCost.
                        XCTAssertLessThanOrEqual(
                            lowCost, p.maxTapCost,
                            "width \(width): \(from)->\(to) lower-half cost \(lowCost) > maxTapCost"
                        )
                        XCTAssertLessThan(lowCost, centerCost, "width \(width): \(from)->\(to) lower-half should cheapen downward slip")
                        downwardPairs += 1
                    } else {
                        // Moving lower on `from` shifts away from row above: bounded smoothly without collapse.
                        XCTAssertLessThanOrEqual(
                            lowCost, p.maxTapCost + 2.0,
                            "width \(width): \(from)->\(to) lower-half upward cost \(lowCost) collapsed past budget"
                        )
                        // Symmetrically, upper-half landing keeps every upward cross-row pair within maxTapCost.
                        XCTAssertLessThanOrEqual(
                            highCost, p.maxTapCost,
                            "width \(width): \(from)->\(to) upper-half cost \(highCost) > maxTapCost"
                        )
                        XCTAssertLessThan(highCost, centerCost, "width \(width): \(from)->\(to) upper-half should cheapen upward slip")
                        upwardPairs += 1
                    }
                    totalPairs += 1
                }
            }

            // 36 row-0 <-> row-1 + 14 row-1 <-> row-2 = 50 directed cross-row adjacent pairs.
            XCTAssertEqual(totalPairs, 50, "width \(width): expected all 50 directed cross-row QWERTY pairs")
            XCTAssertEqual(downwardPairs, 25, "width \(width): expected 25 downward cross-row pairs")
            XCTAssertEqual(upwardPairs, 25, "width \(width): expected 25 upward cross-row pairs")
        }
    }

    func testCuratedCrossRowOneAndTwoSlipTyposAtDeadCenter() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        // 1-slip and 2-slip dead-center typos verified to auto-correct cleanly on space.
        // (Double cross-row 'defjnjtely' stays strip-only near-miss: covered in Check 4.)
        let cases: [(typed: String, expected: String)] = [
            ("everythjnf", "everything"),
            ("workjnf", "working"),
            ("mornjnf", "morning"),
            ("versikn", "version"),
            ("thjnk", "think"),
            ("workjng", "working"),
            ("mornjng", "morning"),
            ("questjon", "question"),
            ("defjnitely", "definitely"),
            ("problwm", "problem"),
            ("tomkrrow", "tomorrow"),
            ("yesterdsy", "yesterday"),
        ]

        for (typed, expected) in cases {
            let (target, engine, _) = try makeEngine(model: model, step: 0.1)
            try tapCentered(typed + " ", on: engine)
            XCTAssertEqual(
                target.text, expected + " ",
                "dead-center typo '\(typed)' should auto-correct to '\(expected)', got '\(target.text)'"
            )
        }
    }

    func testCrossRowSlipsWithLowerHalfThumbLandingAutoCorrect() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        // Downward cross-row intended targets tapped on the lower half (dy = +0.15 * keyHeight)
        // of the row-above neighbor key.
        let realCases: [(typed: String, slippedIndices: Set<Int>, expected: String)] = [
            ("enouyh", [4], "enough"),        // row 0 'y' (+0.15h) -> row 1 'g'
            ("woried", [3], "worked"),        // row 0 'i' (+0.15h) -> row 1 'k'
            ("difrerent", [3], "different"),  // row 0 'r' (+0.15h) -> row 1 'f'
            ("prohlem", [3], "problem"),      // row 1 'h' (+0.15h) -> row 2 'b'
            ("mornijg", [5], "morning"),      // row 1 'j' (+0.15h) -> row 2 'n'
            ("versioj", [6], "version"),      // row 1 'j' (+0.15h) -> row 2 'n'
        ]

        for (typed, slipped, expected) in realCases {
            let (target, engine, _) = try makeEngine(model: model, step: 0.1)
            for (idx, ch) in typed.enumerated() {
                let frame = try XCTUnwrap(engine.layout.key(.character(String(ch)))).frame
                let dy: CGFloat = slipped.contains(idx) ? 0.15 * frame.height : 0
                let pt = CGPoint(x: frame.midX, y: frame.midY + dy)
                engine.touchBegan(id: 1, at: pt)
                engine.touchEnded(id: 1, at: pt)
            }
            try tapCentered(" ", on: engine)
            XCTAssertEqual(
                target.text, expected + " ",
                "lower-half cross-row slip '\(typed)' should auto-correct to '\(expected)', got '\(target.text)'"
            )
        }
    }

    // MARK: - Check 2: Async `.background` strip-stability invariant

    func testAsyncBackgroundMultiWordSentencesNeverBlankSuggestionTail() async throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        let sentences: [(typed: String, expected: String, alwaysHasFreshTail: Bool)] = [
            ("please check the new version tomorrow morning ", "please check the new version tomorrow morning ", true),
            ("i think everything works really well ", "I think everything works really well ", false),
            ("we have a quick question about the keyboard ", "we have a quick question about the keyboard ", false),
            ("thjnk about workjng on everythjnf today ", "think about working on everything today ", false),
        ]

        // Test both settled per-keystroke pacing (every placeholder + fresh publish observed)
        // and rapid burst pacing (2 letters typed back-to-back while worker work is in flight).
        for burstSize in [1, 2] {
            for (typed, expected, alwaysHasFreshTail) in sentences {
                let (target, engine, _) = try makeEngine(execution: .background, model: model, step: 0.08)
                XCTAssertGreaterThan(engine.suggestions.count, 1, "sentence starters should populate tail slots")

                var currentWord = ""
                var hadTailBeforeKey = false
                var isFinalLetterOfWord = false
                var inFlight = false
                var keySnapshots: [[KeyboardSuggestion]] = []
                var placeholderViolations: [String] = []
                var flashViolations: [String] = []
                var strictViolations: [String] = []
                var lastSnapshot = engine.suggestions

                engine.onChange = { [weak engine] in
                    guard let engine else { return }
                    let snap = engine.suggestions
                    guard snap != lastSnapshot else { return }
                    lastSnapshot = snap
                    guard !currentWord.isEmpty else { return }
                    keySnapshots.append(snap)
                    let isLiteralOnly = snap.count == 1 && snap.first?.kind == .keepLiteral
                    if isLiteralOnly && inFlight && hadTailBeforeKey {
                        placeholderViolations.append(
                            "burst=\(burstSize) word='\(currentWord)' snap=\(snap.map(\.displayText))"
                        )
                    }
                    if isLiteralOnly && alwaysHasFreshTail && hadTailBeforeKey {
                        // A populated tail may only collapse once the word is finished and the
                        // single literal is that completed word; any other mid-word 1-slot frame
                        // is the flicker regression.
                        let literal = snap.first?.replacement ?? ""
                        let wordCompleted = isFinalLetterOfWord
                            && literal.compare(currentWord, options: .caseInsensitive) == .orderedSame
                        if !wordCompleted {
                            strictViolations.append(
                                "burst=\(burstSize) word='\(currentWord)' final=\(isFinalLetterOfWord) "
                                    + "inFlight=\(inFlight) snap=\(snap.map(\.displayText))"
                            )
                        }
                    }
                }

                var lettersSinceDrain = 0
                let word = Array(typed)
                for (index, ch) in word.enumerated() {
                    if ch == " " {
                        currentWord = ""
                        hadTailBeforeKey = false
                        keySnapshots = []
                        lettersSinceDrain = 0
                        try tapCentered(" ", on: engine)
                        await drainStrip(on: engine)
                        lastSnapshot = engine.suggestions
                        continue
                    }

                    // Whenever slots 1-2 are populated right before a mid-word keystroke,
                    // the synchronous placeholder must carry them without flashing to [keepLiteral].
                    hadTailBeforeKey = engine.suggestions.count > 1
                    keySnapshots = [engine.suggestions]
                    currentWord.append(ch)
                    isFinalLetterOfWord = index == word.count - 1 || word[index + 1] == " "
                    let frame = try XCTUnwrap(engine.layout.key(.character(String(ch)))).frame
                    let pt = CGPoint(x: frame.midX, y: frame.midY)
                    inFlight = true
                    engine.touchBegan(id: 1, at: pt)
                    engine.touchEnded(id: 1, at: pt)
                    if hadTailBeforeKey {
                        XCTAssertGreaterThan(
                            engine.suggestions.count, 1,
                            "burst=\(burstSize) word='\(currentWord)': synchronous placeholder blanked tail"
                        )
                    }
                    inFlight = false
                    lettersSinceDrain += 1
                    if lettersSinceDrain >= burstSize {
                        await drainStrip(on: engine)
                        // Detect any transient (>1) -> (1 [keepLiteral]) -> (>1) flash within this keystroke.
                        if keySnapshots.count >= 3 {
                            for i in 1..<(keySnapshots.count - 1) {
                                let mid = keySnapshots[i]
                                if keySnapshots[i - 1].count > 1
                                    && mid.count == 1 && mid.first?.kind == .keepLiteral
                                    && keySnapshots[i + 1].count > 1 {
                                    flashViolations.append("burst=\(burstSize) word='\(currentWord)' flashed to [keepLiteral]")
                                }
                            }
                        }
                        lettersSinceDrain = 0
                    }
                }

                XCTAssertTrue(
                    placeholderViolations.isEmpty,
                    "in-flight 1-slot [keepLiteral] strip flashes:\n\(placeholderViolations.joined(separator: "\n"))"
                )
                XCTAssertTrue(
                    flashViolations.isEmpty,
                    "transient (>1 -> [keepLiteral] -> >1) flashes:\n\(flashViolations.joined(separator: "\n"))"
                )
                XCTAssertTrue(
                    strictViolations.isEmpty,
                    "unexpected 1-slot [keepLiteral] frames on completion-rich sentence:\n\(strictViolations.joined(separator: "\n"))"
                )
                XCTAssertEqual(target.text, expected, "burst=\(burstSize): async background text mismatch")
            }
        }
    }

    func testAsyncBackgroundRejectsStaleCarriedTailTapsWhileInFlightThenAcceptsFreshTail() async throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        let (target, engine, _) = try makeEngine(execution: .background, model: model, step: 0.08)

        for ch in "ever" {
            try tapCentered(String(ch), on: engine)
            await drainStrip(on: engine)
        }
        let initialTail = Array(engine.suggestions.dropFirst())
        XCTAssertFalse(initialTail.isEmpty, "expected populated tail slots after 'ever'")

        // Block the background suggestion worker to simulate an in-flight decode.
        let release = DispatchSemaphore(value: 0)
        let blocked = expectation(description: "suggestion worker blocked")
        engine.suggestionWorker.submit({
            blocked.fulfill()
            release.wait()
            return 0
        }, completion: { _ in })
        let result = await XCTWaiter.fulfillment(of: [blocked], timeout: 5)
        XCTAssertEqual(result, .completed)
        var released = false
        defer { if !released { release.signal() } }

        // Type 'y' while worker is blocked: slot 0 updates to "every", previous tail stays visually held.
        try tapCentered("y", on: engine)
        XCTAssertEqual(target.text, "every")
        XCTAssertEqual(engine.suggestions.first?.replacement, "every")
        XCTAssertEqual(engine.suggestions.first?.kind, .keepLiteral)
        for stale in initialTail {
            XCTAssertTrue(engine.suggestions.dropFirst().contains(stale), "tail pill '\(stale.displayText)' should remain held")
            engine.acceptSuggestion(stale)
            XCTAssertEqual(target.text, "every", "tapping stale carried tail pill '\(stale.displayText)' corrupted buffer")
        }

        // Type another letter ('t') while worker is still blocked: stale tail pills must stay ignored.
        try tapCentered("t", on: engine)
        XCTAssertEqual(target.text, "everyt")
        XCTAssertEqual(engine.suggestions.first?.replacement, "everyt")
        for stale in initialTail {
            engine.acceptSuggestion(stale)
            XCTAssertEqual(target.text, "everyt", "second-keystroke stale tail tap '\(stale.displayText)' corrupted buffer")
        }

        // Release worker and drain: fresh suggestions publish and become safely tappable again.
        release.signal()
        released = true
        await drainStrip(on: engine)
        let freshTail = try XCTUnwrap(engine.suggestions.dropFirst().first, "expected fresh tail after worker drains")
        engine.acceptSuggestion(freshTail)
        XCTAssertEqual(target.text, freshTail.replacement + " ", "fresh tail pill should replace 'everyt' once published")
    }

    func testAsyncBackgroundRolloverBorderTapsKeepContinuationCachePopulated() async throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        let pairs: [(first: String, second: String, neighborSide: CGFloat)] = [
            // Hold 't', press 1 pt left of 'h' hitFrame (inside 'g'): 'th' dominates 'tg'.
            ("t", "h", -1),
            // Hold 'q', press 1 pt left of 'u' hitFrame (inside 'y'): 'qu' dominates 'qy'.
            ("q", "u", -1),
            // Hold 'w', press 1 pt left of 'h' hitFrame (inside 'g'): 'wh' dominates 'wg'.
            ("w", "h", -1),
            // Hold 's', press 1 pt left of 'h' hitFrame (inside 'g'): 'sh' dominates 'sg'.
            ("s", "h", -1),
        ]

        for (first, second, borderOffset) in pairs {
            let (_, engine, _) = try makeEngine(execution: .background, model: model, step: 0.04)

            // Block the background worker so only synchronous on-demand continuation population can answer.
            let release = DispatchSemaphore(value: 0)
            let blocked = expectation(description: "worker blocked for \(first)->\(second)")
            engine.suggestionWorker.submit({
                blocked.fulfill()
                release.wait()
                return 0
            }, completion: { _ in })
            let result = await XCTWaiter.fulfillment(of: [blocked], timeout: 5)
            XCTAssertEqual(result, .completed)
            defer { release.signal() }

            let k1 = try XCTUnwrap(engine.layout.key(.character(first)))
            let k2 = try XCTUnwrap(engine.layout.key(.character(second)))
            let p1 = CGPoint(x: k1.frame.midX, y: k1.frame.midY)
            let borderX = borderOffset < 0 ? k2.hitFrame.minX + borderOffset : k2.hitFrame.maxX + borderOffset
            let p2 = CGPoint(x: borderX, y: k2.frame.midY)

            engine.touchBegan(id: 1, at: p1)
            engine.touchBegan(id: 2, at: p2)

            XCTAssertNotNil(
                engine.continuationCache,
                "\(first)->\(second): continuationCache must populate synchronously on rollover border tap"
            )
            XCTAssertNotNil(
                engine.continuationMass(model),
                "\(first)->\(second): continuationMass must be non-nil immediately after rollover border tap"
            )
            XCTAssertEqual(
                engine.touches[2]?.key.character, second,
                "\(first)->\(second): letterOdds should bias border tap to '\(second)'"
            )

            engine.touchEnded(id: 1, at: p1)
            engine.touchEnded(id: 2, at: p2)
        }
    }

    // MARK: - Check 3: Mid-word space-split, swipe-rollover & proper-noun resilience

    func testMidWordRowTwoDownwardDriftNeverSplitsWordOrInsertsDoubleSpacePeriod() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        let rowTwoTargets: Set<Character> = ["c", "v", "b", "n"]
        let words = [
            "recommendations",
            "everything",
            "version",
            "keyboard",
            "convenience",
            "convincing",
            "environment",
            "abandonment",
        ]

        for drift in [CGFloat(8), CGFloat(10), CGFloat(12)] {
            for word in words {
                let (field, plane, _) = try makeSwipePlane(model: model, step: 0.08)
                var t: TimeInterval = 10.0
                var touchID = 1
                var driftedCount = 0

                for (idx, ch) in word.enumerated() {
                    let key = try XCTUnwrap(plane.engine.layout.key(.character(String(ch))))
                    if idx > 0 && rowTwoTargets.contains(ch) {
                        let start = CGPoint(x: key.frame.midX, y: key.frame.maxY - 3)
                        let end = CGPoint(x: start.x, y: start.y + drift)
                        XCTAssertEqual(
                            plane.engine.layout.hitTest(end)?.kind, .space,
                            "drift \(drift) pt off '\(ch)' in '\(word)' must actually enter the space hit band"
                        )
                        plane.began(id: touchID, sample: TypingLogTouchSample(point: start, timestamp: t))
                        plane.moved(id: touchID, sample: TypingLogTouchSample(point: end, timestamp: t + 0.02))
                        XCTAssertEqual(
                            plane.engine.touches[touchID]?.key.kind, .character(String(ch)),
                            "drift \(drift) pt off '\(ch)' mid-word in '\(word)' must stay '\(ch)'"
                        )
                        plane.ended(id: touchID, sample: TypingLogTouchSample(point: end, timestamp: t + 0.04))
                        driftedCount += 1
                    } else {
                        try tapCentered(.character(String(ch)), on: plane, id: touchID, at: t)
                    }
                    touchID += 1
                    // Fast 80 ms cadence is well within DoubleSpacePeriod's threshold.
                    t += 0.08
                }

                XCTAssertGreaterThan(driftedCount, 0, "word '\(word)' must exercise at least one mid-word row-2 drift")
                XCTAssertFalse(field.text.contains(" "), "drift \(drift) pt split '\(word)' into '\(field.text)'")
                XCTAssertFalse(field.text.contains(". "), "drift \(drift) pt triggered DoubleSpacePeriod in '\(word)': '\(field.text)'")
                XCTAssertEqual(field.text, word, "drift \(drift) pt mutated '\(word)' to '\(field.text)'")
            }
        }

        // Positive control: a deliberate downward slide onto the space bar still inserts a space.
        let (field, plane, _) = try makeSwipePlane(model: model, step: 0.08)
        try tapCentered(.character("c"), on: plane, id: 1, at: 1.0)
        try tapCentered(.character("a"), on: plane, id: 2, at: 1.08)
        let b = try XCTUnwrap(plane.engine.layout.key(.character("b")))
        let space = try XCTUnwrap(plane.engine.layout.key(.space))
        let start = CGPoint(x: b.frame.midX, y: b.frame.maxY - 3)
        let deliberate = CGPoint(x: start.x, y: space.frame.minY + 12)
        plane.began(id: 3, sample: TypingLogTouchSample(point: start, timestamp: 1.16))
        plane.moved(id: 3, sample: TypingLogTouchSample(point: deliberate, timestamp: 1.20))
        plane.ended(id: 3, sample: TypingLogTouchSample(point: deliberate, timestamp: 1.24))
        XCTAssertEqual(field.text, "ca ", "deliberate slide into space bar must still type space")
    }

    func testMidWordFastTwoThumbRolloversUpTo1_6xPitchNeverInjectSwipeWord() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        let rollCases: [(prefix: String, startKey: String, direction: CGFloat)] = [
            ("re", "a", 1),
            ("ev", "e", 1),
            ("ke", "i", 1),
            ("co", "t", 1),
            ("in", "c", 1),
            ("pr", "o", -1),
        ]

        // 1. Mid-word single-finger fast drags up to 1.6x pitch stay below 1.65x swipe promotion.
        for factor in [CGFloat(1.1), CGFloat(1.35), CGFloat(1.5), CGFloat(1.6)] {
            for (prefix, startKey, dir) in rollCases {
                let (field, plane, _) = try makeSwipePlane(model: model, step: 0.06)
                var t: TimeInterval = 5.0
                var id = 1
                for ch in prefix {
                    try tapCentered(.character(String(ch)), on: plane, id: id, at: t)
                    id += 1
                    t += 0.06
                }
                let key = try XCTUnwrap(plane.engine.layout.key(.character(startKey)))
                let pitch = plane.engine.layout.swipePitch
                let p0 = CGPoint(x: key.frame.midX, y: key.frame.midY)
                let pMid = CGPoint(x: p0.x + dir * pitch * factor * 0.5, y: p0.y)
                let pEnd = CGPoint(x: p0.x + dir * pitch * factor, y: p0.y)

                plane.began(id: id, sample: TypingLogTouchSample(point: p0, timestamp: t))
                plane.moved(id: id, sample: TypingLogTouchSample(point: pMid, timestamp: t + 0.025))
                plane.moved(id: id, sample: TypingLogTouchSample(point: pEnd, timestamp: t + 0.05))
                XCTAssertFalse(
                    plane.swipe?.isSwiping == true,
                    "prefix='\(prefix)' key='\(startKey)' factor=\(factor)x promoted to swipe mid-word"
                )
                plane.ended(id: id, sample: TypingLogTouchSample(point: pEnd, timestamp: t + 0.065))

                XCTAssertFalse(
                    field.text.contains(" "),
                    "prefix='\(prefix)' key='\(startKey)' factor=\(factor)x injected a space: '\(field.text)'"
                )
                XCTAssertEqual(
                    field.text, prefix + startKey,
                    "prefix='\(prefix)' key='\(startKey)' factor=\(factor)x corrupted text to '\(field.text)'"
                )
            }
        }

        // 2. Overlapping two-thumb rollover mid-word: thumb 1 holds while thumb 2 presses and drifts 1.55x pitch.
        for (prefix, startKey, dir) in rollCases {
            let (field, plane, _) = try makeSwipePlane(model: model, step: 0.05)
            try tapCentered(.character(String(prefix.first!)), on: plane, id: 1, at: 1.0)
            let heldKey = try XCTUnwrap(plane.engine.layout.key(.character(String(prefix.last!))))
            let heldPt = CGPoint(x: heldKey.frame.midX, y: heldKey.frame.midY)
            let secondKey = try XCTUnwrap(plane.engine.layout.key(.character(startKey)))
            let pitch = plane.engine.layout.swipePitch
            let s0 = CGPoint(x: secondKey.frame.midX, y: secondKey.frame.midY)
            let s1 = CGPoint(x: s0.x + dir * pitch * 1.55, y: s0.y)

            plane.began(id: 2, sample: TypingLogTouchSample(point: heldPt, timestamp: 1.05))
            plane.began(id: 3, sample: TypingLogTouchSample(point: s0, timestamp: 1.07))
            plane.ended(id: 2, sample: TypingLogTouchSample(point: heldPt, timestamp: 1.09))
            plane.moved(id: 3, sample: TypingLogTouchSample(point: s1, timestamp: 1.11))
            XCTAssertFalse(plane.swipe?.isSwiping == true, "two-thumb 1.55x rollover promoted to swipe")
            plane.ended(id: 3, sample: TypingLogTouchSample(point: s1, timestamp: 1.13))

            XCTAssertFalse(field.text.contains(" "), "two-thumb rollover injected space: '\(field.text)'")
            XCTAssertEqual(field.text, prefix + startKey, "two-thumb rollover mismatch for '\(prefix)+\(startKey)'")
        }
    }

    func testLowercaseCommonWordsResistStrongProperNounHijacksWhileIntentionalProperNounsWork() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        let names = try XCTUnwrap(HexWordList.bundled("en", "names"))

        // Every proper noun below is strongly capitalised (en.names share >= 90) and rare
        // (unigramCost > SwipeTyping.commonNameCost = 10.0) in the bundled English model.
        let pairs: [(common: String, proper: String)] = [
            ("lots", "lakers"),
            ("time", "tina"),
            ("back", "beck"),
            ("part", "parker"),
            ("play", "plato"),
            ("work", "wong"),
            ("long", "logan"),
            ("home", "homer"),
        ]

        // 1. Lowercase mid-sentence swipe ranking prefers the common English word when within penalty margin;
        //    explicit shift restores the proper noun's unpenalised rank.
        let (rankField, rankPlane, _) = try makeSwipePlane(context: "we have", autocapitalization: .sentences, model: model)
        rankPlane.engine.refreshAutoCapitalization()
        XCTAssertFalse(rankPlane.engine.isUppercase)
        XCTAssertFalse(rankPlane.engine.swipeStartsSentence)
        let swipe = try XCTUnwrap(rankPlane.swipe)

        for (common, proper) in pairs {
            let share = try XCTUnwrap(names.value(of: proper), "missing '\(proper)' in en.names")
            XCTAssertGreaterThanOrEqual(share, TypingDecoder.strongProperNounShare, "'\(proper)' share \(share) < 90")
            let idx = try XCTUnwrap(model.index(of: proper), "missing '\(proper)' in en.hextm")
            XCTAssertGreaterThan(model.unigramCost(idx), SwipeTyping.commonNameCost, "'\(proper)' must be a rare model word")

            let close = [
                SwipeDecoder.Candidate(text: proper, cost: 10.0),
                SwipeDecoder.Candidate(text: common, cost: 11.5),
            ]
            XCTAssertEqual(
                swipe.ranked(close), [common, proper],
                "lowercase mid-sentence swipe should prefer '\(common)' over strong proper noun '\(proper)'"
            )
        }

        // Shift restores proper-noun priority across all 8 pairs.
        try tapCentered(.shift, on: rankPlane, id: 90, at: 5.0)
        XCTAssertTrue(rankPlane.engine.isUppercase)
        for (common, proper) in pairs {
            let close = [
                SwipeDecoder.Candidate(text: proper, cost: 10.0),
                SwipeDecoder.Candidate(text: common, cost: 11.5),
            ]
            XCTAssertEqual(
                swipe.ranked(close), [proper, common],
                "shifted swipe should restore unpenalised rank for '\(proper)'"
            )
        }
        _ = rankField

        // 2. End-to-end mid-sentence glides of all 8 common words stay lowercase common words
        //    and never hijack into a >= 90%-capitalised proper noun.
        for (common, _) in pairs {
            let (field, plane, _) = try makeSwipePlane(context: "we need", autocapitalization: .sentences, model: model)
            plane.engine.refreshAutoCapitalization()
            swipeWord(common, on: plane, id: 50, startTime: 2.0)
            let result = field.text.split(separator: " ").last.map(String.init) ?? ""
            XCTAssertEqual(result, result.lowercased(), "gliding '\(common)' unexpectedly capitalised to '\(result)'")
            let resultShare = names.value(of: result.lowercased()) ?? 0
            XCTAssertLessThan(resultShare, TypingDecoder.strongProperNounShare, "gliding '\(common)' hijacked to proper noun '\(result)'")
            if common == "lots" {
                XCTAssertTrue(["lots", "loss"].contains(result), "gliding 'lots' produced unexpected '\(result)'")
            } else {
                XCTAssertEqual(result, common, "gliding '\(common)' mid-sentence produced '\(result)'")
            }
        }

        // 3. Lowercase tap typos of all 8 common words resolve to the common word (or stay literal
        //    on harder dead-center cross-row slips) and never hijack into >= 90%-capitalised proper nouns.
        let keys = try XCTUnwrap(TypingDecoder.Keys(layout: KeyboardLayout(width: 402)))
        let typoCases: [(context: String, typed: String, expectedCommon: String)] = [
            ("we have", "lpts", "lots"),
            ("right on", "tjme", "time"),
            ("go right", "bsck", "back"),
            ("the best", "psrt", "part"),
            ("let us", "plsy", "play"),
            ("hard at", "wkrk", "work"),
            ("all day", "lpng", "long"),
            ("go back", "hpme", "home"),
        ]
        for (context, typed, expectedCommon) in typoCases {
            let (target, engine, _) = try makeEngine(
                context: context + " ",
                autocapitalization: .sentences,
                model: model,
                step: 0.1
            )
            try tapCentered(typed + " ", on: engine)
            let committed = target.text.trimmingCharacters(in: .whitespaces).split(separator: " ").last.map(String.init) ?? ""
            let share = names.value(of: committed.lowercased()) ?? 0
            XCTAssertFalse(
                committed.first?.isUppercase == true && share >= TypingDecoder.strongProperNounShare,
                "lowercase typo '\(typed)' after '\(context)' hijacked into proper noun '\(committed)' (share \(share))"
            )
            XCTAssertEqual(committed, expectedCommon, "lowercase typo '\(typed)' expected '\(expectedCommon)', got '\(committed)'")
        }
        for (context, typed) in [("we have", "lkts"), ("all day", "lkng"), ("go back", "hkme")] {
            let (target, engine, _) = try makeEngine(
                context: context + " ",
                autocapitalization: .sentences,
                model: model,
                step: 0.1
            )
            try tapCentered(typed + " ", on: engine)
            let committed = target.text.trimmingCharacters(in: .whitespaces).split(separator: " ").last.map(String.init) ?? ""
            let share = names.value(of: committed.lowercased()) ?? 0
            XCTAssertFalse(
                committed.first?.isUppercase == true && share >= TypingDecoder.strongProperNounShare,
                "cross-row typo '\(typed)' hijacked into proper noun '\(committed)' (share \(share))"
            )
        }

        // 4. Ambiguous lowercase 'lakts' (nudged toward 'r') stays literal, while intentional proper nouns
        //    (exact 'lakers', capitalised 'Lakts', and unambiguous 'mray') still capitalise/correct.
        let l = try XCTUnwrap(keys.centres["l"])
        let a = try XCTUnwrap(keys.centres["a"])
        let k = try XCTUnwrap(keys.centres["k"])
        let t = try XCTUnwrap(keys.centres["t"])
        let r = try XCTUnwrap(keys.centres["r"])
        let s = try XCTUnwrap(keys.centres["s"])
        let nudgedLakts = [l, a, k, CGPoint(x: t.x + 0.30 * (r.x - t.x), y: t.y), s]

        let ac = AutocorrectEngine(checker: SystemTextChecker(), learnedWords: LearnedWordsStore(defaults: defaults))
        ac.contextModel = model
        ac.decoder = TypingDecoder(model: model)
        ac.decoderKeys = keys
        ac.decoderBaselineKeys = keys
        ac.decoderTaps = nudgedLakts
        XCTAssertNil(
            ac.replacementOnSpace(beforeInput: "we have lakts", field: .text, autocorrectionType: .default),
            "lowercase 'lakts' must not hijack into 'Lakers'"
        )
        XCTAssertEqual(
            ac.replacementOnSpace(beforeInput: "we have Lakts", field: .text, autocorrectionType: .default)?.replacement,
            "Lakers",
            "capitalised 'Lakts' must still correct to 'Lakers'"
        )
        ac.decoderTaps = try "lakers".map { try XCTUnwrap(keys.centres[$0]) }
        XCTAssertEqual(
            ac.replacementOnSpace(beforeInput: "the lakers", field: .text, autocorrectionType: .default)?.replacement,
            "Lakers",
            "exact 'lakers' must still capitalise to 'Lakers'"
        )
        ac.decoderTaps = try "mray".map { try XCTUnwrap(keys.centres[$0]) }
        XCTAssertEqual(
            ac.replacementOnSpace(beforeInput: "ask mray", field: .text, autocorrectionType: .default)?.replacement,
            "Mary",
            "unambiguous proper-noun typo 'mray' must still correct to 'Mary'"
        )
    }

    // MARK: - Check 4: Conversational & multi-slip strip near-miss coverage

    func testConversationalAndMultiSlipNearMissesSurfaceInSuggestionStrip() async throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        let cases: [(typed: String, expectedInStrip: String)] = [
            ("suxjss", "sucks"),
            ("tversikn", "version"),
            ("defjnjtely", "definitely"),
        ]

        for execution in [SuggestionWorker.Execution.immediate, .background] {
            for (typed, expectedInStrip) in cases {
                // 1. Near-miss appears in strip slots 1..2 and does not auto-replace on space.
                let (target, engine, _) = try makeEngine(execution: execution, model: model, step: 0.1)
                try tapCentered(typed, on: engine)
                if execution == .background {
                    await drainStrip(on: engine)
                }
                let match = engine.suggestions.dropFirst().first {
                    $0.replacement.lowercased() == expectedInStrip
                }
                XCTAssertNotNil(
                    match,
                    "[\(execution)] '\(typed)' should surface '\(expectedInStrip)' in strip tail: \(engine.suggestions.map(\.displayText))"
                )
                try tapCentered(" ", on: engine)
                XCTAssertEqual(
                    target.text, typed + " ",
                    "[\(execution)] strip-only near-miss '\(typed)' must stay literal on space"
                )

                // 2. Tapping the surfaced near-miss pill commits the intended word cleanly.
                let (tapTarget, tapEngine, _) = try makeEngine(execution: execution, model: model, step: 0.1)
                try tapCentered(typed, on: tapEngine)
                if execution == .background {
                    await drainStrip(on: tapEngine)
                }
                let pill = try XCTUnwrap(
                    tapEngine.suggestions.dropFirst().first { $0.replacement.lowercased() == expectedInStrip }
                )
                tapEngine.acceptSuggestion(pill)
                XCTAssertEqual(
                    tapTarget.text.lowercased(), expectedInStrip + " ",
                    "[\(execution)] tapping near-miss pill for '\(typed)' should commit '\(expectedInStrip) '"
                )
            }
        }
    }

    func testPadClearanceIsTheShortcutBarsRoomOnlyOnIOS26() {
        defer { KeyboardLanguage.systemMajorVersion = 27 }
        let cases: [(KeyboardPadPlacement, KeyboardOrientation, CGFloat)] = [
            (.docked(.mini), .portrait, 744),
            (.docked(.medium), .portrait, 834),
            (.docked(.medium), .landscape, 1210),
            (.docked(.large), .landscape, 1376),
        ]
        for (pad, orientation, width) in cases {
            let label = "\(pad) \(orientation)"
            KeyboardLanguage.systemMajorVersion = 26
            let ios26 = KeyboardLayout(width: width, orientation: orientation, showsGlobe: true, showsEmoji: true, pad: pad)
            KeyboardLanguage.systemMajorVersion = 27
            let ios27 = KeyboardLayout(width: width, orientation: orientation, showsGlobe: true, showsEmoji: true, pad: pad)
            XCTAssertEqual(ios26.metrics.stripTop, KeyboardMetrics.padClearance, label)
            XCTAssertEqual(ios27.metrics.stripTop, 0, label)
            XCTAssertEqual(ios26.totalHeight - ios27.totalHeight, KeyboardMetrics.padClearance, accuracy: 0.001, label)
            // The strip is Apple's 44 pt bar either way.
            XCTAssertEqual(ios26.stripFrame.height, 44, label)
            XCTAssertEqual(ios27.stripFrame.height, 44, label)
            // Every key stays where it was, counted up from the keyboard's bottom, and the rows
            // sit as far above the screen's bottom as Apple's (iPadOS leaves 20 pt there).
            let screenTop26 = 1210 - 20 - ios26.totalHeight, screenTop27 = 1210 - 20 - ios27.totalHeight
            for kind in [KeyKind.character("q"), .character("a"), .character("z"), .space, .delete] {
                let a = ios26.key(kind)!.frame, b = ios27.key(kind)!.frame
                XCTAssertEqual(a.height, b.height, "\(label) \(kind)")
                XCTAssertEqual(a.width, b.width, "\(label) \(kind)")
                XCTAssertEqual(screenTop26 + a.minY, screenTop27 + b.minY, accuracy: 0.001, "\(label) \(kind)")
            }
            // The keys now start right under the strip, and the keyboard is 44 pt shorter.
            let stripAndGap = ios27.metrics.stripHeight + ios27.metrics.stripBottom
            XCTAssertEqual(ios27.keys.map(\.frame.minY).min() ?? -1, stripAndGap, accuracy: 0.001, label)
            XCTAssertEqual(ios26.keys.map(\.frame.minY).min() ?? -1, KeyboardMetrics.padClearance + stripAndGap, accuracy: 0.001, label)
        }
        // A floating iPad keyboard has no shortcut bar and never kept the room.
        KeyboardLanguage.systemMajorVersion = 27
        XCTAssertEqual(KeyboardLayout(width: 320, pad: .floating).metrics.stripTop, 0)
        // An iPhone is unchanged: no clearance either way.
        XCTAssertEqual(KeyboardLayout(width: 402).metrics.stripTop, 0)
    }

    func testLowITapTwoLetterWordsAndSameLengthCandidateReservation() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        func run(context: String, letters: String, fx: CGFloat, dy: CGFloat) throws -> String {
            let target = Field(text: context)
            target.autocapitalizationType = .sentences
            let ac = AutocorrectEngine(checker: SystemTextChecker(), learnedWords: LearnedWordsStore(defaults: nil))
            ac.contextModel = model
            ac.decoder = TypingDecoder(model: model)
            let engine = FullKeyboardEngine(suggestionExecution: .immediate, target: target, autocorrect: ac)
            engine.width = 402
            engine.letterOdds = model
            var now = 1_000.0
            engine.clock = { now }
            engine.configureForField()
            let jHit = try XCTUnwrap(engine.layout.key(.character("j"))).hitFrame
            let lowITap = CGPoint(x: jHit.minX + fx * jHit.width, y: jHit.minY + dy)
            func tap(_ point: CGPoint) {
                engine.touchBegan(id: 1, at: point)
                engine.touchEnded(id: 1, at: point)
                now += 0.1
            }
            for ch in letters {
                if ch == "j" {
                    tap(lowITap)
                } else {
                    let k = try XCTUnwrap(engine.layout.key(ch == " " ? .space : .character(String(ch))))
                    tap(CGPoint(x: k.frame.midX, y: k.frame.midY))
                }
            }
            return String(target.text.dropFirst(context.count)).trimmingCharacters(in: .whitespaces)
        }

        // Low i-taps across the measured band (12..26 pt above j's centre, plus fx=0.3 dy=18 where
        // r > 0.25 pitch and origin/dev produced Js/Jt): all eight scenarios resolve to i-words.
        let lowTaps: [(fx: CGFloat, dy: CGFloat)] = [
            (0.5, 6), (0.5, 10), (0.5, 14),
            (0.4, 6), (0.4, 10), (0.4, 14),
            (0.3, 6), (0.3, 10), (0.3, 14), (0.3, 18),
        ]
        for (fx, dy) in lowTaps {
            let label = "fx=\(fx) dy=\(dy)"
            XCTAssertEqual(try run(context: "that ", letters: "js ", fx: fx, dy: dy), "is", "that js \(label)")
            XCTAssertEqual(try run(context: "this ", letters: "js ", fx: fx, dy: dy), "is", "this js \(label)")
            XCTAssertEqual(try run(context: "coffee ", letters: "js ", fx: fx, dy: dy), "is", "coffee js \(label)")
            XCTAssertEqual(try run(context: "", letters: "js ", fx: fx, dy: dy), "Is", "sent Js \(label)")
            XCTAssertEqual(try run(context: "that ", letters: "jt ", fx: fx, dy: dy), "it", "that jt \(label)")
            XCTAssertEqual(try run(context: "that ", letters: "jn ", fx: fx, dy: dy), "in", "that jn \(label)")
            XCTAssertEqual(try run(context: "that ", letters: "jf ", fx: fx, dy: dy), "if", "that jf \(label)")
            XCTAssertEqual(try run(context: "that ", letters: "thjs ", fx: fx, dy: dy), "this", "that thjs \(label)")
        }

        // Near j's centre (r <= 0.25 pitch), bigram-backed taps still resolve via candidate reservation,
        // while unigram "coffee js" stays lowercase "js" (no stray capital "Js").
        for (fx, dy) in [(CGFloat(0.4), CGFloat(18)), (CGFloat(0.5), CGFloat(20))] {
            let label = "fx=\(fx) dy=\(dy)"
            XCTAssertEqual(try run(context: "that ", letters: "js ", fx: fx, dy: dy), "is", "that js \(label)")
            XCTAssertEqual(try run(context: "this ", letters: "js ", fx: fx, dy: dy), "is", "this js \(label)")
            XCTAssertEqual(try run(context: "that ", letters: "jt ", fx: fx, dy: dy), "it", "that jt \(label)")
            XCTAssertEqual(try run(context: "that ", letters: "jn ", fx: fx, dy: dy), "in", "that jn \(label)")
            XCTAssertEqual(try run(context: "that ", letters: "thjs ", fx: fx, dy: dy), "this", "that thjs \(label)")
            XCTAssertEqual(try run(context: "coffee ", letters: "js ", fx: fx, dy: dy), "js", "coffee js \(label)")
        }

        // Direct decoder check on the exact 402-pt i/j spec geometry (i keycap [283, 44, 33.5, 45],
        // j keycap [263.25, 100, 33.5, 45], hit frame [260.25, 94.5, 39.5, 56], pitch 39.5 x 56):
        // at (276.05, 112.5) (fx=0.4, dy=18), `i` costs 7.25 > deletionCost 7.0, yet `it` stays in readings.
        let decoder = TypingDecoder(model: model)
        var centres: [Character: CGPoint] = [:]
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        let rowY: [CGFloat] = [66.5, 122.5, 178.5]
        for (r, row) in rows.enumerated() {
            for (idx, ch) in row.enumerated() {
                centres[ch] = CGPoint(x: 201 + (CGFloat(idx) - CGFloat(row.count - 1) / 2) * 39.5, y: rowY[r])
            }
        }
        let specKeys = TypingDecoder.Keys(centres: centres, pitch: CGSize(width: 39.5, height: 56), bottomRowY: 178.5)
        let lowI = CGPoint(x: 260.25 + 0.4 * 39.5, y: 94.5 + 18)
        let tCenter = try XCTUnwrap(specKeys.centres["t"])
        let decision = try XCTUnwrap(decoder.decide(taps: [lowI, tCenter], typed: "jt", previous: "that", literalIsValid: false, keys: specKeys))
        XCTAssertEqual(decision.replacement, "it")
        XCTAssertTrue(decision.readings.contains { $0.text == "it" })
    }

    func testYourOwnApostropheFixesLeanItsTowardIts() throws {
        func typedWithContext(_ text: String, history: [TypingJournalCorrection] = []) throws -> String {
            let (field, engine, _) = try makeEngine(width: 393)
            let journal = TypingJournal(directory: nil, settings: TypingJournalSettings(defaults: defaults))
            for fix in history { journal.record(fix.kind, typed: fix.typed, final: fix.final) }
            engine.journal = journal
            try tapCentered(text, on: engine)
            return field.text
        }

        let fixes = (0..<20).map { TypingJournalCorrection(kind: .retyped, typed: "its", final: "it's", at: Double($0)) }
        let learned = TypingLearning.derive(from: fixes)
        XCTAssertEqual(learned.apostropheLeans["its"] ?? 0, log(21), accuracy: 0.001)
        let cases: [(String, String)] = [
            ("its fine ", "it's fine "),
            ("what its learned ", "what it's learned "),
            ("for its when ", "for it's when "),
            ("the dog wagged its tail ", "the dog wagged its tail "),
            ("winter is on its way ", "winter is on its way "),
        ]
        for (typed, expected) in cases {
            XCTAssertEqual(try typedWithContext(typed, history: fixes), expected, typed)
        }
        XCTAssertEqual(try typedWithContext("for its when "), "for its when ", "without your history the words around it decide alone")

        // An undo leans back without blocking "its" for good.
        let history = fixes + [TypingJournalCorrection(kind: .undone, typed: "it's", final: "its", at: 30)]
        let undone = TypingLearning.derive(from: history)
        XCTAssertFalse(undone.rejected.contains("its"))
        XCTAssertEqual(undone.apostropheLeans["its"] ?? 0, log(21.0 / 2), accuracy: 0.001)
        XCTAssertEqual(try typedWithContext("its fine ", history: history), "it's fine ")
        XCTAssertEqual(learned.apostropheLean(from: "it's", to: "its"), 0, "an it's autocorrect made isn't leaned twice")
        XCTAssertEqual(learned.apostropheLean(from: "its", to: "it's"), log(21), accuracy: 0.001)
    }

    func testTimedJitteredHairpinAndSlowGlideNeverTriggerFalseRepeats() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        var en = SwipeDecoder(model: model)
        var extra = SwipeDecoder.ExtraWords()
        extra.add(
            AutocorrectEngine.englishContractions, cost: { SwipeDecoder.costOfContraction($0) }, model: model, contractions: true
        )
        en.extraWords = extra
        let keys = try XCTUnwrap(TypingDecoder.Keys(layout: KeyboardLayout(width: 402, language: .english)))
        let pitch = SwipeDecoder.Vec(x: Double(keys.pitch.width), y: Double(keys.pitch.height))
        let pw = Double(keys.pitch.width)

        func jitteredTimed(_ word: String, hz: Double, speedPitchesPerSec: Double, hairpinArcPitch: Double, decelerateTail: Bool = false) -> ([CGPoint], [TimeInterval]) {
            var centres: [CGPoint] = []
            for ch in word where ch != "'" {
                if let c = keys.centres[ch], centres.last != c { centres.append(c) }
            }
            var waypoints: [(pt: CGPoint, slow: Bool)] = [(centres[0], false)]
            for i in 1..<(centres.count - 1) {
                let a = centres[i - 1], b = centres[i], c = centres[i + 1]
                let ux = Double(b.x - a.x), uy = Double(b.y - a.y)
                let wx = Double(c.x - b.x), wy = Double(c.y - b.y)
                let lu = max(1e-6, hypot(ux, uy)), lw = max(1e-6, hypot(wx, wy))
                let cosT = (ux * wx + uy * wy) / (lu * lw)
                if hairpinArcPitch > 0, cosT <= -0.75 {
                    let r = hairpinArcPitch * 0.5 * pw
                    let tx = ux / lu, ty = uy / lu
                    let nx = -ty, ny = tx
                    for s in 0...5 {
                        let phi = -Double.pi / 2 + Double.pi * Double(s) / 5.0
                        waypoints.append((CGPoint(
                            x: Double(b.x) + r * cos(phi) * tx + r * (sin(phi) + 1.0) * nx,
                            y: Double(b.y) + r * cos(phi) * ty + r * (sin(phi) + 1.0) * ny
                        ), true))
                    }
                } else {
                    waypoints.append((b, cosT <= cos(25.0 * .pi / 180.0)))
                }
            }
            waypoints.append((centres[centres.count - 1], false))

            let dt = 1.0 / hz
            var pts: [CGPoint] = [], times: [TimeInterval] = []
            var t = 0.0, sampleIdx = 0
            for seg in 1..<waypoints.count {
                let a = waypoints[seg - 1].pt, b = waypoints[seg].pt
                let scale = (waypoints[seg - 1].slow && waypoints[seg].slow) ? 0.45 : ((waypoints[seg - 1].slow || waypoints[seg].slow) ? 0.75 : 1.0)
                let dist = hypot(Double(b.x - a.x), Double(b.y - a.y))
                let steps = max(1, Int((max(dt, dist / (speedPitchesPerSec * pw * scale)) / dt).rounded()))
                for s in (seg == 1 ? 0 : 1)...steps {
                    let u = Double(s) / Double(steps)
                    // Deterministic ~0.7 pt 2D sensor jitter.
                    let phase = Double(sampleIdx) * 1.9
                    let jx = 0.7 * cos(phase)
                    let jy = 0.7 * sin(phase * 1.37)
                    pts.append(CGPoint(x: Double(a.x) + Double(b.x - a.x) * u + jx, y: Double(a.y) + Double(b.y - a.y) * u + jy))
                    times.append(t)
                    let isTail = decelerateTail && seg == waypoints.count - 1 && u > 0.75
                    t += isTail ? dt * 3.5 : dt
                    sampleIdx += 1
                }
            }
            return (pts, times)
        }

        // 120 Hz and 240 Hz timed hairpin strokes and slow glides with 0.7 pt jitter must neither
        // strip corners nor emit false double-letter loops or dwells.
        let cases: [(word: String, prev: String?, startsSentence: Bool)] = [
            ("typing", "but", false),
            ("updated", nil, true),
            ("stock", nil, false),
            ("word", "the", false),
            ("example", nil, false),
            ("keyboard", "stock", false),
        ]
        for hz in [120.0, 240.0] {
            for item in cases {
                let (pts, times) = jitteredTimed(item.word, hz: hz, speedPitchesPerSec: 8.5, hairpinArcPitch: 0.22)
                let gesture = try XCTUnwrap(SwipeDecoder.Gesture(pts, times: times, pitch: pitch, parameters: en.parameters))
                XCTAssertTrue(gesture.repeats.isEmpty, "\(item.word) @ \(Int(hz))Hz spawned false repeats: \(gesture.repeats)")
                let top = en.decode(pts, times: times, keys: keys, previous: item.prev, startsSentence: item.startsSentence).first?.text
                XCTAssertEqual(top, item.word, "\(item.word) @ \(Int(hz))Hz")
            }
            // Slow glide with gradual deceleration before lift-off never doubles the ending or corner.
            for word in ["the", "to", "of", "son"] {
                let (pts, times) = jitteredTimed(word, hz: hz, speedPitchesPerSec: 4.5, hairpinArcPitch: 0.18, decelerateTail: true)
                let gesture = try XCTUnwrap(SwipeDecoder.Gesture(pts, times: times, pitch: pitch, parameters: en.parameters))
                XCTAssertTrue(gesture.repeats.isEmpty, "slow \(word) @ \(Int(hz))Hz spawned false repeats: \(gesture.repeats)")
                XCTAssertEqual(en.decode(pts, times: times, keys: keys).first?.text, word, "slow \(word) @ \(Int(hz))Hz")
            }
        }
    }

    func testTimedJitteredDeliberateLoopsRepeatDedupe() throws {
        let en = SwipeDecoder(model: try XCTUnwrap(TypingDecoderModel.bundled("en")))
        let keys = try XCTUnwrap(TypingDecoder.Keys(layout: KeyboardLayout(width: 390, language: .english)))
        let pitch = SwipeDecoder.Vec(x: Double(keys.pitch.width), y: Double(keys.pitch.height))
        let radius = keys.pitch.width * 0.28

        func timedLoop(_ word: String, repeating index: Int, ccw: Bool) -> ([CGPoint], [TimeInterval]) {
            var centres: [CGPoint] = []
            for ch in word {
                if let c = keys.centres[ch], centres.last != c { centres.append(c) }
            }
            let dt = 1.0 / 240.0
            let sign: CGFloat = ccw ? -1 : 1
            var pts = [centres[0]], times: [TimeInterval] = [0]
            var idx = 1
            for (segIdx, (a, b)) in zip(centres, centres.dropFirst()).enumerated() {
                let steps = max(1, Int((hypot(b.x - a.x, b.y - a.y) / 3.0).rounded(.up)))
                for s in 1...steps {
                    let u = CGFloat(s) / CGFloat(steps)
                    let jx = CGFloat(0.6 * cos(Double(idx) * 1.7))
                    let jy = CGFloat(0.6 * sin(Double(idx) * 2.1))
                    pts.append(CGPoint(x: a.x + (b.x - a.x) * u + jx, y: a.y + (b.y - a.y) * u + jy))
                    times.append(times[times.count - 1] + dt)
                    idx += 1
                }
                if segIdx + 1 == index {
                    for s in 1...28 {
                        let theta = sign * (2 * .pi * CGFloat(s)) / 28
                        let jx = CGFloat(0.6 * cos(Double(idx) * 1.7))
                        let jy = CGFloat(0.6 * sin(Double(idx) * 2.1))
                        pts.append(CGPoint(x: b.x + radius * (cos(theta) - 1) + jx, y: b.y + radius * sin(theta) + jy))
                        times.append(times[times.count - 1] + dt)
                        idx += 1
                    }
                }
            }
            return (pts, times)
        }

        // Deliberate 240 Hz jittered micro-loops (both CW and CCW) still decode doubled words.
        for (base, repIdx, expected) in [("to", 1, "too"), ("pol", 1, "pool"), ("ad", 1, "add"), ("of", 1, "off")] {
            for ccw in [false, true] {
                let (pts, times) = timedLoop(base, repeating: repIdx, ccw: ccw)
                let gesture = try XCTUnwrap(SwipeDecoder.Gesture(pts, times: times, pitch: pitch, parameters: en.parameters))
                XCTAssertEqual(gesture.repeats.filter(\.isLoop).count, 1, "\(expected) ccw=\(ccw)")
                XCTAssertEqual(en.decode(pts, times: times, keys: keys).first?.text, expected, "\(expected) ccw=\(ccw)")
            }
        }

        // Setting loopMaxExtent <= 0 disables loop extraction cleanly without modifying raw points.
        let (tooPts, tooTimes) = timedLoop("to", repeating: 1, ccw: false)
        var disabled = en.parameters
        disabled.loopMaxExtent = 0
        let disabledGesture = try XCTUnwrap(SwipeDecoder.Gesture(tooPts, times: tooTimes, pitch: pitch, parameters: disabled))
        XCTAssertTrue(disabledGesture.repeats.filter(\.isLoop).isEmpty)

        // Multiple RepeatSites near the same repeated-letter vertex never stack above one bonus.
        let verts = [SwipeDecoder.Vec(x: 0, y: 0), SwipeDecoder.Vec(x: 1, y: 0)]
        let sites = [
            SwipeDecoder.RepeatSite(point: SwipeDecoder.Vec(x: 1, y: 0), strength: 0.6, isLoop: true),
            SwipeDecoder.RepeatSite(point: SwipeDecoder.Vec(x: 1, y: 0), strength: 1.0, isLoop: true),
            SwipeDecoder.RepeatSite(point: SwipeDecoder.Vec(x: 1.05, y: 0), strength: 0.9, isLoop: false),
        ]
        let credit = verts.withUnsafeBufferPointer { buf in
            SwipeDecoder.repeatScore(buf.baseAddress!, count: buf.count, mask: 1 << 1, repeats: sites, bonus: 6.5)
        }
        XCTAssertEqual(credit, 6.5, accuracy: 1e-9)
    }
}
