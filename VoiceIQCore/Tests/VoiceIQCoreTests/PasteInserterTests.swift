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
            item.setData(Data(type == .string ? "copied text".utf8 : "promised \(type.rawValue)".utf8), forType: type)
        }
    }

    /// Spelled out here rather than read from `PasteInserter`, so a typo in
    /// any one of its identifiers fails the tests.
    private static let filePromiseTypes = [
        "com.apple.pasteboard.promised-file-url",
        "com.apple.pasteboard.promised-file-content-type",
        "com.apple.pasteboard.promised-suggested-file-name",
        "com.apple.NSFilePromiseItemMetaData",
    ].map { NSPasteboard.PasteboardType($0) }

    /// A uniquely named pasteboard holding one item whose `types` come from `provider`.
    private func makePasteboard(offering types: [NSPasteboard.PasteboardType],
                            from provider: Provider) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("io.blue.voiceiq.test.\(UUID().uuidString)"))
        let item = NSPasteboardItem()
        XCTAssertTrue(item.setDataProvider(provider, forTypes: types))
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([item]))
        return pasteboard
    }

    /// The clipboard backup never reads a file promise, which would make the
    /// source app write the file, but still saves the item's other types.
    func testSnapshotSkipsAFilePromise() {
        let provider = Provider()
        let pasteboard = makePasteboard(offering: [.string] + Self.filePromiseTypes, from: provider)
        defer { pasteboard.releaseGlobally() }

        let snapshot = PasteInserter.snapshot(pasteboard)

        for promised in Self.filePromiseTypes {
            XCTAssertFalse(provider.requested.contains(promised), "\(promised.rawValue) was read")
            XCTAssertNil(snapshot.first?[promised], "\(promised.rawValue) was saved")
        }
        XCTAssertTrue(provider.requested.contains(.string))
        XCTAssertEqual(snapshot.count, 1)
        XCTAssertEqual(snapshot.first?[.string], Data("copied text".utf8))
    }

    /// An item holding only file promises leaves nothing to save, so the
    /// restore must not write an empty item back.
    func testSnapshotDropsPromiseOnlyItem() {
        let provider = Provider()
        let pasteboard = makePasteboard(offering: Self.filePromiseTypes, from: provider)
        defer { pasteboard.releaseGlobally() }

        let snapshot = PasteInserter.snapshot(pasteboard)

        XCTAssertEqual(provider.requested, [])
        XCTAssertTrue(snapshot.isEmpty, "snapshot was \(snapshot)")
    }
}
#endif
