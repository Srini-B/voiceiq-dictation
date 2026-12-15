#if os(macOS)
import ApplicationServices
import XCTest
@testable import VoiceIQCore

final class FixTypedTextTests: XCTestCase {
    @MainActor func testRefusesWebFieldsAndIncompleteAncestry() {
        for role in ["AXTextField", "AXTextArea"] {
            XCTAssertFalse(FieldDraft.canFixTypedText(role: role, subrole: nil, secureInput: false, webArea: true))
            XCTAssertFalse(FieldDraft.canFixTypedText(role: role, subrole: nil, secureInput: false, webArea: nil))
            XCTAssertTrue(FieldDraft.canFixTypedText(role: role, subrole: nil, secureInput: false, webArea: false))
        }
        let field = PasteCheck.Reading(value: "A\n\nB", caret: 4, selectionLength: 0)
        XCTAssertEqual(FieldDraft.typedInput(field)?.cleanedTranscript, "A\n\nB")
    }

    @MainActor func testWholeFieldLimitCountsUTF16EvenWithPartialSelection() {
        let text = String(repeating: "📝", count: 10_000)
        var field = PasteCheck.Reading(value: text, caret: 0, selectionLength: 2)
        XCTAssertEqual(FieldDraft.typedInput(field)?.cleanedTranscript, text)
        field.value += "a"
        XCTAssertNil(FieldDraft.typedInput(field))
    }

    @MainActor func testOverlayOrMissingSystemFocusBlocksReplacement() {
        let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        let overlay = AXUIElementCreateSystemWide()
        XCTAssertTrue(FieldDraft.sameFocus(app, app: app, system: app))
        XCTAssertFalse(FieldDraft.sameFocus(app, app: app, system: overlay))
        XCTAssertFalse(FieldDraft.sameFocus(app, app: overlay, system: app))
        XCTAssertFalse(FieldDraft.sameFocus(app, app: app, system: nil))
    }

    func testShortcutConflictsIncludeBareModifierAndStoredDuplicates() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let key = KeyShortcut(keyCode: 3, modifiers: [.option, .shift])
        XCTAssertTrue(store.conflicts(key, for: .fixTypedText, dictation: .modifier(.leftOption)))
        XCTAssertTrue(store.conflicts(key, for: .fixTypedText, dictation: .combo(key)))
        XCTAssertFalse(store.conflicts(key, for: .fixTypedText, dictation: .modifier(.rightCommand)))
        for reserved in [HotkeyKey.microphone, KeyShortcut(keyCode: 58, modifiers: [.option]),
                         KeyShortcut(keyCode: 176, modifiers: [.command]), KeyShortcut(keyCode: 3, modifiers: [])] {
            XCTAssertTrue(store.conflicts(reserved, for: .fixTypedText, dictation: .default))
        }
        let paste = try XCTUnwrap(ShortcutStore.defaultShortcut(for: .pasteLastTranscript))
        store.set(paste, for: .meetingToggle)
        XCTAssertTrue(store.conflicts(paste, for: .pasteLastTranscript, dictation: .default))
        XCTAssertTrue(store.conflicts(paste, for: .fixTypedText, dictation: .default))
        store.reset(.meetingToggle)
        XCTAssertFalse(store.conflicts(paste, for: .pasteLastTranscript, dictation: .default))
    }

    @MainActor func testWaitsForBothRangeAndSelectedText() async {
        let original = PasteCheck.Reading(value: "draft", caret: 3, selectionLength: 0)
        let selected = PasteCheck.Reading(value: "draft", caret: 0, selectionLength: 5)
        var readings = [original, selected, selected].makeIterator()
        var confirmations = [false, true].makeIterator()
        let ready = await FieldDraft.waitForSelection(0, 5, holding: "draft", read: { readings.next() },
                                                      confirmed: { confirmations.next() == true })
        XCTAssertTrue(ready)
        let unconfirmed = await FieldDraft.waitForSelection(0, 5, holding: "draft", read: { selected }, confirmed: { false })
        XCTAssertFalse(unconfirmed)
        let invalid: [PasteCheck.Reading?] = [nil, PasteCheck.Reading(value: "other", caret: 0, selectionLength: 5)]
        for stale in invalid {
            var changed = [stale, selected].makeIterator()
            let accepted = await FieldDraft.waitForSelection(0, 5, holding: "draft", read: { changed.next() ?? nil })
            XCTAssertFalse(accepted)
        }
    }

    @MainActor func testOnlyPlainTextFieldsQualify() {
        XCTAssertFalse(FieldDraft.canFixTypedText(role: "AXTextField", subrole: "AXSecureTextField", secureInput: false, webArea: false))
        XCTAssertFalse(FieldDraft.canFixTypedText(role: "AXSecureTextField", subrole: nil, secureInput: false, webArea: false))
        XCTAssertFalse(FieldDraft.canFixTypedText(role: "AXTextField", subrole: nil, secureInput: true, webArea: false))
        XCTAssertFalse(FieldDraft.canFixTypedText(role: nil, subrole: nil, secureInput: false, webArea: false))
    }

    func testBindingUsesDictationKeyInShortcutSuite() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let key = KeyShortcut(keyCode: 3, modifiers: [.control, .option])
        defaults.set(HotkeyKey.leftOption.rawValue, forKey: "hotkeyKey")
        store.set(key, for: .fixTypedText)
        XCTAssertNil(store.shortcut(for: .fixTypedText))
        defaults.set(try JSONEncoder().encode(DictationTrigger.modifier(.fn)), forKey: "dictationTrigger")
        store.set(key, for: .fixTypedText)
        XCTAssertEqual(store.shortcut(for: .fixTypedText), key)
    }

    func testInvalidShortcutAndDuplicateHaveDistinctMessages() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        let copy = KeyShortcut(keyCode: 8, modifiers: [.command])
        XCTAssertEqual(store.rejectionMessage(copy, for: .fixTypedText), "Choose a letter with at least two of ⌃⌥⇧")
        let key = KeyShortcut(keyCode: 3, modifiers: [.control, .option])
        XCTAssertNil(store.rejectionMessage(key, for: .fixTypedText))
        store.set(key, for: .meetingToggle)
        XCTAssertEqual(store.rejectionMessage(key, for: .fixTypedText), "In use. Try again…")
    }

    func testResetUnbindsShortcut() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        XCTAssertNil(store.shortcut(for: .fixTypedText))
        let key = KeyShortcut(keyCode: 3, modifiers: [.control, .option])
        store.set(key, for: .fixTypedText)
        XCTAssertEqual(store.shortcut(for: .fixTypedText), key)
        XCTAssertEqual(store.boundAction(for: key), .fixTypedText)
        // Copy, paste, cut, undo, select all, quit, close, switch apps, Spotlight and Save.
        for code: UInt16 in [8, 9, 7, 6, 0, 12, 13, 48, 49, 1] {
            let reserved = KeyShortcut(keyCode: code, modifiers: [.command])
            XCTAssertTrue(store.conflicts(reserved, for: .fixTypedText, dictation: .default))
            store.set(reserved, for: .fixTypedText)
            XCTAssertEqual(store.shortcut(for: .fixTypedText), key)
        }
        store.reset(.fixTypedText)
        XCTAssertNil(store.shortcut(for: .fixTypedText))
        XCTAssertNil(store.boundAction(for: key))
        store.set(KeyShortcut(keyCode: 6, modifiers: [.command, .shift]), for: .fixTypedText)
        XCTAssertNil(store.shortcut(for: .fixTypedText))
    }
}
#endif
