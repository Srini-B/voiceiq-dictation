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

    /// A uniquely named pasteboard holding `text`, and an inserter that
    /// pastes there without posting a real ⌘V.
    private func makeInserter(clipboard text: String) -> (PasteInserter, NSPasteboard) {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("io.blue.voiceiq.test.\(UUID().uuidString)"))
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString(text, forType: .string))
        return (PasteInserter(pasteboard: pasteboard, mayPost: { true }, sendCmdV: { true }), pasteboard)
    }

    /// An app that reads the paste 1.3 s after ⌘V, later than the old fixed
    /// 1 s restore, still gets the dictation, and the user's clipboard comes
    /// back after that read.
    func testLateReaderGetsTheDictationThenTheClipboardComesBack() async throws {
        let (inserter, pasteboard) = makeInserter(clipboard: "old")
        defer { pasteboard.releaseGlobally() }

        let posted = await inserter.paste("new")
        XCTAssertTrue(posted)
        try await Task.sleep(for: .milliseconds(1300))
        // As a reading app does; the same path as the snapshot tests above.
        XCTAssertEqual(pasteboard.pasteboardItems?.first?.string(forType: .string), "new")

        await inserter.finishPendingRestore()
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
        XCTAssertEqual(pasteboard.string(forType: .string), "old")
    }

    /// A paste nothing reads is written out as plain text once the wait for
    /// a read is over, and stays: the next paste saves it as the clipboard.
    func testUnreadPasteStaysOnTheClipboardAsText() async {
        let (inserter, pasteboard) = makeInserter(clipboard: "old")
        defer { pasteboard.releaseGlobally() }

        let posted = await inserter.paste("new")
        XCTAssertTrue(posted)
        let offered = pasteboard.changeCount
        let start = ContinuousClock.now
        await inserter.finishPendingRestore()

        XCTAssertGreaterThanOrEqual(ContinuousClock.now - start, .milliseconds(1900), "gave up waiting for a read too soon")
        XCTAssertNotEqual(pasteboard.changeCount, offered, "the text was not written out")
        XCTAssertEqual(pasteboard.string(forType: .string), "new")
        XCTAssertEqual(PasteInserter.snapshot(pasteboard).first?[.string], Data("new".utf8))
    }
}
#endif
