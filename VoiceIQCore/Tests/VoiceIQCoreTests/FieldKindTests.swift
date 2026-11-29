#if os(macOS)
import XCTest
import VoiceIQBridge
@testable import VoiceIQCore

final class FieldKindTests: XCTestCase {
    private let chrome = "com.google.Chrome"

    /// A browser's page arrives as host and path without a scheme
    /// (`BrowserPageURL.displayForm`), and a text area on a chat's page is
    /// a chat.
    func testAChatPageInABrowserIsAChat() throws {
        let slack = try XCTUnwrap(URL(string: "https://app.slack.com/client/T0?x=1"))
        let captured = BrowserPageURL.displayForm(of: slack)
        XCTAssertEqual(captured, "app.slack.com/client/T0")
        XCTAssertEqual(FieldKind.document.inApp(chrome, page: captured), .chat)
        XCTAssertEqual(FieldKind.document.inApp(chrome, page: "https://discord.com/channels/1/2"), .chat)
        XCTAssertEqual(FieldKind.document.inApp(chrome, page: "docs.google.com/document/d/abc/edit"), .document)
        XCTAssertEqual(FieldKind.document.inApp(chrome, page: nil), .document)
    }

    /// "://" in a page's path is not a scheme.
    func testAPathHoldingAnAddressKeepsItsHost() {
        XCTAssertEqual(FieldKind.document.inApp(chrome, page: "www.perplexity.ai/search/what-is-https://example.com"), .chat)
        XCTAssertEqual(FieldKind.document.inApp(chrome, page: "example.com/open/https://discord.com/channels/1"), .document)
    }
}
#endif
