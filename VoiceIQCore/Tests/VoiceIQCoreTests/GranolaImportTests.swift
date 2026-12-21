import XCTest
@testable import VoiceIQCore

/// Importing Granola's account export (a ZIP of CSVs) into meetings. The
/// fixtures are synthetic; Fixtures/make_granola_export.py writes them.
final class GranolaImportTests: XCTestCase {
    private var root: URL!
    private var store: MeetingStore!

    private let planning = MeetingID(uuid: UUID(uuidString: "0b7e6d2a-1c3f-4e5a-9b8c-7d6e5f4a3b21")!)
    private let hiring = MeetingID(uuid: UUID(uuidString: "5f1a2b3c-4d5e-4f60-8a71-b2c3d4e5f607")!)
    private let customer = MeetingID(uuid: UUID(uuidString: "7c6b5a49-3827-4165-9f4e-3d2c1b0a9f8e")!)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("GranolaImportTests-\(UUID().uuidString)")
        store = MeetingStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "zip", subdirectory: "Fixtures"))
    }

    @MainActor
    private func importFixture() async throws -> GranolaImportReport {
        let plan = GranolaImport.plan(try GranolaImport.read(try fixture("granola-export")), store: store)
        return await GranolaImport.run(plan, store: store)
    }

    func testExportEscapesLeadingLineBreaksAndRestoresTitles() throws {
        let startedAt = Date(timeIntervalSince1970: 1_792_852_480)
        for prefix in ["\r", "\n", "\r\n"] {
            let title = prefix + "=1+1"
            _ = try store.create(meta: MeetingMeta(id: planning, startedAt: startedAt, status: .done, title: title))
            let csv = try GranolaCSV.export(store)
            let rows = try GranolaImport.csvRows(String(decoding: csv.data, as: UTF8.self))
            XCTAssertEqual(rows.last?.dropFirst(2).first, "'" + title, prefix.debugDescription)
            let parsed = try GranolaImport.csvExport([("meetings.csv", csv.data)])
            XCTAssertEqual(parsed.meetings.first?.title, title)
        }
    }

    @MainActor
    func testExportRestoresLeadingNewlinesInsideSummary() async throws {
        _ = try store.create(meta: MeetingMeta(id: planning, startedAt: Date(), status: .done))
        let notes = MeetingNotes(title: "Review", summary: "\n\n## Decisions\n\tKeep this here",
                                 decisions: ["Ship"], actions: [], notes: ["Check dates"], participants: ["Ada"])
        try store.save(notes: notes, id: planning)
        let csv = try GranolaCSV.export(store)
        let export = try GranolaImport.csvExport([("meetings.csv", csv.data)])
        let destination = MeetingStore(root: root.appendingPathComponent("restored"))
        let report = await GranolaImport.run(GranolaImport.plan(export, store: destination), store: destination)
        XCTAssertEqual(report.imported, 1)
        let id = try XCTUnwrap(destination.list().first?.id)
        XCTAssertEqual(try destination.loadNotes(id: id), notes)
    }

    func testExportKeepsTrailingCarriageReturnSeparateFromDecisions() throws {
        _ = try store.create(meta: MeetingMeta(id: planning, startedAt: Date(), status: .done))
        let notes = MeetingNotes(title: "Plan", summary: "Note\r", decisions: ["Ship"], actions: [], notes: [])
        try store.save(notes: notes, id: planning)
        let csv = try GranolaCSV.export(store)
        let export = try GranolaImport.csvExport([("meetings.csv", csv.data)])
        let meeting = try XCTUnwrap(export.meetings.first)
        XCTAssertEqual(GranolaImport.notes(meeting), notes)
    }

    @MainActor
    func testExportAllAsGranolaCSVIntoAnotherLibrary() async throws {
        let start = Date(timeIntervalSince1970: 1_792_852_480.125)
        let title = "=Atlas, \"Q1\" ☕"
        var meta = MeetingMeta(id: planning, startedAt: start, status: .done, speakerNames: ["s2": "Ada: Design"])
        meta.userTitle = title
        meta.calendarEvent = CalendarMeetings.Event(title: "Old title", attendees: ["Pat", "Jo"])
        _ = try store.create(meta: meta)
        var notes = MeetingNotes(title: "Old title", summary: "\t**Keep this**\n\n## Literal heading",
                                 sections: [NoteSection(title: "Next steps", items: ["Beta\n◦ Later"])],
                                 decisions: ["Ship"], actions: [ActionItem(text: "Call", owner: "Pat", deadline: "Friday")],
                                 notes: ["first", "\tsecond", "- check \"A,B\"\nagain"], participants: ["Pat"])
        try store.save(notes: notes, id: planning)
        let words = "Hello, \"Jo\"\nYou: still Ada"
        try store.save(transcript: [TranscriptSegment(speaker: "s2", text: words, chunkIndex: 0)], id: planning)
        _ = try store.create(meta: MeetingMeta(id: hiring, startedAt: start.addingTimeInterval(-60), status: .done))
        try store.save(transcript: [TranscriptSegment(speaker: "you", text: "Just audio notes", chunkIndex: 0)], id: hiring)
        _ = try store.create(meta: MeetingMeta(id: customer, startedAt: start.addingTimeInterval(-120)))

        let csv = try GranolaCSV.export(store)
        XCTAssertEqual(csv.count, 3)
        let rows = try GranolaImport.csvRows(String(decoding: csv.data, as: UTF8.self))
        XCTAssertEqual(rows.first, ["document_id", "user_email", "document_title", "workspace_name", "document_created", "summary", "notes", "transcript"])
        XCTAssertEqual(rows.map(\.count), [8, 8, 8, 8])
        let row = try XCTUnwrap(rows.dropFirst().first)
        let copy = MeetingID(uuid: try XCTUnwrap(UUID(uuidString: try XCTUnwrap(row.first))))
        XCTAssertNotEqual(copy, planning)
        XCTAssertEqual(Array(row.dropFirst().prefix(4)), ["", "'" + title, "VoiceiQ", "2026-10-24T14:34:40.125Z"])
        XCTAssertTrue(row.contains { $0.contains("## Participants\n- Pat\n- Jo") })
        XCTAssertEqual(try GranolaCSV.export(store).data, csv.data)
        XCTAssertEqual(rows.dropFirst(2).first?.last, "You: Just audio notes")

        let url = root.appendingPathComponent("meetings.csv")
        try csv.data.write(to: url)
        let destination = MeetingStore(root: root.appendingPathComponent("new"))
        let export = try GranolaImport.read(url)
        let local = GranolaImport.plan(export, store: store)
        XCTAssertFalse(local.recordsBaselines)
        XCTAssertEqual(local.skipped.count, 3)
        let report = await GranolaImport.run(GranolaImport.plan(export, store: destination), store: destination)
        XCTAssertEqual(report.imported, 3)
        XCTAssertTrue(report.skipped.isEmpty)
        let saved = try XCTUnwrap(destination.list().first)
        XCTAssertEqual(saved.id, copy)
        XCTAssertEqual(saved.startedAt.timeIntervalSince1970, start.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(saved.displayTitle(), title)
        notes.title = title
        notes.participants = ["Pat", "Jo"]
        XCTAssertEqual(try destination.loadNotes(id: copy), notes)
        XCTAssertEqual(try destination.loadTranscript(id: copy), [TranscriptSegment(speaker: "Ada: Design", text: words, chunkIndex: 0)])
        let second = try XCTUnwrap(destination.list().dropFirst().first)
        XCTAssertEqual(try destination.loadTranscript(id: second.id).first?.speaker, MeetingSpeaker.you)
        XCTAssertEqual(GranolaImport.plan(export, store: destination).unchanged.count, 3)
        _ = try destination.create(meta: meta)
        try destination.delete(id: copy)
        XCTAssertNotNil(destination.folder(for: planning))
        XCTAssertFalse(destination.deletedImports.contains(planning.uuid.uuidString))
    }

    @MainActor
    func testVoiceiQCSVProtectsOriginalOnFallbackAndUpgradesOlderReader() async throws {
        let header = "document_id,user_email,document_title,workspace_name,document_created,summary,notes,transcript\n"
        let row = "\(planning.uuid.uuidString),,Plan,VoiceiQ,2026-10-24T14:34:40Z,,,Ada: Hello"
        func read(_ row: String) throws -> GranolaExport {
            try GranolaImport.csvExport([("notes.csv", Data((header + row).utf8))])
        }
        _ = try store.create(meta: MeetingMeta(id: planning, startedAt: Date(), status: .done))
        let fallback = try read(row.replacingOccurrences(of: "Ada: Hello", with: "Edited without a label"))
        XCTAssertEqual(fallback.meetings.first?.source, "VoiceiQ")
        XCTAssertFalse(GranolaImport.plan(fallback, store: store).recordsBaselines)

        let destination = MeetingStore(root: root.appendingPathComponent("older"))
        let generic = try read(row.replacingOccurrences(of: "VoiceiQ", with: "Other"))
        _ = await GranolaImport.run(GranolaImport.plan(generic, store: destination), store: destination)
        let upgrade = GranolaImport.plan(try read(row), store: destination)
        let result = await GranolaImport.run(upgrade, store: destination)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(destination.list().first?.importedFrom, "VoiceiQ")
        XCTAssertEqual(try destination.loadTranscript(id: planning).first?.speaker, "Ada")
    }

    func testExportRefusesEmptyLibraryAndDamagedNotes() throws {
        XCTAssertThrowsError(try GranolaCSV.export(store))
        let folder = try store.create(meta: MeetingMeta(id: planning, startedAt: Date()))
        try Data("bad".utf8).write(to: folder.appendingPathComponent("notes.json"))
        XCTAssertThrowsError(try GranolaCSV.export(store))
    }

    func testReadsEveryMeetingAndReportsTheRowsItSkips() throws {
        let export = try GranolaImport.read(try fixture("granola-export"))
        XCTAssertEqual(export.meetings.map(\.id), [planning, hiring, customer])
        let first = export.meetings[0]
        XCTAssertEqual(first.title, "Atlas planning, Q1 ☕")
        XCTAssertEqual(first.createdAt.timeIntervalSince1970, 1_792_852_480.866, accuracy: 0.001)
        XCTAssertEqual(first.notes, "remember the \"beta\" badge\n- ask about SSO")
        XCTAssertEqual(export.meetings[2].createdAt.timeIntervalSince1970, 1_795_191_300)
        XCTAssertEqual(export.skipped.map(\.title), ["Bad date", "Empty note", "Hiring sync"])
        XCTAssertEqual(export.skipped.map(\.place), ["notes-1.csv, row 4", "notes-1.csv, row 5", "notes-2.csv, row 3"])
        XCTAssertEqual(export.skipped.map(\.reason), ["No readable date (not a date)", "No notes, summary or transcript",
                                                      "Appears earlier in the export"])
    }

    @MainActor
    func testImportedMeetingsAreFinishedMeetingsWithGranolasNotesInVoiceiQsShape() async throws {
        let report = try await importFixture()
        XCTAssertEqual(report.imported, 3)
        XCTAssertEqual(report.skipped.count, 3)

        let listed = store.list()
        XCTAssertEqual(listed.map(\.id), [customer, planning, hiring])
        let meta = try XCTUnwrap(listed.first { $0.id == planning })
        XCTAssertEqual(meta.status, .done)
        XCTAssertEqual(meta.title, "Atlas planning, Q1 ☕")
        XCTAssertEqual(meta.importedFrom, "Granola")
        XCTAssertEqual(meta.startedAt.timeIntervalSince1970, 1_792_852_480.866, accuracy: 0.001)

        let notes = try store.loadNotes(id: planning)
        XCTAssertEqual(notes.summary, "Quarterly planning for the Atlas launch.")
        XCTAssertEqual(notes.sections, [NoteSection(title: "Launch scope", items: [
            "Ship the beta to 50 design partners\n◦ Start with the three pilot teams", "Keep pricing out of v1",
        ])])
        XCTAssertEqual(notes.decisions, ["Launch date is 14 March"])
        XCTAssertEqual(notes.actions, [ActionItem(text: "Priya: send the partner list by Friday"), ActionItem(text: "Book the launch review")])
        XCTAssertEqual(notes.notes, ["remember the \"beta\" badge", "ask about SSO"])
        XCTAssertEqual(try store.loadTranscript(id: planning), [
            TranscriptSegment(speaker: MeetingSpeaker.you, text: "Shall we start with scope?", chunkIndex: 0),
            TranscriptSegment(speaker: "s1", text: "Yes, scope first.\nThe beta goes to fifty partners.", chunkIndex: 0),
        ])

        // Bold lines as headings, an overview as the summary, numbered next steps as actions, no labels in the transcript.
        let call = try store.loadNotes(id: customer)
        XCTAssertEqual(call.summary, "They want exports.")
        XCTAssertNil(call.sections)
        XCTAssertEqual(call.actions, [ActionItem(text: "Send the API docs")])
        XCTAssertEqual(try store.loadTranscript(id: customer), [
            TranscriptSegment(speaker: GranolaImport.unlabeledSpeaker, text: "Thanks for joining. We mostly use spreadsheets today.", chunkIndex: 0),
        ])

        // Typed notes only: no transcript, and the meeting still exports.
        XCTAssertEqual(try store.loadNotes(id: hiring).notes, ["Candidate pipeline looks healthy"])
        XCTAssertThrowsError(try store.loadTranscript(id: hiring))
        let markdown = try store.markdown(id: hiring, parts: .notes)
        XCTAssertTrue(markdown.contains("Imported from Granola"))
        XCTAssertFalse(markdown.contains("0 seconds"))
    }

    @MainActor
    func testImportedMeetingsSyncAndAreReadableByCodingAgents() async throws {
        _ = try await importFixture()
        XCTAssertEqual(Set(store.pendingUploads()), [planning, hiring, customer])
        XCTAssertEqual(store.synced(id: planning)?.meta.importedFrom, "Granola")

        let agent = try AgentLibrary(history: nil, meetings: store).meeting(planning.uuid.uuidString)
        XCTAssertEqual(agent.meeting.title, "Atlas planning, Q1 ☕")
        XCTAssertEqual(agent.notes?.decisions, ["Launch date is 14 March"])
        XCTAssertEqual(agent.transcript.map(\.speaker), ["You", "Speaker 1"])
    }

    @MainActor
    func testImportingTheSameExportAgainChangesNothing() async throws {
        _ = try await importFixture()
        try store.save(notes: MeetingNotes(title: "Edited here", summary: "Mine", decisions: [], actions: [], notes: []), id: planning)

        let plan = GranolaImport.plan(try GranolaImport.read(try fixture("granola-export")), store: store)
        XCTAssertTrue(plan.new.isEmpty)
        XCTAssertTrue(plan.updated.isEmpty)
        XCTAssertEqual(Set(plan.unchanged.map(\.id)), [planning, hiring, customer])
        let report = await GranolaImport.run(plan, store: store)
        XCTAssertEqual([report.imported, report.updated, report.unchanged], [0, 0, 3])
        XCTAssertEqual(store.list().count, 3)
        XCTAssertEqual(try store.loadNotes(id: planning).summary, "Mine")
    }

    /// A newer export: one meeting more, and two changed in Granola. Granola's
    /// changes come across except where the user changed the same part here,
    /// and the user's title, folder and speaker names stay.
    @MainActor
    func testANewerExportBringsNewMeetingsAndGranolasChangesButKeepsEditsMadeHere() async throws {
        _ = try await importFixture()
        try store.renameMeeting(id: planning, title: "My planning")
        let folder = try store.createFolder(named: "Launch")
        try store.setMeeting(planning, inFolder: folder.id, true)
        try store.renameSpeaker(id: planning, label: "s1", name: "Priya")
        try store.renameSpeaker(id: planning, label: "s1", name: "")
        try store.renameSpeaker(id: planning, label: "you", name: "Sam")
        let edited = try XCTUnwrap(store.loadTranscript(id: customer).first)
        try store.editTranscriptSegment(edited.id, text: "Fixed by hand.", meeting: customer)

        var export = try GranolaImport.read(try fixture("granola-export"))
        export.meetings[0].summary = "Planning, revised in Granola.\n## Decisions\n- Launch date is 21 March"
        export.meetings[0].title = "Atlas planning, renamed in Granola"
        export.meetings[2].transcript = "Them: A newer transcript."
        var later = export.meetings[1]
        later.documentID = "9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d"
        later.title = "Retro"
        later.createdAt = Date(timeIntervalSince1970: 1_796_000_000)
        export.meetings.append(later)

        let plan = GranolaImport.plan(export, store: store)
        XCTAssertEqual(plan.new.map(\.title), ["Retro"])
        XCTAssertEqual(plan.updated.map(\.id), [planning])
        XCTAssertEqual(Set(plan.unchanged.map(\.id)), [hiring, customer])
        let report = await GranolaImport.run(plan, store: store)
        XCTAssertEqual([report.imported, report.updated, report.unchanged], [1, 1, 2])
        XCTAssertEqual(store.list().count, 4)

        let notes = try store.loadNotes(id: planning)
        XCTAssertEqual(notes.summary, "Planning, revised in Granola.")
        XCTAssertEqual(notes.decisions, ["Launch date is 21 March"])
        let meta = try XCTUnwrap(store.list().first { $0.id == planning })
        XCTAssertEqual(meta.displayTitle(notes: notes), "My planning")
        XCTAssertEqual(meta.speakerNames["you"], "Sam")
        XCTAssertEqual(store.folderIDs(of: planning), [folder.id])
        XCTAssertEqual(try store.loadTranscript(id: customer).first?.text, "Fixed by hand.")

        // The same newer export again: nothing left to do, the user's edit still stays.
        let again = GranolaImport.plan(export, store: store)
        XCTAssertEqual([again.new.count, again.updated.count, again.unchanged.count], [0, 0, 4])
        _ = await GranolaImport.run(again, store: store)
        XCTAssertEqual(try store.loadTranscript(id: customer).first?.text, "Fixed by hand.")

        // A later change in Granola to a part never edited here still comes across.
        export.meetings[1].notes = "Two offers out"
        let third = GranolaImport.plan(export, store: store)
        XCTAssertEqual(third.updated.map(\.id), [hiring])
        _ = await GranolaImport.run(third, store: store)
        XCTAssertEqual(try store.loadNotes(id: hiring).notes, ["Two offers out"])

        // Ids saved for repeated turns, as Redo notes saves them, are not an edit.
        var withIDs = try store.loadStoredTranscript(id: planning)
        withIDs[0].savedID = withIDs[0].id
        try store.save(transcript: withIDs, id: planning)

        // A transcript removed in Granola goes here too, and one added back later still comes across.
        export.meetings[0].transcript = ""
        _ = await GranolaImport.run(GranolaImport.plan(export, store: store), store: store)
        XCTAssertEqual(try store.loadTranscript(id: planning), [])
        export.meetings[0].transcript = "Me: Back again."
        let fifth = GranolaImport.plan(export, store: store)
        XCTAssertEqual(fifth.updated.map(\.id), [planning])
        _ = await GranolaImport.run(fifth, store: store)
        XCTAssertEqual(try store.loadTranscript(id: planning).map(\.text), ["Back again."])
    }

    /// Granola's speakers are numbered by first appearance, so a newer
    /// transcript could move a name given here onto someone else: with a
    /// speaker named, the transcript stays as it is.
    @MainActor
    func testATranscriptWithSpeakersNamedHereIsNotReplaced() async throws {
        _ = try await importFixture()
        try store.renameSpeaker(id: planning, label: "s1", name: "Priya")
        var export = try GranolaImport.read(try fixture("granola-export"))
        export.meetings[0].transcript = "Speaker B: I go first now.\nSpeaker A: Then me."
        let plan = GranolaImport.plan(export, store: store)
        XCTAssertTrue(plan.updated.isEmpty)
        _ = await GranolaImport.run(plan, store: store)
        XCTAssertEqual(try store.loadTranscript(id: planning).first?.text, "Shall we start with scope?")
    }

    /// Imported before baselines were kept: a part that differs from the
    /// export may be the user's edit, so it stays.
    @MainActor
    func testAMeetingImportedBeforeBaselinesKeepsWhatItHas() async throws {
        _ = try await importFixture()
        var meta = try XCTUnwrap(store.list().first { $0.id == planning })
        meta.importBaseline = nil
        try store.save(meta: meta)

        var export = try GranolaImport.read(try fixture("granola-export"))
        export.meetings[0].summary = "Changed in Granola."
        let plan = GranolaImport.plan(export, store: store)
        XCTAssertTrue(plan.updated.isEmpty)
        XCTAssertTrue(plan.recordsBaselines, "the import must be able to run to save the baseline")
        _ = await GranolaImport.run(plan, store: store)
        XCTAssertEqual(try store.loadNotes(id: planning).summary, "Quarterly planning for the Atlas launch.")
        XCTAssertNotNil(store.list().first { $0.id == planning }?.importBaseline)
        XCTAssertFalse(GranolaImport.plan(export, store: store).recordsBaselines)
    }

    /// A row without a document id is known by when it was created, so a
    /// title changed in Granola updates it instead of making a second one.
    @MainActor
    func testARowWithoutAnIDRenamedInGranolaIsTheSameMeeting() async throws {
        func export(_ title: String) throws -> GranolaExport {
            try GranolaImport.csvExport([("notes.csv", Data("""
                document_title,document_created,summary,notes,transcript
                \(title),2026-10-02T09:30:00.250Z,Weekly sync notes.,,

                """.utf8))])
        }
        let first = await GranolaImport.run(GranolaImport.plan(try export("Weekly sync"), store: store), store: store)
        XCTAssertEqual(first.imported, 1)

        let plan = GranolaImport.plan(try export("Team weekly"), store: store)
        XCTAssertTrue(plan.new.isEmpty)
        XCTAssertEqual(plan.updated.count, 1)
        _ = await GranolaImport.run(plan, store: store)
        XCTAssertEqual(store.list().map { $0.displayTitle(notes: try? store.loadNotes(id: $0.id)) }, ["Team weekly"])
    }

    /// Two rows without an id from the same moment are two meetings when
    /// their titles differ, and one when the row is simply repeated.
    func testRowsWithoutAnIDFromTheSameMomentAreToldApartByTitle() throws {
        let export = try GranolaImport.csvExport([("notes.csv", Data("""
            document_title,document_created,summary,notes,transcript
            Standup,2026-10-02,First.,,
            Retro,2026-10-02,Second.,,
            Standup,2026-10-02,First.,,

            """.utf8))])
        XCTAssertEqual(export.meetings.map(\.title), ["Standup", "Retro"])
        XCTAssertEqual(Set(export.meetings.map(\.id)).count, 2)
        XCTAssertEqual(export.skipped.map(\.reason), ["Appears earlier in the export"])
    }

    /// Imported by 0.8.0, whose fingerprint for a row without an id had the
    /// title in it: still found, not imported a second time.
    @MainActor
    func testARowWithoutAnIDImportedBy080IsStillFound() async throws {
        let csv = "document_title,document_created,summary,notes,transcript\nWeekly sync,2026-10-02T09:30:00.250Z,Weekly sync notes.,,\n"
        var old = try GranolaImport.csvExport([("notes.csv", Data(csv.utf8))])
        old.meetings[0].documentID = "Weekly sync|2026-10-02T09:30:00.250Z"
        old.meetings[0].legacyDocumentID = nil
        _ = await GranolaImport.run(GranolaImport.plan(old, store: store), store: store)

        let plan = GranolaImport.plan(try GranolaImport.csvExport([("notes.csv", Data(csv.utf8))]), store: store)
        XCTAssertTrue(plan.new.isEmpty)
        XCTAssertEqual(plan.unchanged.map(\.id), old.meetings.map(\.id))
    }

    @MainActor
    func testDeletedImportIDsSurviveTheTripThroughICloud() {
        let ids: Set<String> = [planning.uuid.uuidString, hiring.uuid.uuidString]
        XCTAssertEqual(MeetingFolderSync.decodeIDs(MeetingFolderSync.encodeIDs(ids)), ids)
        XCTAssertNil(MeetingFolderSync.decodeIDs(Data(count: 17)))
    }

    @MainActor
    func testAMeetingDeletedHereIsNotBroughtBack() async throws {
        _ = try await importFixture()
        try store.delete(id: hiring)
        // As after iCloud confirmed the delete and dropped it from its queue.
        store.pendingDeletes = []
        // Deleted on another device, as iCloud delivers it.
        store.deleteFromCloud(id: customer, deletedThere: true)

        let plan = GranolaImport.plan(try GranolaImport.read(try fixture("granola-export")), store: store)
        XCTAssertTrue(plan.new.isEmpty)
        XCTAssertEqual(plan.skipped.suffix(2).map(\.title), ["Hiring sync", "Customer call, Northwind"])
        XCTAssertEqual(plan.skipped.last?.reason, "You deleted it in VoiceiQ")
    }

    /// A file without the transcript column says nothing about transcripts:
    /// the ones here stay, and a later full export still updates them.
    @MainActor
    func testAFileWithoutTheTranscriptColumnLeavesTranscriptsAlone() async throws {
        _ = try await importFixture()
        let csv = """
            document_id,document_title,document_created,summary,notes
            0b7e6d2a-1c3f-4e5a-9b8c-7d6e5f4a3b21,Atlas planning,2026-10-25T12:34:40.866Z,Revised.,

            """
        let partial = try GranolaImport.csvExport([("notes.csv", Data(csv.utf8))])
        XCTAssertEqual(partial.meetings.map(\.id), [planning])
        _ = await GranolaImport.run(GranolaImport.plan(partial, store: store), store: store)
        XCTAssertEqual(try store.loadNotes(id: planning).summary, "Revised.")
        XCTAssertEqual(try store.loadTranscript(id: planning).count, 2)

        var full = try GranolaImport.read(try fixture("granola-export"))
        full.meetings[0].transcript = "Me: Newer."
        _ = await GranolaImport.run(GranolaImport.plan(full, store: store), store: store)
        XCTAssertEqual(try store.loadTranscript(id: planning).map(\.text), ["Newer."])
    }

    /// An update stopped after writing Granola's notes, before meta.json:
    /// the next import finishes it rather than taking the notes for an edit.
    @MainActor
    func testAnUpdateCutShortIsFinishedByTheNextImport() async throws {
        _ = try await importFixture()
        var export = try GranolaImport.read(try fixture("granola-export"))
        export.meetings[0].title = "Atlas launch"
        export.meetings[0].summary = "Revised in Granola."
        try store.save(notes: try XCTUnwrap(GranolaImport.notes(export.meetings[0])), id: planning)

        let plan = GranolaImport.plan(export, store: store)
        XCTAssertEqual(plan.updated.map(\.id), [planning])
        _ = await GranolaImport.run(plan, store: store)
        let meta = try XCTUnwrap(store.list().first { $0.id == planning })
        XCTAssertEqual(meta.title, "Atlas launch")

        export.meetings[0].summary = "Revised again."
        XCTAssertEqual(GranolaImport.plan(export, store: store).updated.map(\.id), [planning])
    }

    /// Deleted after the preview was made, before Import was clicked.
    @MainActor
    func testAMeetingDeletedAfterThePreviewIsNotBroughtBack() async throws {
        _ = try await importFixture()
        var export = try GranolaImport.read(try fixture("granola-export"))
        export.meetings[1].notes = "Changed in Granola"
        let plan = GranolaImport.plan(export, store: store)
        XCTAssertEqual(plan.updated.map(\.id), [hiring])
        try store.delete(id: hiring)
        try store.delete(id: customer)

        let report = await GranolaImport.run(plan, store: store)
        XCTAssertEqual([report.imported, report.updated], [0, 0])
        XCTAssertEqual(store.list().map(\.id), [planning])
        XCTAssertEqual(report.skipped.last?.title, "Hiring sync")
        XCTAssertEqual(report.skipped.last?.reason, "You deleted it in VoiceiQ")
    }

    func testFilesThatAreNotAGranolaExportAreRefusedWithAReason() throws {
        XCTAssertThrowsError(try GranolaImport.read(try fixture("not-granola"))) { error in
            XCTAssertEqual(error as? GranolaImportError, .unreadable("This ZIP has no CSV or Markdown file in it. Choose the ZIP from Granola's export email."))
        }
        XCTAssertThrowsError(try GranolaImport.read(zip: Data("not a zip at all, just text".utf8))) { error in
            XCTAssertEqual(error as? GranolaImportError, .unreadable("This isn't a ZIP file. Choose the ZIP from Granola's export email."))
        }
        XCTAssertThrowsError(try GranolaImport.csvExport([("other.csv", Data("name,email\nAda,ada@example.test\n".utf8))])) { error in
            XCTAssertEqual((error as? GranolaImportError)?.errorDescription?.hasPrefix("other.csv doesn't have Granola's columns"), true)
        }
    }

    func testADamagedZipIsRefusedRatherThanHalfRead() throws {
        var data = try Data(contentsOf: try fixture("granola-export"))
        // Inside the first CSV's compressed bytes, past its 30-byte local header and name.
        let start = try XCTUnwrap(data.range(of: Data("granola-export/notes-1.csv".utf8))).upperBound
        data[start + 40] ^= 0xFF
        XCTAssertThrowsError(try GranolaImport.read(zip: data)) { error in
            XCTAssertTrue((error as? GranolaImportError)?.errorDescription?.hasPrefix("This ZIP is damaged") == true, "\(error)")
        }
    }

    func testCSVQuotingSurvivesCommasQuotesAndLineBreaks() throws {
        let rows = try GranolaImport.csvRows("\u{FEFF}a,b\r\n\"x, \"\"y\"\"\",\"line 1\nline 2\"\r\n")
        XCTAssertEqual(rows, [["a", "b"], ["x, \"y\"", "line 1\nline 2"]])
        XCTAssertThrowsError(try GranolaImport.csvRows("a,\"never closed\n"))
    }

    /// Every imported meeting keeps these digests. If a change to the notes
    /// or transcript models, or to their encoding, moves them, each one would
    /// look edited here and stop taking Granola's changes: such a change needs
    /// a migration of `importBaseline`.
    func testBaselineDigestsStayTheSame() throws {
        let meeting = try GranolaImport.read(try fixture("granola-export")).meetings[0]
        XCTAssertEqual(GranolaImport.baseline(meeting), ImportBaseline(notes: "68240ca444747d63c7ecad09ff0bf01b",
                                                                       transcript: "c68e4ff95836919ca59b7b263268a402"))
    }

    func testANonUUIDDocumentIDAlwaysMapsToTheSameMeeting() {
        let id = GranolaImport.meetingID(documentID: "not-a-uuid")
        XCTAssertEqual(id, GranolaImport.meetingID(documentID: "not-a-uuid"))
        XCTAssertNotEqual(id, GranolaImport.meetingID(documentID: "not-a-uuid-2"))
    }
}
