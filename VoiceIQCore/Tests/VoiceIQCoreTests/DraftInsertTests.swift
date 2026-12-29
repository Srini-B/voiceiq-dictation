import XCTest
#if os(macOS)
import AppKit
#endif
import VoiceIQBridge
import VoiceIQSpeech
@testable import VoiceIQCore

/// The transcript shown in the field as a draft while the writing model
/// runs, then swapped for the written text.
@MainActor
final class DraftInsertTests: XCTestCase {
    /// Hears "raw words", then writes "Written words." a beat later.
    struct HearingTranscription: TranscriptionServicing {
        /// The writer's own note, such as "Inserted as heard" when it failed.
        var notice: String?
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
            TranscriptionResult(rawTranscript: "raw words", cleanedTranscript: "Written words.", modelID: "test",
                                notice: notice)
        }
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext,
                        live: LiveDictation?,
                        onHeard: (@MainActor @Sendable (String) -> Void)?) async throws -> TranscriptionResult {
            await onHeard?("raw words")
            try? await Task.sleep(nanoseconds: 30_000_000)
            return try await transcribe(audioURL: audioURL, durationSeconds: durationSeconds, context: context)
        }
    }

    final class FakeDraft: TextDraft {
        var shows: DraftShown
        var replaces: Bool
        var keptReason: String?
        var keptDraftInField = true
        /// Runs inside `replace`, while the dictation's job still runs.
        var onReplace: (() -> Void)?
        private(set) var events: [String] = []
        init(shows: DraftShown, replaces: Bool = true) {
            self.shows = shows
            self.replaces = replaces
        }
        func show(_ text: String) async -> DraftShown { events.append("show \(text)"); return shows }
        func replace(with text: String) async -> Bool {
            events.append("replace \(text)")
            onReplace?()
            return replaces
        }
        func stopShowing() {}
        func end() { events.append("end") }
    }

    final class DraftingInserter: TextInserting {
        let draft: FakeDraft?
        var outcome: InsertionOutcome = .inserted
        private(set) var inserted: [String] = []
        /// The dictation the draft was asked for (`DictationContext.sessionID`).
        private(set) var sessionID: UUID?
        init(draft: FakeDraft?) { self.draft = draft }
        func insert(_ text: String, context: DictationContext) async -> InsertionOutcome {
            inserted.append(text)
            return outcome
        }
        func draft(context: DictationContext) async -> TextDraft? {
            sessionID = context.sessionID
            return draft
        }
    }

    private var sandbox: URL!

    override func setUp() async throws {
        try await super.setUp()
        sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("gt-tests-\(UUID().uuidString)", isDirectory: true)
        FileLayout.overrideRoot = sandbox
    }

    override func tearDown() async throws {
        FileLayout.overrideRoot = nil
        try? FileManager.default.removeItem(at: sandbox)
        try await super.tearDown()
    }

    private func dictate(into inserter: DraftingInserter, notice: String? = nil,
                         prepare: (DictationCoordinator) -> Void = { _ in }) async -> DictationCoordinator {
        let capture = DictationCoordinatorTests.FakeCapture()
        let coordinator = DictationCoordinator(
            audioFactory: { capture },
            transcription: HearingTranscription(notice: notice),
            insertion: inserter,
            passwordFieldFocused: { false }
        )
        prepare(coordinator)
        coordinator.handle(.begin)
        for _ in 0..<8 { await Task.yield() }
        coordinator.handle(.finalize)
        for _ in 0..<300 where !coordinator.state.isTerminal {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        return coordinator
    }

    /// The dictation's meta.json, which History indexes.
    private func savedMeta() -> SessionMeta? {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: FileLayout.recordingsRoot, includingPropertiesForKeys: nil
        )) ?? []
        return folders.compactMap { SessionMeta.read(from: $0) }.first
    }

    func testTheDraftIsSwappedForTheWrittenTextAndNothingIsInsertedTwice() async throws {
        let draft = FakeDraft(shows: .shown)
        let inserter = DraftingInserter(draft: draft)
        let c = await dictate(into: inserter)
        XCTAssertEqual(c.state, .done(.inserted))
        XCTAssertEqual(draft.events, ["show raw words", "replace Written words.", "end"])
        XCTAssertEqual(inserter.inserted, [])
        XCTAssertNil(c.insertedNotice)
        XCTAssertFalse(c.writingDraft)
        XCTAssertNil(try XCTUnwrap(savedMeta()).keptDraft)
    }

    /// A field that took nothing gets the written text by the usual insert.
    func testADraftThatNeverWentInLeavesTheInsertToTheLadder() async {
        let draft = FakeDraft(shows: .notInserted)
        let inserter = DraftingInserter(draft: draft)
        _ = await dictate(into: inserter)
        XCTAssertEqual(inserter.inserted, ["Written words."])
        XCTAssertFalse(draft.events.contains { $0.hasPrefix("replace") })
    }

    /// A draft that may have gone in but can't be found stays, and the
    /// written text does not go in beside it.
    func testALostDraftIsNeitherReplacedNorInsertedAgain() async {
        let draft = FakeDraft(shows: .lost)
        let inserter = DraftingInserter(draft: draft)
        let c = await dictate(into: inserter, notice: "Inserted as heard: no balance")
        XCTAssertEqual(inserter.inserted, [])
        XCTAssertEqual(c.insertedNotice, "Kept as heard: the draft couldn't be found again. Paste last has it")
        XCTAssertEqual(c.lastResult, "Written words.")
        XCTAssertEqual(savedMeta()?.keptDraft,
                       KeptDraft(reason: "the draft couldn't be found again", heard: "raw words"))
    }

    /// A draft that stayed is saved as kept, with the draft's reason and
    /// the transcript left in the field; the row's text is still the
    /// written text, for Copy and Paste last.
    func testAKeptDraftIsSavedAsKeptWithItsReason() async throws {
        let draft = FakeDraft(shows: .shown, replaces: false)
        draft.keptReason = "you were typing"
        _ = await dictate(into: DraftingInserter(draft: draft))
        let meta = try XCTUnwrap(savedMeta())
        XCTAssertEqual(meta.status, .inserted)
        XCTAssertEqual(meta.cleanedTranscript, "Written words.")
        XCTAssertEqual(meta.keptDraft, KeptDraft(reason: "you were typing", heard: "raw words"))
    }

    /// A swap that changed the field otherwise, or a draft edited or
    /// deleted before it, left neither text for sure: History doesn't say
    /// the transcript is there, and neither does the pill, ahead of the
    /// writer's own note.
    func testASwapThatChangedTheFieldDoesNotClaimTheTranscript() async throws {
        let draft = FakeDraft(shows: .shown, replaces: false)
        draft.keptReason = "the draft was edited or deleted before the swap"
        draft.keptDraftInField = false
        let c = await dictate(into: DraftingInserter(draft: draft), notice: "Inserted as heard: offline")
        XCTAssertEqual(try XCTUnwrap(savedMeta()).keptDraft,
                       KeptDraft(reason: "the draft was edited or deleted before the swap", heard: nil))
        XCTAssertEqual(c.insertedNotice, DictationCoordinator.unseenDraftNotice)
    }

    /// An iPhone keyboard can report its draft kept while the job still
    /// runs: the job's last save keeps that mark, though its own swap
    /// reported success.
    func testAKeptDraftReportedWhileTheJobRunsSurvivesItsSave() async throws {
        let draft = FakeDraft(shows: .shown)
        let inserter = DraftingInserter(draft: draft)
        let kept = KeptDraft(reason: "the field changed around it", heard: "raw words")
        var recorded = false
        _ = await dictate(into: inserter) { coordinator in
            draft.onReplace = { [weak coordinator] in
                guard let id = inserter.sessionID else { return }
                recorded = coordinator?.recordKeptDraft(kept, sessionID: id) == true
            }
        }
        XCTAssertTrue(recorded)
        let meta = try XCTUnwrap(savedMeta())
        XCTAssertEqual(meta.status, .inserted)
        XCTAssertEqual(meta.keptDraft, kept)
    }

    /// A ⌘V the field never showed: the written text does not go in beside
    /// a paste that may be there, and the note does not claim the transcript
    /// is in the field.
    func testAnUnseenPasteGetsNoWrittenTextAndSaysItWasNotSeen() async {
        let draft = FakeDraft(shows: .unseen)
        let inserter = DraftingInserter(draft: draft)
        // Also ahead of the writer's own note, which would say the text is in the field.
        let c = await dictate(into: inserter, notice: "Inserted as heard: offline")
        XCTAssertEqual(inserter.inserted, [])
        XCTAssertFalse(draft.events.contains { $0.hasPrefix("replace") })
        XCTAssertEqual(c.insertedNotice, DictationCoordinator.unseenDraftNotice)
        XCTAssertEqual(c.lastResult, "Written words.")
        // Nothing may be in the field: History doesn't claim the transcript is.
        XCTAssertEqual(savedMeta()?.keptDraft, KeptDraft(reason: "the field never showed the paste", heard: nil))
    }

    /// The user edited the draft: it stays, with a note, and Paste last
    /// holds the written text.
    func testAnEditedDraftStaysWithANote() async {
        let draft = FakeDraft(shows: .shown, replaces: false)
        draft.keptReason = "the draft was edited before the swap"
        let inserter = DraftingInserter(draft: draft)
        let c = await dictate(into: inserter, notice: "Inserted as heard: no balance")
        XCTAssertEqual(inserter.inserted, [])
        XCTAssertEqual(c.insertedNotice, "Kept as heard: the draft was edited before the swap. Paste last has it")
        XCTAssertEqual(c.lastResult, "Written words.")
    }

    func testSuccessfulSwapKeepsTheWriterWarning() async {
        let draft = FakeDraft(shows: .shown)
        let c = await dictate(into: DraftingInserter(draft: draft), notice: "Inserted as heard: no balance")
        XCTAssertEqual(c.insertedNotice, "Inserted as heard: no balance")
        XCTAssertEqual(savedMeta()?.errorMessage, c.insertedNotice)
        XCTAssertNil(savedMeta()?.keptDraft)
    }

    /// Hears a transcript, then the writer finds no speech in it.
    struct HeardThenNothing: TranscriptionServicing {
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
            throw TranscriptionError.emptyTranscript
        }
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext,
                        live: LiveDictation?,
                        onHeard: (@MainActor @Sendable (String) -> Void)?) async throws -> TranscriptionResult {
            await onHeard?("thank you")
            try? await Task.sleep(nanoseconds: 30_000_000)
            throw TranscriptionError.emptyTranscript
        }
    }

    /// A dictation that ends without written text takes its draft back out,
    /// so the field is as it was, and inserts nothing.
    func testADictationWithNoWrittenTextTakesItsDraftOut() async {
        let draft = FakeDraft(shows: .shown)
        let inserter = DraftingInserter(draft: draft)
        let capture = DictationCoordinatorTests.FakeCapture()
        let c = DictationCoordinator(audioFactory: { capture }, transcription: HeardThenNothing(),
                                     insertion: inserter, passwordFieldFocused: { false })
        c.handle(.begin)
        for _ in 0..<8 { await Task.yield() }
        c.handle(.finalize)
        for _ in 0..<300 where !c.state.isTerminal { try? await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertEqual(draft.events, ["show thank you", "replace ", "end"])
        XCTAssertEqual(inserter.inserted, [])
        XCTAssertFalse(c.writingDraft)
    }

    /// A dictation with no written text after a paste the field never
    /// showed: nothing is taken out of the field, and nothing says the
    /// transcript stayed in it.
    func testAnUnseenPasteIsNotTakenOutOrAnnounced() async {
        let draft = FakeDraft(shows: .unseen)
        let inserter = DraftingInserter(draft: draft)
        let announced = expectation(forNotification: .voiceIQDraftKept, object: nil)
        announced.isInverted = true
        let capture = DictationCoordinatorTests.FakeCapture()
        let c = DictationCoordinator(audioFactory: { capture }, transcription: HeardThenNothing(),
                                     insertion: inserter, passwordFieldFocused: { false })
        c.handle(.begin)
        for _ in 0..<8 { await Task.yield() }
        c.handle(.finalize)
        for _ in 0..<300 where !c.state.isTerminal { try? await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertFalse(draft.events.contains { $0.hasPrefix("replace") })
        XCTAssertEqual(inserter.inserted, [])
        await fulfillment(of: [announced], timeout: 0.3)
    }

    /// An unconfirmed draft (the iPhone's) still gets its written text
    /// through `replace`, which names it.
    func testAPendingDraftIsReplacedNotInsertedBeside() async {
        let draft = FakeDraft(shows: .pending)
        let inserter = DraftingInserter(draft: draft)
        let c = await dictate(into: inserter)
        XCTAssertEqual(draft.events, ["show raw words", "replace Written words.", "end"])
        XCTAssertEqual(inserter.inserted, [])
        XCTAssertFalse(c.writingDraft, "no writing animation for a draft nobody confirmed")
    }

    // MARK: Back-to-back dictations into one field

    /// One dictation per call, in order: what it hears and, after `delay`,
    /// what the writer returns.
    final class Script: TranscriptionServicing, @unchecked Sendable {
        private var lines: [(heard: String, written: String, delay: UInt64)]
        init(_ lines: [(heard: String, written: String, delay: UInt64)]) { self.lines = lines }
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
            fatalError("drafts come through the streamed path")
        }
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext,
                        live: LiveDictation?,
                        onHeard: (@MainActor @Sendable (String) -> Void)?) async throws -> TranscriptionResult {
            let line = await MainActor.run { lines.removeFirst() }
            await onHeard?(line.heard)
            try? await Task.sleep(nanoseconds: line.delay)
            return TranscriptionResult(rawTranscript: line.heard, cleanedTranscript: line.written, modelID: "test")
        }
    }

    /// A text field: the caret stays at the end, and the user can type
    /// anywhere. Drafts are followed by the real `DraftLedger`.
    final class Field: TextInserting {
        var ledger: DraftLedger
        var highlights: [String] = []
        /// Drafts whose insert lands late.
        var slow: Set<String> = []
        init(_ value: String) { ledger = DraftLedger(value: value) }
        var value: String { ledger.value }
        func type(_ new: String) { ledger.observe(new) }
        func insert(_ text: String, context: DictationContext) async -> InsertionOutcome {
            ledger.observe(ledger.value + text)
            return .inserted
        }
        func draft(context: DictationContext) async -> TextDraft? { FieldDraftFake(field: self) }
    }

    final class FieldDraftFake: TextDraft {
        let field: Field
        let id = UUID()
        private var written: String?
        init(field: Field) { self.field = field }
        func show(_ text: String) async -> DraftShown {
            // A paste the app takes a while to show.
            if field.slow.contains(text) { try? await Task.sleep(nanoseconds: 200_000_000) }
            let at = field.value.utf16.count
            return field.ledger.add(id, text: text, at: at, over: 0, landedIn: field.value + text) == nil ? .lost : .shown
        }
        func replace(with text: String) async -> Bool {
            guard let span = field.ledger.draft(id), let new = span.replacing(in: field.value, with: text) else { return false }
            field.ledger.replace(id, with: text, landedIn: new)
            written = text
            return true
        }
        func highlightReplacement() -> Bool {
            guard let written else { return false }
            field.highlights.append(written)
            return true
        }
        func stopShowing() {}
        func end() { field.ledger.remove(id) }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(nanoseconds: 2_000_000) }
    }

    func testCancellingAQueuedDraftClearsOnlyItsPreviewAndNeverShowsItLater() async {
        let draft = FakeDraft(shows: .notInserted)
        let inserter = DraftingInserter(draft: draft)
        let coordinator = DictationCoordinator(
            audioFactory: { DictationCoordinatorTests.FakeCapture() },
            transcription: Script([("first", "First.", 400_000_000), ("second", "Second.", 0)]),
            insertion: inserter, passwordFieldFocused: { false }
        )
        var events: [DictationCoordinator.Preview] = []
        coordinator.onPreview = { _, event in events.append(event) }
        for count in 1...2 {
            XCTAssertTrue(coordinator.handle(.begin))
            await waitUntil { coordinator.state == .recording(locked: false) }
            coordinator.handle(.finalize)
            await waitUntil { events.count == count }
        }
        XCTAssertTrue(coordinator.handle(.cancel))
        XCTAssertEqual(events, [.draft("first"), .draft("second"), .clear])
        XCTAssertTrue(coordinator.writingDraft)
        await waitUntil { draft.events.filter { $0 == "end" }.count >= 2 && !coordinator.hasBackgroundJobs }
        XCTAssertEqual(draft.events.filter { $0.hasPrefix("show") }, ["show first"])
        XCTAssertEqual(events, [.draft("first"), .draft("second"), .clear, .final("First.")])
        XCTAssertEqual(inserter.inserted, ["First."])
        XCTAssertFalse(coordinator.writingDraft)
    }

    func testPreviewWithoutAReplaceableFieldStillShowsBothSteps() async {
        let inserter = DraftingInserter(draft: nil)
        var events: [DictationCoordinator.Preview] = []
        let coordinator = await dictate(into: inserter) { coordinator in
            coordinator.onPreview = { _, event in events.append(event) }
        }
        XCTAssertEqual(events, [.draft("raw words"), .final("Written words.")])
        XCTAssertEqual(inserter.inserted, ["Written words."])
        XCTAssertFalse(coordinator.writingDraft)
    }

    func testUnconfirmedFinalIsSavedWithoutAnnouncingOrSendingItAgain() async {
        let inserter = DraftingInserter(draft: nil)
        inserter.outcome = .unconfirmed
        var events: [DictationCoordinator.Preview] = []
        let c = await dictate(into: inserter, notice: "Used transcript: the writer timed out") { coordinator in
            coordinator.onPreview = { _, event in events.append(event) }
        }
        XCTAssertEqual(events, [.draft("raw words"), .saved("Written words.")])
        XCTAssertEqual(inserter.inserted, ["Written words."])
        XCTAssertEqual(c.insertedNotice, DictationCoordinator.unseenDraftNotice)
        XCTAssertEqual(c.lastResult, "Written words.")
        XCTAssertEqual(savedMeta()?.keptDraft, KeptDraft(reason: "the field didn't confirm the final text", heard: nil))
        XCTAssertEqual(savedMeta()?.errorMessage, "Used transcript: the writer timed out")
    }

    func testUnchangedDraftFinishesVisiblyDuringNextRecording() async {
        let field = Field("")
        let coordinator = DictationCoordinator(
            audioFactory: { DictationCoordinatorTests.FakeCapture() },
            transcription: Script([("Same.", "Same.", 200_000_000)]),
            insertion: field, passwordFieldFocused: { false }
        )
        var events: [DictationCoordinator.Preview] = []
        coordinator.onPreview = { _, event in events.append(event) }
        coordinator.handle(.begin)
        for _ in 0..<8 { await Task.yield() }
        coordinator.handle(.finalize)
        await waitUntil { field.value == "Same." }
        XCTAssertTrue(coordinator.handle(.begin))
        await waitUntil { !coordinator.hasBackgroundJobs }
        XCTAssertEqual(events, [.draft("Same."), .final("Same.")])
        guard case .recording = coordinator.state else { return XCTFail("The second capture must still be recording") }
        XCTAssertEqual(field.value, "Same.")
        coordinator.handle(.cancel)
    }

    /// Two dictations into one field, the second spoken while the first's
    /// writer still runs, and its writer answering first. Each swaps only
    /// its own draft; the text before them and the text the user typed
    /// between them stay as they were.
    func testOverlappingDictationsEachSwapOnlyTheirOwnDraft() async {
        let field = Field("Earlier dictation, already written.")
        let script = Script([
            (heard: " um first one", written: " First one.", delay: 400_000_000),
            (heard: " second one", written: " Second one.", delay: 20_000_000),
        ])
        let coordinator = DictationCoordinator(
            audioFactory: { DictationCoordinatorTests.FakeCapture() },
            transcription: script, insertion: field, passwordFieldFocused: { false }
        )
        var previews: [UUID: [DictationCoordinator.Preview]] = [:]
        coordinator.onPreview = { previews[$0, default: []].append($1) }
        coordinator.handle(.begin)
        for _ in 0..<8 { await Task.yield() }
        coordinator.handle(.finalize)
        await waitUntil { field.value.hasSuffix(" um first one") }
        XCTAssertTrue(coordinator.writingDraft)
        field.type(field.value + " (typed)")

        coordinator.handle(.begin)  // the first job goes on in the background
        for _ in 0..<8 { await Task.yield() }
        coordinator.handle(.finalize)
        await waitUntil { field.value.hasSuffix(" Second one.") }
        XCTAssertEqual(field.value, "Earlier dictation, already written. um first one (typed) Second one.",
                       "the second swapped while the first was still a draft")

        await waitUntil { !coordinator.hasBackgroundJobs && coordinator.state.isTerminal }
        XCTAssertEqual(field.value, "Earlier dictation, already written. First one. (typed) Second one.")
        XCTAssertEqual(field.highlights, [" First one."])
        XCTAssertEqual(coordinator.lastResult, " Second one.")
        XCTAssertTrue(previews.values.contains([.draft(" um first one"), .final(" First one.")]))
        XCTAssertTrue(previews.values.contains([.draft(" second one"), .final(" Second one.")]))
        XCTAssertFalse(coordinator.writingDraft)
    }

    func testKeptReasonArrivesWhileTheNextDictationIsStillRecording() async {
        let draft = FakeDraft(shows: .shown, replaces: false)
        draft.keptReason = "you were typing"
        let coordinator = DictationCoordinator(
            audioFactory: { DictationCoordinatorTests.FakeCapture() },
            transcription: Script([("first", "First.", 300_000_000)]),
            insertion: DraftingInserter(draft: draft), passwordFieldFocused: { false }
        )
        var reports: [DictationCoordinator.DetachedResult] = []
        coordinator.onDetachedResult = { reports.append($0) }
        coordinator.handle(.begin)
        for _ in 0..<8 { await Task.yield() }
        coordinator.handle(.finalize)
        await waitUntil { coordinator.writingDraft }
        coordinator.handle(.begin)
        await waitUntil { !reports.isEmpty }
        XCTAssertEqual(reports, [.draftNotice("Kept as heard: you were typing. Saved in History")])
        XCTAssertNil(coordinator.insertedNotice)
        coordinator.handle(.cancel)
    }

    /// The same words dictated twice: each dictation swaps its own copy.
    func testTheSameWordsTwiceAreSwappedByPlaceNotBySearch() async {
        let field = Field("")
        let script = Script([
            (heard: "ok", written: "OK,", delay: 300_000_000),
            (heard: " ok", written: " Okay.", delay: 10_000_000),
        ])
        let coordinator = DictationCoordinator(
            audioFactory: { DictationCoordinatorTests.FakeCapture() },
            transcription: script, insertion: field, passwordFieldFocused: { false }
        )
        coordinator.handle(.begin)
        for _ in 0..<8 { await Task.yield() }
        coordinator.handle(.finalize)
        await waitUntil { field.value == "ok" }
        coordinator.handle(.begin)
        for _ in 0..<8 { await Task.yield() }
        coordinator.handle(.finalize)
        await waitUntil { !coordinator.hasBackgroundJobs && coordinator.state.isTerminal && field.value.hasPrefix("OK") }
        XCTAssertEqual(field.value, "OK, Okay.")
    }

    /// The second dictation is heard while the first's draft is still going
    /// in: it waits for it, so the drafts stand in spoken order, and each
    /// still swaps only its own text.
    func testALaterDraftWaitsForTheEarlierOneToLand() async {
        let field = Field("Notes:")
        field.slow = [" first one"]
        let script = Script([
            (heard: " first one", written: " First one.", delay: 500_000_000),
            (heard: " second one", written: " Second one.", delay: 50_000_000),
        ])
        let coordinator = DictationCoordinator(
            audioFactory: { DictationCoordinatorTests.FakeCapture() },
            transcription: script, insertion: field, passwordFieldFocused: { false }
        )
        coordinator.handle(.begin)
        for _ in 0..<8 { await Task.yield() }
        coordinator.handle(.finalize)
        try? await Task.sleep(nanoseconds: 20_000_000)  // heard, still landing
        XCTAssertEqual(field.value, "Notes:")
        coordinator.handle(.begin)
        for _ in 0..<8 { await Task.yield() }
        coordinator.handle(.finalize)
        await waitUntil { field.value.contains("second") || field.value.contains("Second") }
        XCTAssertTrue(field.value.hasPrefix("Notes: first one"), field.value)
        await waitUntil { !coordinator.hasBackgroundJobs && coordinator.state.isTerminal && field.value.contains("First") }
        XCTAssertEqual(field.value, "Notes: First one. Second one.")
    }

    #if os(macOS)
    func testNewSelectionAfterStopDoesNotGetOverwritten() {
        let stop = PasteCheck.Reading(value: "keep my text", caret: 4, selectionLength: 0)
        let selected = PasteCheck.Reading(value: stop.value, caret: 5, selectionLength: 2)
        XCTAssertFalse(InsertionCoordinator.canInsert(stopped: stop, current: selected))
        XCTAssertFalse(InsertionCoordinator.canInsert(stopped: selected, current: nil))
        XCTAssertTrue(InsertionCoordinator.canInsert(stopped: selected, current: selected))
    }

    /// A single-line field 200 pt wide whose draft runs past its right edge:
    /// the underline stops at the edge, a line out of view gets none, and the
    /// spinner stays inside the field.
    func testMarksStayInsideTheField() {
        let field = CGRect(x: 100, y: 500, width: 200, height: 22)
        XCTAssertEqual(FieldDraft.clipped(CGRect(x: 250, y: 503, width: 180, height: 16), to: field),
                       CGRect(x: 250, y: 503, width: 50, height: 16))
        XCTAssertNil(FieldDraft.clipped(CGRect(x: 320, y: 503, width: 100, height: 16), to: field))
        XCTAssertNil(FieldDraft.clipped(CGRect(x: 120, y: 540, width: 100, height: 16), to: field))

        let pastEdge = FieldDraft.spinnerSpot(for: CGRect(x: 430, y: 503, width: 0, height: 16), in: field)
        XCTAssertEqual(pastEdge?.minX, 300 - DraftOverlaySize.spinner - 5)
        XCTAssertEqual(FieldDraft.spinnerSpot(for: CGRect(x: 150, y: 503, width: 0, height: 16), in: field)?.minX, 150)
        XCTAssertNil(FieldDraft.spinnerSpot(for: CGRect(x: 150, y: 560, width: 0, height: 16), in: field))
    }

    func testOnlyTextControlsCanIdentifyTheFieldAtStop() {
        for role: String? in [nil, "", "AXApplication", "AXWindow", "AXWebArea", "AXGroup", "AXScrollArea",
                              "AXUnknown", "AXButton", "AXStaticText", "AXSecureTextField"] {
            XCTAssertFalse(AXInserter.isTextControl(role), role ?? "missing role")
        }
        for role in ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"] {
            XCTAssertTrue(AXInserter.isTextControl(role), role)
        }
    }

    func testOnlyAnExplicitPasteCanAdoptAnUnidentifiedStopTarget() {
        let field = AXUIElementCreateApplication(42)
        let other = AXUIElementCreateApplication(73)
        var context = DictationContext(targetPID: 42)
        XCTAssertNil(AXInserter.focusRefusal(field, pid: 42, context: context, isDraft: false))
        context.recordingEndedAt = Date()
        XCTAssertEqual(AXInserter.focusRefusal(field, pid: 42, context: context, isDraft: false), .targetChanged)
        let capture = FocusedFieldCapture()
        context.focusedField = capture
        XCTAssertEqual(AXInserter.focusRefusal(field, pid: 42, context: context, isDraft: false), .targetChanged)
        XCTAssertEqual(AXInserter.focusRefusal(other, pid: 73, context: context, isDraft: false), .focusElsewhere)
        // A control can be identified even if the host exposes no text.
        capture.stoppedIn = (field, nil)
        XCTAssertNil(AXInserter.focusRefusal(field, pid: 42, context: context, isDraft: false))
        XCTAssertEqual(AXInserter.focusRefusal(other, pid: 42, context: context, isDraft: false), .focusElsewhere)
        XCTAssertEqual(AXInserter.focusRefusal(field, pid: 73, context: context, isDraft: true), .focusElsewhere)
    }

    func testWrittenTextFollowsFocusWithinTheStartingAppButDraftsStayPut() {
        let start = NSObject()
        let other = NSObject()
        let capture = FocusedFieldCapture()
        capture.set(start, surroundingText: nil)
        let context = DictationContext(targetPID: 42, focusedField: capture)

        XCTAssertEqual(AXInserter.focusRefusal(other, pid: 73, context: context, isDraft: false), .focusElsewhere)
        XCTAssertEqual(AXInserter.focusRefusal(other, pid: nil, context: context, isDraft: false), .focusElsewhere)
        XCTAssertNil(AXInserter.focusRefusal(other, pid: 42, context: context, isDraft: false))
        XCTAssertEqual(AXInserter.focusRefusal(other, pid: 42, context: context, isDraft: true), .focusElsewhere)
        XCTAssertNil(AXInserter.focusRefusal(start, pid: 42, context: context, isDraft: true))
    }

    /// A draft whose app is no longer in front goes nowhere, and leaves the
    /// user's clipboard as it was: its written text comes next.
    func testADraftForAnAppNoLongerInFrontLeavesTheClipboard() async throws {
        guard let front = NSWorkspace.shared.frontmostApplication else { throw XCTSkip("no frontmost app") }
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        defer {
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
        }
        pasteboard.clearContents()
        pasteboard.setString("the user's clipboard", forType: .string)
        let elsewhere = DictationContext(targetPID: front.processIdentifier + 100_000)

        let draft = await InsertionCoordinator().insertReportingTier("raw words", context: elsewhere,
                                                                     isDraft: true)
        XCTAssertEqual(draft.outcome, .frontmostChanged)
        XCTAssertEqual(pasteboard.string(forType: .string), "the user's clipboard")

        let written = await InsertionCoordinator().insertReportingTier("Written words.", context: elsewhere)
        XCTAssertEqual(written.outcome, .frontmostChanged)
        XCTAssertEqual(pasteboard.string(forType: .string), "Written words.")
    }

    /// A field that answers a range with its own frame (VS Code's search
    /// box) or with a block taller than a line gets no underline; a real
    /// wrapped draft keeps one per line, minus a line with no width.
    func testUnderlineOnlyOnTheText() {
        let field = CGRect(x: 50, y: 400, width: 270, height: 130)
        let character = CGRect(x: 58, y: 506, width: 8, height: 17)
        let lines = [CGRect(x: 58, y: 506, width: 240, height: 17), CGRect(x: 58, y: 488, width: 120, height: 17)]
        XCTAssertEqual(FieldDraft.onText(lines, character: character, field: field), lines)
        XCTAssertEqual(FieldDraft.onText(lines + [CGRect(x: 58, y: 470, width: 0, height: 17)],
                                         character: character, field: field), lines)

        XCTAssertEqual(FieldDraft.onText([field], character: character, field: field), [])
        XCTAssertEqual(FieldDraft.onText(lines, character: field, field: field), [])
        XCTAssertEqual(FieldDraft.onText(lines, character: field.insetBy(dx: 6, dy: 6), field: field), [])
        XCTAssertEqual(FieldDraft.onText([CGRect(x: 58, y: 470, width: 240, height: 53)],
                                         character: character, field: field), [])
        XCTAssertEqual(FieldDraft.onText(lines + [field.insetBy(dx: 1, dy: 1)], character: character, field: field), [])
        XCTAssertEqual(FieldDraft.onText(lines, character: CGRect(x: 58, y: 506, width: 0, height: 17), field: field), [])
    }
    #endif
}
