#if os(macOS)
import AppKit
import XCTest
@testable import VoiceIQCore

@MainActor
final class PasteInserterTests: XCTestCase {
    func testWebCorrectionOffersLiteralLinesAndPlainText() async {
        let (inserter, board) = makeInserter(clipboard: "saved")
        defer { board.releaseGlobally() }
        let text = "<b> & 📝\r\n\r\nBeta"
        let posted = await inserter.paste(text, waitsForRead: false, webCorrection: true)
        XCTAssertTrue(posted)
        XCTAssertEqual(board.string(forType: .string), text)
        XCTAssertEqual(board.string(forType: .html), "<span style=\"white-space: pre-wrap\">&lt;b&gt; &amp; 📝<br><br>Beta</span>")
        await inserter.finishPendingRestore()
        XCTAssertEqual(board.string(forType: .string), "saved")
        XCTAssertNil(board.string(forType: .html))
    }

    func testMatchingFirstCopyAfterUserInputIsNotRestoredOver() async throws {
        let (paster, board) = makeInserter(clipboard: "saved")
        defer { board.releaseGlobally() }
        for tagged in [true, false] {
            let command = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 8, keyDown: true))
            command.flags = .maskCommand
            if tagged { command.setIntegerValueField(.eventSourceUserData, value: SyntheticEventTag.magic) }
            XCTAssertEqual(command.getIntegerValueField(.eventSourceUserData) == SyntheticEventTag.magic, tagged)
            let result = await paster.copyParagraphs(matching: "Alpha\nBeta", stillSelected: { true }) {
                GlobalShortcutEngine.observeClipboardInput(command)
                board.clearContents()
                return board.setString("Alpha\nBeta", forType: .string)
            }
            XCTAssertEqual(result, tagged ? "Alpha\nBeta" : nil)
            XCTAssertEqual(board.string(forType: .string), tagged ? "saved" : "Alpha\nBeta")
        }
    }

    func testNewerCopyWinsEvenWhenCharactersMatchTheField() async {
        let (paster, board) = makeInserter(clipboard: "saved")
        defer { board.releaseGlobally() }
        let result = await paster.copyParagraphs(matching: "Alpha\nBeta", stillSelected: { true }) {
            board.clearContents()
            board.setString("Alpha\n\nBeta", forType: .string)
            board.clearContents()
            return board.setString("Alpha\nBeta", forType: .string)
        }
        XCTAssertNil(result)
        XCTAssertEqual(board.string(forType: .string), "Alpha\nBeta")
    }

    func testTimedOutBrowserCopyRestoresOnlyOurClipboard() async {
        let (paster, board) = makeInserter(clipboard: "saved")
        defer { board.releaseGlobally() }
        for lateText in [nil, "Alpha\n\nBeta", "new copy"] {
            let result = await paster.copyParagraphs(matching: "Alpha\nBeta", stillSelected: { true }) {
                board.clearContents()
                if let lateText {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1150))
                        board.setString(lateText, forType: .string)
                    }
                }
                return true
            }
            XCTAssertNil(result)
            XCTAssertEqual(board.string(forType: .string), lateText == "new copy" ? "new copy" : "saved")
        }
    }

    func testBrowserClearsBeforePublishingText() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("saved", forType: .string)
        let paster = PasteInserter(pasteboard: board, mayPost: { true }, canServeReads: { true }, sendCmdV: { false })
        let result = await paster.copyParagraphs(matching: "Alpha\nBeta", stillSelected: { true }) {
            board.clearContents()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(40))
                board.setString("Alpha\n\nBeta", forType: .string)
            }
            return true
        }
        XCTAssertEqual(result, "Alpha\n\nBeta")
        XCTAssertEqual(board.string(forType: .string), "saved")
    }

    func testBrowserCopyRestoresClipboardAndRejectsUnrelatedText() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("saved", forType: .string)
        let paster = PasteInserter(pasteboard: board, mayPost: { true }, canServeReads: { true }, sendCmdV: { false })
        let result = await paster.copyParagraphs(matching: "Alpha\nBeta", stillSelected: { true }) {
            board.clearContents()
            return board.setString("Alpha\n\nBeta", forType: .string)
        }
        XCTAssertEqual(result, "Alpha\n\nBeta")
        XCTAssertEqual(board.string(forType: .string), "saved")
        let unrelated = await paster.copyParagraphs(matching: "Alpha\nBeta", stillSelected: { true }) {
            board.clearContents()
            return board.setString("user copy", forType: .string)
        }
        XCTAssertNil(unrelated)
        XCTAssertEqual(board.string(forType: .string), "user copy")
    }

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

    final class MissingMarkerData: NSObject, NSPasteboardItemDataProvider {
        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                        provideDataForType type: NSPasteboard.PasteboardType) {}
    }

    func testRestoreKeepsAnyMarkedItemOnThisMac() async throws {
        let (inserter, board) = makeInserter(clipboard: "ordinary copy")
        defer { board.releaseGlobally() }
        let plain = try XCTUnwrap(PasteInserter.snapshot(board))
        XCTAssertEqual(PasteInserter.restoreOptions(for: plain), [])
        XCTAssertEqual(PasteInserter.restoreOptions(for: []), .currentHostOnly)
        let provider = MissingMarkerData()
        defer { withExtendedLifetime(provider) {} }
        for marker in ["TransientType", "ConcealedType", "AutoGeneratedType"] {
            let type = NSPasteboard.PasteboardType("org.nspasteboard.\(marker)")
            let first = NSPasteboardItem()
            let second = NSPasteboardItem()
            XCTAssertTrue(first.setString("ordinary copy", forType: .string))
            XCTAssertTrue(second.setString("private copy", forType: .string))
            XCTAssertTrue(second.setDataProvider(provider, forTypes: [type]))
            board.clearContents()
            XCTAssertTrue(board.writeObjects([first, second]))
            let snapshot = try XCTUnwrap(PasteInserter.snapshot(board))
            XCTAssertEqual(PasteInserter.restoreOptions(for: snapshot), .currentHostOnly, marker)
            XCTAssertEqual(snapshot.last?[type], Data(), marker)

            let copied = await inserter.copyParagraphs(matching: "Alpha\nBeta", stillSelected: { true }) {
                board.clearContents()
                return board.setString("Alpha\nBeta", forType: .string)
            }
            XCTAssertEqual(copied, "Alpha\nBeta")
            let restored = try XCTUnwrap(board.pasteboardItems)
            XCTAssertEqual(restored.map { $0.string(forType: .string) }, ["ordinary copy", "private copy"])
            XCTAssertEqual(restored.last?.data(forType: type), Data(), marker)
        }
    }

    /// The clipboard backup never reads a file promise, which would make the
    /// source app write the file, but still saves the item's other types.
    func testSnapshotSkipsAFilePromise() throws {
        let provider = Provider()
        let pasteboard = makePasteboard(offering: [.string] + Self.filePromiseTypes, from: provider)
        defer { pasteboard.releaseGlobally() }

        let snapshot = try XCTUnwrap(PasteInserter.snapshot(pasteboard))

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
    func testSnapshotDropsPromiseOnlyItem() throws {
        let provider = Provider()
        let pasteboard = makePasteboard(offering: Self.filePromiseTypes, from: provider)
        defer { pasteboard.releaseGlobally() }

        let snapshot = try XCTUnwrap(PasteInserter.snapshot(pasteboard))

        XCTAssertEqual(provider.requested, [])
        XCTAssertTrue(snapshot.isEmpty, "snapshot was \(snapshot)")
    }

    /// A uniquely named pasteboard holding `text`, and an inserter that
    /// pastes there without posting a real ⌘V. `canServeReads` stands for
    /// VoiceiQ's main run loop being in its default mode.
    private func makeInserter(clipboard text: String,
                              canServeReads: @escaping @Sendable () -> Bool? = { true })
        -> (PasteInserter, NSPasteboard) {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("io.blue.voiceiq.test.\(UUID().uuidString)"))
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString(text, forType: .string))
        let inserter = PasteInserter(pasteboard: pasteboard, mayPost: { true },
                                     canServeReads: canServeReads, sendCmdV: { true })
        return (inserter, pasteboard)
    }

    func testParagraphCheckLeavesRemoteClipboardAlone() async {
        let (inserter, board) = makeInserter(clipboard: "remote text")
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.setData(Data(), forType: .init("com.apple.is-remote-clipboard")))
        let before = board.changeCount
        let result = await inserter.copyParagraphs(matching: "Alpha\nBeta", stillSelected: { true }) {
            XCTFail("The browser copy would replace the remote clipboard")
            return false
        }
        XCTAssertNil(result)
        XCTAssertEqual(board.changeCount, before)
        XCTAssertEqual(board.string(forType: .string), "remote text")
    }

    func testPasteDoesNotRestoreRemoteClipboardOrReadItsText() async {
        let provider = Provider()
        let remote = NSPasteboard.PasteboardType("com.apple.is-remote-clipboard")
        let board = makePasteboard(offering: [.string, remote], from: provider)
        defer { board.releaseGlobally() }
        let inserter = PasteInserter(pasteboard: board, mayPost: { true },
                                     canServeReads: { true }, sendCmdV: { true })
        let posted = await inserter.paste("dictation", waitsForRead: true)
        XCTAssertTrue(posted)
        XCTAssertEqual(board.string(forType: .string), "dictation")
        await inserter.finishPendingRestore()
        XCTAssertFalse(provider.requested.contains(.string))
        XCTAssertTrue(board.pasteboardItems?.isEmpty ?? true)
    }

    func testTypedCorrectionAfterDictationRestoresOriginalClipboard() async {
        let (inserter, board) = makeInserter(clipboard: "original")
        defer { board.releaseGlobally() }
        let dictated = await inserter.paste("dictation", waitsForRead: true)
        XCTAssertTrue(dictated)
        XCTAssertEqual(board.string(forType: .string), "dictation")
        let corrected = await inserter.paste("correction", waitsForRead: false)
        XCTAssertTrue(corrected)
        XCTAssertEqual(board.string(forType: .string), "correction")
        await inserter.finishPendingRestore()
        XCTAssertEqual(board.string(forType: .string), "original")
    }

    func testCorrectionCanLandAfterWaitingNotice() async {
        let (inserter, board) = makeInserter(clipboard: "original")
        defer { board.releaseGlobally() }
        var notices = 0
        let readAt = ContinuousClock.now + .milliseconds(2500)
        let delivered = await inserter.paste("correction", waitsForRead: false, landed: {
            ContinuousClock.now >= readAt && board.string(forType: .string) == "correction"
        }, onDelay: { notices += 1 })
        XCTAssertEqual(notices, 1)
        XCTAssertTrue(delivered)
        XCTAssertEqual(board.string(forType: .string), "original")
    }

    func testFocusLossAfterPostingDoesNotReportFailure() async {
        let (inserter, board) = makeInserter(clipboard: "original")
        defer { board.releaseGlobally() }
        let done = await inserter.paste("correction", waitsForRead: false, landed: {
            FieldDraft.correctionChanged(original: "draft", focused: false) {
                XCTFail("Do not read another field")
                return "draft"
            }
        }, onDelay: {
            XCTFail("An unreadable field cannot confirm that the draft is unchanged")
        })
        XCTAssertTrue(done)
        XCTAssertEqual(board.string(forType: .string), "original")
    }

    func testUnreadCorrectionRestoresOriginalClipboardWithoutAnotherPaste() async {
        let (inserter, board) = makeInserter(clipboard: "original")
        defer { board.releaseGlobally() }
        var notices = 0
        let missed = await inserter.paste("missed", waitsForRead: false, landed: {
            FieldDraft.correctionChanged(original: "draft", focused: true) { "draft" }
        }, onDelay: { notices += 1 })
        XCTAssertEqual(notices, 1)
        XCTAssertFalse(missed)
        XCTAssertEqual(board.string(forType: .string), "original")
    }

    func testNormalizedPasteCountsAsChangedButUnreadableValueIsUnknown() {
        XCTAssertEqual(FieldDraft.correctionChanged(original: "um hello", focused: true) { "Hello.\n" }, true)
        XCTAssertNil(FieldDraft.correctionChanged(original: "um hello", focused: true) { nil })
    }

    func testCopyDuringCorrectionGracePeriodWins() async {
        let (inserter, board) = makeInserter(clipboard: "original")
        defer { board.releaseGlobally() }
        let delivered = await inserter.paste("correction", waitsForRead: false, landed: { false }, onDelay: {
            board.clearContents()
            board.setString("new copy", forType: .string)
        })
        XCTAssertFalse(delivered)
        XCTAssertEqual(board.string(forType: .string), "new copy")
    }

    func testCancelledCorrectionCannotPasteWhileWaitingForClipboard() async {
        let (inserter, board) = makeInserter(clipboard: "original")
        defer { board.releaseGlobally() }
        let first = await inserter.paste("dictation", waitsForRead: false)
        XCTAssertTrue(first)
        let active = Flag(true)
        let correction = Task { @MainActor in
            await inserter.paste("cancelled", waitsForRead: false, stillSelected: { active.isSet })
        }
        await Task.yield()
        active.isSet = false
        let posted = await correction.value
        XCTAssertFalse(posted)
        XCTAssertEqual(board.string(forType: .string), "original")
    }

    func testLostSelectionLeavesClipboardUntouched() async {
        let (inserter, board) = makeInserter(clipboard: "original")
        defer { board.releaseGlobally() }
        let before = board.changeCount
        let pasted = await inserter.paste("correction", waitsForRead: false, stillSelected: { false })
        XCTAssertFalse(pasted)
        XCTAssertEqual(board.changeCount, before)
    }

    /// Flipped by a test while a paste waits; read off the main thread.
    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool

        init(_ value: Bool) { self.value = value }

        var isSet: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    /// An app that reads the paste 1.3 s after ⌘V, later than the old fixed
    /// 1 s restore, still gets the dictation, and the user's clipboard comes
    /// back after that read.
    func testLateReaderGetsTheDictationThenTheClipboardComesBack() async throws {
        let (inserter, pasteboard) = makeInserter(clipboard: "old")
        defer { pasteboard.releaseGlobally() }

        let posted = await inserter.paste("new", waitsForRead: true)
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

        let posted = await inserter.paste("new", waitsForRead: true)
        XCTAssertTrue(posted)
        let offered = pasteboard.changeCount
        let start = ContinuousClock.now
        await inserter.finishPendingRestore()

        XCTAssertGreaterThanOrEqual(ContinuousClock.now - start, .milliseconds(1900), "gave up waiting for a read too soon")
        XCTAssertNotEqual(pasteboard.changeCount, offered, "the text was not written out")
        XCTAssertEqual(pasteboard.string(forType: .string), "new")
        XCTAssertEqual(PasteInserter.snapshot(pasteboard)?.first?[.string], Data("new".utf8))
    }

    /// A field draft's paste that nothing reads never costs the user their
    /// clipboard: it comes back on the fixed ~1 s timer, as before.
    func testUnreadDraftPasteGivesTheClipboardBack() async {
        let (inserter, pasteboard) = makeInserter(clipboard: "old")
        defer { pasteboard.releaseGlobally() }

        let posted = await inserter.paste("draft", waitsForRead: false)
        XCTAssertTrue(posted)
        // Nothing reads it: a lazy offer would wait the full 2 s and keep it.
        let start = ContinuousClock.now
        await inserter.finishPendingRestore()

        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(1500), "waited for a read")
        XCTAssertEqual(pasteboard.string(forType: .string), "old")
    }

    /// While VoiceiQ's main loop can't answer a read (a menu is open), the
    /// text is written as data and the paste ends on the fixed timer.
    func testPasteWhileReadsCantBeServedRestoresOnTheTimer() async {
        let (inserter, pasteboard) = makeInserter(clipboard: "old", canServeReads: { false })
        defer { pasteboard.releaseGlobally() }

        let posted = await inserter.paste("new", waitsForRead: true)
        XCTAssertTrue(posted)
        // Nothing reads it: a lazy offer would wait the full 2 s and keep it.
        let start = ContinuousClock.now
        await inserter.finishPendingRestore()

        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(1500), "waited for a read")
        XCTAssertEqual(pasteboard.string(forType: .string), "old")
    }

    /// A menu opening while a lazy paste waits: the text is written out at
    /// once, so a later read still gets it, and the clipboard comes back on
    /// the fixed timer rather than being left with the dictation.
    func testReadsStoppingMidWaitWritesTheTextOutAndRestoresOnTheTimer() async throws {
        let servable = Flag(true)
        let (inserter, pasteboard) = makeInserter(clipboard: "old", canServeReads: { servable.isSet })
        defer { pasteboard.releaseGlobally() }

        let posted = await inserter.paste("new", waitsForRead: true)
        XCTAssertTrue(posted)
        let promised = pasteboard.changeCount
        try await Task.sleep(for: .milliseconds(300))
        servable.isSet = false
        // The wait sees it within 50 ms; allow up to 2 s on a busy runner.
        let deadline = ContinuousClock.now + .seconds(2)
        while pasteboard.changeCount == promised, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertNotEqual(pasteboard.changeCount, promised, "the text was not written out")
        XCTAssertEqual(pasteboard.pasteboardItems?.first?.string(forType: .string), "new")
        await inserter.finishPendingRestore()
        XCTAssertEqual(pasteboard.string(forType: .string), "old")
    }

    /// Spelled out, as `filePromiseTypes` is.
    private static let sessionMarker = NSPasteboard.PasteboardType("io.blue.voiceiq.transient")

    /// A menu opening after the fixed restore time, with nothing read yet:
    /// a reader may still be on its way, so the dictation stays, written
    /// out, instead of the old clipboard coming back at once.
    func testReadsStoppingAfterTheRestoreTimeLeaveTheDictation() async throws {
        let servable = Flag(true)
        let (inserter, pasteboard) = makeInserter(clipboard: "old", canServeReads: { servable.isSet })
        defer { pasteboard.releaseGlobally() }

        let posted = await inserter.paste("new", waitsForRead: true)
        XCTAssertTrue(posted)
        let start = ContinuousClock.now
        try await Task.sleep(until: start + .milliseconds(1100), clock: .continuous)
        servable.isSet = false
        await inserter.finishPendingRestore()

        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(1800), "ended on the read deadline instead")
        XCTAssertEqual(pasteboard.string(forType: .string), "new")
        XCTAssertNil(pasteboard.pasteboardItems?.first?.string(forType: Self.sessionMarker), "not written out")
    }

    /// A quit after the paste was read gives the user's clipboard back at
    /// once, rather than leaving the dictation and dropping the backup.
    func testQuitAfterAReadGivesTheClipboardBack() async throws {
        let (inserter, pasteboard) = makeInserter(clipboard: "old")
        defer { pasteboard.releaseGlobally() }

        let posted = await inserter.paste("new", waitsForRead: true)
        XCTAssertTrue(posted)
        XCTAssertEqual(pasteboard.pasteboardItems?.first?.string(forType: .string), "new")
        // The wait takes the read within a few hops; a quit before that
        // counts as unread.
        let deadline = ContinuousClock.now + .seconds(1)
        while inserter.isAwaitingRead, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(inserter.isAwaitingRead, "the read was not taken")
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)

        XCTAssertEqual(pasteboard.string(forType: .string), "old")
        await inserter.finishPendingRestore()
        XCTAssertEqual(pasteboard.string(forType: .string), "old")
    }

    /// A quit before anything read the paste writes the dictation out, so
    /// the clipboard holds it as data once VoiceiQ is gone.
    func testQuitBeforeAReadLeavesTheDictationAsData() async {
        let (inserter, pasteboard) = makeInserter(clipboard: "old")
        defer { pasteboard.releaseGlobally() }

        let posted = await inserter.paste("new", waitsForRead: true)
        XCTAssertTrue(posted)
        let promised = pasteboard.changeCount
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)

        XCTAssertNotEqual(pasteboard.changeCount, promised, "the text was not written out")
        XCTAssertEqual(pasteboard.string(forType: .string), "new")
        XCTAssertNil(pasteboard.pasteboardItems?.first?.string(forType: Self.sessionMarker))
        await inserter.finishPendingRestore()
        XCTAssertEqual(pasteboard.string(forType: .string), "new")
    }
}
#endif
