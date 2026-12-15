#if os(macOS)
import XCTest
@testable import VoiceIQCore

final class FixTypedTextTests: XCTestCase {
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
        XCTAssertTrue(FieldDraft.canFixTypedText(role: "AXTextArea", subrole: nil, secureInput: false))
        XCTAssertFalse(FieldDraft.canFixTypedText(role: "AXTextField", subrole: "AXSecureTextField", secureInput: false))
        XCTAssertFalse(FieldDraft.canFixTypedText(role: "AXSecureTextField", subrole: nil, secureInput: false))
        XCTAssertFalse(FieldDraft.canFixTypedText(role: "AXTextField", subrole: nil, secureInput: true))
        XCTAssertFalse(FieldDraft.canFixTypedText(role: nil, subrole: nil, secureInput: false))
    }

    func testResetUnbindsShortcut() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        XCTAssertNil(store.shortcut(for: .fixTypedText))
        let key = KeyShortcut(keyCode: 3, modifiers: [.command, .option])
        store.set(key, for: .fixTypedText)
        XCTAssertEqual(store.shortcut(for: .fixTypedText), key)
        XCTAssertEqual(store.boundAction(for: key), .fixTypedText)
        store.reset(.fixTypedText)
        XCTAssertNil(store.shortcut(for: .fixTypedText))
        XCTAssertNil(store.boundAction(for: key))
    }
}
#endif
