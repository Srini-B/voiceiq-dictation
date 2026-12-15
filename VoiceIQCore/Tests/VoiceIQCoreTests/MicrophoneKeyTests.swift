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

    private func modifier(_ code: CGKeyCode, flags: UInt64) throws -> Bool {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: flags != 0))
        event.flags = CGEventFlags(rawValue: flags)
        return engine.handle(type: .flagsChanged, event: event) == nil
    }

    func testMicAndRightOptionShareOneSessionInEitherDirection() throws {
        var intents: [HotkeyIntent] = []
        var modifierStarts: [Bool] = []
        engine.onIntent = { intent, modifier in
            intents.append(intent)
            if intent == .begin { modifierStarts.append(modifier) }
        }
        engine.setTriggers([.combo(HotkeyKey.microphone), .modifier(.rightOption), .middleMouse])
        XCTAssertTrue(try consumed())
        XCTAssertTrue(try consumed(down: false))
        XCTAssertFalse(try modifier(58, flags: 0x80020))
        XCTAssertFalse(try modifier(58, flags: 0))
        for _ in 0..<2 {
            XCTAssertTrue(try modifier(61, flags: 0x80040))
            XCTAssertTrue(try modifier(61, flags: 0))
        }
        XCTAssertTrue(try consumed())
        XCTAssertTrue(try consumed(down: false))
        XCTAssertEqual(intents, [.begin, .lockIn, .finalize, .begin, .lockIn, .finalize])
        XCTAssertEqual(modifierStarts, [false, true])
    }

    func testModifierOverlapAndRemovalDrainBothReleases() throws {
        var intents: [HotkeyIntent] = []
        engine.onIntent = { intent, _ in intents.append(intent) }
        engine.setTriggers([.modifier(.leftOption), .modifier(.rightOption)])
        XCTAssertTrue(try modifier(58, flags: 0x80020))
        XCTAssertTrue(try modifier(61, flags: 0x80060))
        engine.setTriggers([.modifier(.rightOption)])
        XCTAssertTrue(try modifier(58, flags: 0x80040))
        XCTAssertTrue(try modifier(61, flags: 0))
        XCTAssertFalse(try modifier(58, flags: 0x80020))
        XCTAssertTrue(try modifier(61, flags: 0x80040))
        XCTAssertEqual(intents, [.begin, .lockIn, .finalize])
    }

    func testDictationConflictsIncludeModifierPrefixesAndEitherSide() {
        let right = DictationTrigger.modifier(.rightOption)
        let leftChord = DictationTrigger.combo(KeyShortcut(keyCode: 2, modifiers: [.option], side: .left))
        let either = DictationTrigger.combo(KeyShortcut(keyCode: 2, modifiers: [.option]))
        XCTAssertTrue(right.conflicts(with: right))
        XCTAssertTrue(right.conflicts(with: either))
        XCTAssertTrue(either.conflicts(with: right))
        XCTAssertTrue(either.conflicts(with: leftChord))
        XCTAssertTrue(DictationTrigger.middleMouse.conflicts(with: .middleMouse))
        XCTAssertFalse(right.conflicts(with: leftChord))
        XCTAssertFalse(right.conflicts(with: .combo(HotkeyKey.microphone)))
    }

    func testMicPressOwnsRepeatsAndReleaseButNotF5OrChords() throws {
        var intents: [HotkeyIntent] = []
        engine.onIntent = { intent, _ in intents.append(intent) }
        XCTAssertFalse(try consumed(176))
        engine.setTriggers([.combo(HotkeyKey.microphone)])
        XCTAssertFalse(try consumed(96))
        XCTAssertFalse(try consumed(176, flags: [.maskCommand, .maskSecondaryFn]))
        XCTAssertFalse(try consumed(176, down: false))
        XCTAssertTrue(try consumed(176))
        XCTAssertTrue(try consumed(176, repeating: true))
        XCTAssertTrue(try consumed(176, down: false, flags: []))
        XCTAssertEqual(intents, [.begin, .lockIn])
        XCTAssertTrue(try consumed(176))
        engine.setTriggers([.default])
        XCTAssertTrue(try consumed(176, down: false))
        XCTAssertEqual(intents, [.begin, .lockIn, .finalize])
    }

    func testRebindingWhileHeldKeepsBothReleases() throws {
        engine.setTriggers([.combo(HotkeyKey.microphone)])
        XCTAssertTrue(try consumed())
        engine.setTriggers([.combo(KeyShortcut(keyCode: 105, modifiers: []))])
        XCTAssertTrue(try consumed(105))
        XCTAssertTrue(try consumed(repeating: true))
        XCTAssertTrue(try consumed(down: false))
        XCTAssertTrue(try consumed(105, down: false))
    }

    func testStopAndDisableDiscardStalePresses() throws {
        engine.setTriggers([.combo(HotkeyKey.microphone)])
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
        engine.onIntent = { intent, _ in intents.append(intent) }
        engine.setTriggers([.combo(HotkeyKey.microphone)])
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
        engine.setTriggers([.combo(HotkeyKey.microphone), .modifier(.rightOption)])
        engine.onIntent = { _, _ in XCTFail("Settings must not dictate") }
        XCTAssertFalse(try modifier(61, flags: 0x80040))
        XCTAssertFalse(try modifier(61, flags: 0))
        let captured = expectation(forNotification: .voiceIQMicrophoneKeyCaptured, object: nil) { $0.object as? UUID == id }
        XCTAssertTrue(try consumed())
        wait(for: [captured], timeout: 2)
        ShortcutCapture.end(owner: id)
        XCTAssertTrue(try consumed(repeating: true))
        XCTAssertTrue(try consumed(down: false))
        XCTAssertFalse(try consumed(down: false))
    }

    func testMeetingCannotTakePasteShortcut() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let paste = KeyShortcut(keyCode: 9, modifiers: [.command, .shift])
        _ = store.set(paste, for: .meetingToggle)
        XCTAssertEqual(store.shortcut(for: .meetingToggle), KeyShortcut(keyCode: 46, modifiers: [.option]))
    }

    func testRecordingAndResetRespectOtherActionsOnEitherSide() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let left = KeyShortcut(keyCode: 46, modifiers: [.option], side: .left)
        let right = KeyShortcut(keyCode: 46, modifiers: [.option], side: .right)
        let alternate = KeyShortcut(keyCode: 105, modifiers: [])
        XCTAssertNil(store.set(alternate, for: .meetingToggle))
        XCTAssertNil(store.set(left, for: .pasteLastTranscript))
        XCTAssertNotNil(store.set(right, for: .meetingToggle))
        XCTAssertNotNil(store.set(nil, for: .meetingToggle))
        XCTAssertEqual(store.shortcut(for: .meetingToggle), alternate)
        XCTAssertNil(store.set(nil, for: .pasteLastTranscript))
        let triggers: [DictationTrigger] = [.default, .combo(right)]
        defaults.set(try JSONEncoder().encode(triggers), forKey: "dictationTrigger")
        XCTAssertNotNil(store.set(nil, for: .meetingToggle))
        XCTAssertEqual(store.shortcut(for: .meetingToggle), alternate)
        defaults.removeObject(forKey: "dictationTrigger")
        XCTAssertNil(store.set(nil, for: .meetingToggle))
        XCTAssertEqual(store.shortcut(for: .meetingToggle), ShortcutStore.defaultShortcut(for: .meetingToggle))
    }

    func testMicShortcutConflict() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        XCTAssertNil(store.boundAction(for: HotkeyKey.microphone))
        XCTAssertNil(store.set(HotkeyKey.microphone, for: .meetingToggle))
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
