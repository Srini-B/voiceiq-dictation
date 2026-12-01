#if os(macOS)
import AppKit
import XCTest
@testable import VoiceIQCore

@MainActor
final class PasteInserterTests: XCTestCase {
    /// Supplies data only when asked, and records what was asked for.
    final class Provider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
        var requested: [NSPasteboard.PasteboardType] = []

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                        provideDataForType type: NSPasteboard.PasteboardType) {
            requested.append(type)
            item.setData(Data(type == .string ? "copied text".utf8 : "file:///tmp/promised".utf8), forType: type)
        }
    }

    /// The clipboard backup never reads a file promise, which would make the
    /// source app write the file, but still saves the item's other types.
    func testSnapshotSkipsAFilePromise() throws {
        let promised = NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url")
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("io.blue.voiceiq.test.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let provider = Provider()
        let item = NSPasteboardItem()
        XCTAssertTrue(item.setDataProvider(provider, forTypes: [.string, promised]))
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([item]))

        let snapshot = PasteInserter.snapshot(pasteboard)

        XCTAssertFalse(provider.requested.contains(promised))
        XCTAssertTrue(provider.requested.contains(.string))
        XCTAssertEqual(snapshot.count, 1)
        XCTAssertEqual(snapshot.first?[.string], Data("copied text".utf8))
        XCTAssertNil(snapshot.first?[promised])
    }
}
#endif
