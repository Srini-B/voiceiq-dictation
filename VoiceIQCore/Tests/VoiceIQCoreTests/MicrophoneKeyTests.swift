#if os(macOS)
import CoreGraphics
import XCTest
@testable import VoiceIQCore

final class MicrophoneKeyTests: XCTestCase {
    private let engine = EventTapEngine()

    private func consumed(_ code: CGKeyCode = 176, down: Bool = true, flags: CGEventFlags = .maskSecondaryFn,
                          repeating: Bool = false) throws -> Bool {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down))
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: repeating ? 1 : 0)
        return engine.handle(type: down ? .keyDown : .keyUp, event: event) == nil
    }

    func testMicPressOwnsRepeatsAndReleaseButNotF5OrChords() throws {
        var intents: [HotkeyIntent] = []
        engine.onIntent = { intents.append($0) }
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

    func testRebindingWhileHeldKeepsBothReleases() throws {
        engine.setTrigger(.combo(HotkeyKey.microphone))
        XCTAssertTrue(try consumed())
        engine.setTrigger(.combo(KeyShortcut(keyCode: 105, modifiers: [])))
        XCTAssertTrue(try consumed(105))
        XCTAssertTrue(try consumed(repeating: true))
        XCTAssertTrue(try consumed(down: false))
        XCTAssertTrue(try consumed(105, down: false))
    }

    func testStopAndDisableDiscardStalePresses() throws {
        engine.setTrigger(.combo(HotkeyKey.microphone))
        let event = try XCTUnwrap(CGEvent(source: nil))
        for reason in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            XCTAssertTrue(try consumed())
            _ = engine.handle(type: reason, event: event)
            XCTAssertFalse(try consumed(repeating: true))
            XCTAssertFalse(try consumed(down: false))
        }
        XCTAssertTrue(try consumed())
        engine.stop()
        XCTAssertFalse(try consumed(repeating: true))
        XCTAssertFalse(try consumed(down: false))
    }

    func testRevivalDrainsOnlyPhysicalPressesWithoutToggling() throws {
        var intents: [HotkeyIntent] = []
        engine.onIntent = { intents.append($0) }
        engine.setTrigger(.combo(HotkeyKey.microphone))
        XCTAssertTrue(try consumed())
        engine.resyncKeys { $0 == 176 }
        XCTAssertTrue(try consumed(repeating: true))
        XCTAssertTrue(try consumed(down: false))
        XCTAssertEqual(intents, [.begin, .lockIn])
        XCTAssertTrue(try consumed())
        engine.resyncKeys { _ in false }
        XCTAssertFalse(try consumed(down: false))
        XCTAssertEqual(intents, [.begin, .lockIn, .finalize])
    }

    func testSettingsTakesThePressAndReleaseWithoutDictating() throws {
        let id = UUID()
        ShortcutCapture.begin(owner: id)
        defer { ShortcutCapture.end(owner: id) }
        engine.setTrigger(.combo(HotkeyKey.microphone))
        engine.onIntent = { _ in XCTFail("Settings must not dictate") }
        let captured = expectation(forNotification: .voiceIQMicrophoneKeyCaptured, object: nil) { $0.object as? UUID == id }
        XCTAssertTrue(try consumed())
        wait(for: [captured], timeout: 2)
        ShortcutCapture.end(owner: id)
        XCTAssertTrue(try consumed(repeating: true))
        XCTAssertTrue(try consumed(down: false))
        XCTAssertFalse(try consumed(down: false))
    }

    func testMicShortcutConflict() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        XCTAssertNil(store.boundAction(for: HotkeyKey.microphone))
        store.set(HotkeyKey.microphone, for: .meetingToggle)
        XCTAssertEqual(store.boundAction(for: HotkeyKey.microphone), .meetingToggle)
    }

    func testMalformedRepeatPasses() throws {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        event.setIntegerValueField(.keyboardEventKeycode, value: 65536)
        XCTAssertNotNil(engine.handle(type: .keyDown, event: event))
    }
}
#endif
