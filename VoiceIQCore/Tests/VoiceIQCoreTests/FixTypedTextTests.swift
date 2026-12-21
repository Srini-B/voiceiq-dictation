#if os(macOS)
import ApplicationServices
import XCTest
@testable import VoiceIQCore

final class FixTypedTextTests: XCTestCase {
    @MainActor func testCorrectionsKeepParagraphsOrLeaveTheFieldAlone() {
        let unchanged = "Alpha.\r\n\r\nBeta.\r\n"
        XCTAssertEqual(FieldDraft.keepingTypedLines(unchanged, written: "Alpha.\nBeta."), unchanged)
        XCTAssertEqual(FieldDraft.keepingTypedLines("alpha\r\n\r\nbeta\r\n", written: "Alpha.\nBeta."), "Alpha.\n\nBeta.\n")
        XCTAssertNil(FieldDraft.keepingTypedLines("alpha\r\nbeta", written: "Alpha. Beta."))
        let original = "alpha\n\n📝 beta\n\n\n\ngamma\n"
        XCTAssertEqual(FieldDraft.keepingTypedLines("alpha\n\nbeta", written: "Alpha.\r\nBeta."), "Alpha.\n\nBeta.")
        XCTAssertEqual(FieldDraft.keepingTypedLines(original, written: "Alpha.\n📝 Beta.\nGamma."),
                       "Alpha.\n\n📝 Beta.\n\n\n\nGamma.\n")
        XCTAssertNil(FieldDraft.keepingTypedLines(original, written: "Alpha. 📝 Beta.\nGamma."))
        XCTAssertNil(FieldDraft.keepingTypedLines(original, written: "Alpha.\n📝 Beta.\nGamma.\nExtra."))
    }

    @MainActor func testBrowserSelectionIndexesBlocksDifferentlyFromTheValue() {
        for selected in ["AlphaBeta", "Alpha\nBeta", "Alpha\n\nBeta", "Alpha\n\n\nBeta"] {
            let full = FieldDraft.selectionText(for: "Alpha\nBeta") { length in
                length <= selected.utf16.count ? String(selected.prefix(length)) : nil
            }
            XCTAssertEqual(full, selected)
        }
        XCTAssertNil(FieldDraft.selectionText(for: "Alpha\nBeta") { String("AlphaZeta".prefix($0)) })
    }

    @MainActor func testBrowserSelectionCanEndWithAnEmojiAfterBlankLines() {
        let selected = "a\n\n\n📝"
        let full = FieldDraft.selectionText(for: "a\n📝") { length in
            guard length <= selected.utf16.count, length != 5 else { return nil }
            return String(decoding: selected.utf16.prefix(length), as: UTF16.self)
        }
        XCTAssertEqual(full, selected)
    }

    @MainActor func testAcceptsWebTextButRefusesSecureFieldsAndIncompleteAncestry() {
        for role in ["AXTextField", "AXTextArea"] {
            XCTAssertTrue(FieldDraft.canFixTypedText(role: role, subrole: nil, secureInput: false, webArea: true))
            XCTAssertFalse(FieldDraft.canFixTypedText(role: role, subrole: "AXSecureTextField", secureInput: false, webArea: true))
            XCTAssertFalse(FieldDraft.canFixTypedText(role: role, subrole: nil, secureInput: true, webArea: true))
            XCTAssertFalse(FieldDraft.canFixTypedText(role: role, subrole: nil, secureInput: false, webArea: nil))
            XCTAssertTrue(FieldDraft.canFixTypedText(role: role, subrole: nil, secureInput: false, webArea: false))
        }
        let copied = "a\n\n📝b"
        XCTAssertEqual(FieldDraft.typedInput(copied, mayPost: true)?.cleanedTranscript, copied)
        XCTAssertNil(FieldDraft.typedInput(copied, mayPost: false))
    }

    @MainActor func testWholeFieldLimitCountsUTF16() {
        let text = String(repeating: "📝", count: 10_000)
        XCTAssertEqual(FieldDraft.typedInput(text, mayPost: true)?.cleanedTranscript, text)
        XCTAssertNil(FieldDraft.typedInput(text + "a", mayPost: true))
    }

    func testShortcutUsesLettersOnTheCurrentLayout() {
        let store = ShortcutStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let azertyM = KeyShortcut(keyCode: 41, modifiers: [.control, .option])
        let dvorakV = KeyShortcut(keyCode: 47, modifiers: [.control, .option])
        let dvorakComma = KeyShortcut(keyCode: 13, modifiers: [.control, .option])
        XCTAssertNil(store.rejectionMessage(azertyM, for: .fixTypedText) { $0 == 41 ? "m" : nil })
        XCTAssertNil(store.rejectionMessage(dvorakV, for: .fixTypedText) { $0 == 47 ? "v" : nil })
        XCTAssertNotNil(store.rejectionMessage(dvorakComma, for: .fixTypedText) { _ in "," })
        XCTAssertNotNil(store.rejectionMessage(dvorakComma, for: .fixTypedText) { _ in nil })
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
        for trigger in [DictationTrigger.modifier(.leftOption), .combo(key)] {
            defaults.set(try JSONEncoder().encode([DictationTrigger.modifier(.rightCommand), trigger]), forKey: "dictationTrigger")
            XCTAssertNotNil(store.set(key, for: .fixTypedText))
            XCTAssertNil(store.shortcut(for: .fixTypedText))
        }
        defaults.removeObject(forKey: "dictationTrigger")
        XCTAssertNil(store.set(key, for: .fixTypedText))
        for reserved in [HotkeyKey.microphone, KeyShortcut(keyCode: 58, modifiers: [.option]),
                         KeyShortcut(keyCode: 176, modifiers: [.command]), KeyShortcut(keyCode: 3, modifiers: [])] {
            XCTAssertNotNil(store.set(reserved, for: .fixTypedText))
        }
        let paste = try XCTUnwrap(ShortcutStore.defaultShortcut(for: .pasteLastTranscript))
        XCTAssertNotNil(store.set(paste, for: .meetingToggle))
        XCTAssertNotNil(store.set(key, for: .meetingToggle))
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
        XCTAssertEqual(store.rejectionMessage(key, for: .fixTypedText), "\(key.displayString) is already used by Meeting recording.")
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
            XCTAssertNotNil(store.set(reserved, for: .fixTypedText))
            XCTAssertEqual(store.shortcut(for: .fixTypedText), key)
        }
        store.set(nil, for: .fixTypedText)
        XCTAssertNil(store.shortcut(for: .fixTypedText))
        XCTAssertNil(store.boundAction(for: key))
        store.set(KeyShortcut(keyCode: 6, modifiers: [.command, .shift]), for: .fixTypedText)
        XCTAssertNil(store.shortcut(for: .fixTypedText))
    }
}
#endif
