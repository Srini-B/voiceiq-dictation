#if os(macOS)
import XCTest
@testable import VoiceIQCore

final class FixTypedTextTests: XCTestCase {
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
