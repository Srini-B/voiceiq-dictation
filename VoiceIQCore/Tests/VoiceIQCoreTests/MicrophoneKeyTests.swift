#if os(macOS)
import CoreGraphics
import XCTest
@testable import VoiceIQCore

final class MicrophoneKeyTests: XCTestCase {
    func testMicPressOwnsRepeatsAndReleaseButNotF5OrChords() throws {
        let engine = EventTapEngine()
        var intents: [HotkeyIntent] = []
        engine.onIntent = { intents.append($0) }
        func consumed(_ code: CGKeyCode, down: Bool = true, flags: CGEventFlags = .maskSecondaryFn,
                      repeating: Bool = false) throws -> Bool {
            let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down))
            event.flags = flags
            event.setIntegerValueField(.keyboardEventAutorepeat, value: repeating ? 1 : 0)
            return engine.handle(type: down ? .keyDown : .keyUp, event: event) == nil
        }
        XCTAssertFalse(try consumed(176))
        engine.setTrigger(.combo(HotkeyKey.microphone))
        XCTAssertFalse(try consumed(96))
        XCTAssertFalse(try consumed(176, flags: [.maskCommand, .maskSecondaryFn]))
        XCTAssertFalse(try consumed(176, down: false))
        XCTAssertTrue(try consumed(176))
        XCTAssertTrue(try consumed(176, repeating: true))
        XCTAssertTrue(try consumed(176, down: false, flags: []))
        XCTAssertEqual(intents, [.begin, .lockIn])
        XCTAssertTrue(try consumed(176))
        engine.setTrigger(.default)
        XCTAssertTrue(try consumed(176, down: false))
        XCTAssertEqual(intents, [.begin, .lockIn, .finalize])
    }
}
#endif
