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
        XCTAssertEqual(FieldKind.document.inApp(chrome, page: "HTTPS://Discord.com/channels/1/2"), .chat)
        XCTAssertEqual(FieldKind.document.inApp(chrome, page: "www.perplexity.ai/search/what-is-https://example.com"), .chat)
        XCTAssertEqual(FieldKind.document.inApp(chrome, page: "example.com/open/https://discord.com/channels/1"), .document)
    }

    /// A site that is a chat only under one path is a document elsewhere.
    func testAChatUnderAPathIsAChatOnlyThere() {
        func kind(_ page: String) -> FieldKind { FieldKind.document.inApp(chrome, page: page) }
        XCTAssertEqual(kind("www.facebook.com/messages/t/42"), .chat)
        XCTAssertEqual(kind("www.facebook.com/messages"), .chat)
        XCTAssertEqual(kind("www.facebook.com/messagesfeed"), .document)
        XCTAssertEqual(kind("www.linkedin.com/messaging/thread/2-abc"), .chat)
        XCTAssertEqual(kind("www.linkedin.com/feed"), .document)
        XCTAssertEqual(kind("mail.google.com/chat/u/0"), .chat)
        XCTAssertEqual(kind("mail.google.com/mail/u/0"), .document)
        XCTAssertEqual(kind("x.com/i/chat/42"), .chat)
        XCTAssertEqual(kind("x.com/compose/post"), .document)
        XCTAssertEqual(kind("www.instagram.com/direct/t/1"), .chat)
        XCTAssertEqual(kind("discord.com/channels/@me/123"), .chat)
        XCTAssertEqual(kind("support.discord.com/hc/en-us/requests/new"), .document)
        XCTAssertEqual(kind("app.slack.com/docs/T0/F0"), .document)
        XCTAssertEqual(kind("teams.cloud.microsoft/v2"), .chat)
        XCTAssertEqual(kind("ampcode.com/threads/T-1"), .chat)
    }

    func testMoreCodeEditorsAreCode() {
        for editor in ["com.microsoft.VSCodeInsiders", "com.vscodium", "com.sublimetext.3"] {
            XCTAssertEqual(FieldKind.document.inApp(editor), .code, editor)
        }
    }
}
#endif
