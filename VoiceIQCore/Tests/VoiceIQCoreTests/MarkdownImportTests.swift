import XCTest
@testable import VoiceIQCore

/// Importing a meeting's notes and transcript from a Markdown or text file.
/// The fixtures in Fixtures/markdown copy the layout of each app's file
/// with made-up meetings; no real notes are committed.
final class MarkdownImportTests: XCTestCase {
    private var root: URL!
    private var store: MeetingStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MarkdownImportTests-\(UUID().uuidString)")
        store = MeetingStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func fixture(_ name: String) throws -> URL {
        let folder = try XCTUnwrap(Bundle.module.url(forResource: "markdown", withExtension: nil, subdirectory: "Fixtures"))
        return folder.appendingPathComponent(name)
    }

    @MainActor
    private func importFiles(_ urls: [URL]) async throws -> GranolaImportReport {
        await GranolaImport.run(GranolaImport.plan(try GranolaImport.read(urls), store: store), store: store)
    }

    private func day(_ date: Date) -> [Int?] {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return [parts.year, parts.month, parts.day, parts.hour, parts.minute]
    }

    /// Granola's Markdown: the summary's sections, decisions and next steps
    /// with their owners; the title, date and participants from the header
    /// and footer, which leave the notes; the Me/Them transcript.
    @MainActor
    func testGranolasMarkdownPutsEachPartInItsPlace() async throws {
        let report = try await importFiles([try fixture("granola-notes.md")])
        XCTAssertEqual(report.imported, 1)
        let id = MeetingID(uuid: UUID(uuidString: "4f0c2a61-9b3e-4d1a-8e57-2c6b9d0a1f34")!)
        let meta = try XCTUnwrap(store.list().first)
        XCTAssertEqual(meta.id, id)
        XCTAssertEqual(meta.title, "Harbour launch review with Lena")
        XCTAssertEqual(meta.importedFrom, "Granola")
        XCTAssertEqual(day(meta.startedAt), [2026, 11, 17, 0, 0])
        // Only the day was given: no "12:00 AM" under the title, in the list or in an export.
        XCTAssertEqual(meta.whenText, meta.startedAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
        XCTAssertNil(meta.timeText)
        let exported = try store.markdown(id: id, parts: .notes).components(separatedBy: "\n")
        XCTAssertEqual(exported[2], meta.startedAt.formatted(date: .long, time: .omitted))

        let notes = try store.loadNotes(id: id)
        XCTAssertEqual(notes.summary, "Imported from Granola.")
        XCTAssertEqual(notes.sections, [
            NoteSection(title: "Launch Readiness", items: [
                "Beta build passed the store checks\n◦ Two crash fixes still waiting on review\n◦ Release notes drafted, not yet translated",
                "Support team briefed on the new pricing page",
            ]),
            NoteSection(title: "Open Risks", items: ["Payment provider sandbox is flaky\n◦ Retry logic covers most failures"]),
        ])
        XCTAssertEqual(notes.decisions, ["Launch moves to the first week of December"])
        XCTAssertEqual(notes.actions, [ActionItem(text: "Send the final checklist to the store team", owner: "Lena"),
                                       ActionItem(text: "Book the go/no-go call", owner: "Omar"),
                                       ActionItem(text: "Translate the release notes")])
        XCTAssertEqual(notes.participants, ["Omar Haddad", "Lena Fischer"])
        XCTAssertEqual(try store.loadTranscript(id: id), [
            TranscriptSegment(speaker: "s1", text: "Morning. Can you hear me?", chunkIndex: 0),
            TranscriptSegment(speaker: MeetingSpeaker.you, text: "Loud and clear.", chunkIndex: 0),
            TranscriptSegment(speaker: "s1", text: "Great. Let's start with the beta build.\nIt passed the store checks yesterday.", chunkIndex: 0),
            TranscriptSegment(speaker: MeetingSpeaker.you, text: "Good. What about the payment sandbox?", chunkIndex: 0),
            TranscriptSegment(speaker: "s1", text: "Still flaky, but the retries cover it.", chunkIndex: 0),
        ])
    }

    /// Each app's layout: where its title, date, people, summary, action
    /// items and speakers are.
    func testOtherAppsLayoutsAreReadToo() throws {
        struct Expected {
            var file, title, source: String
            var day: [Int?]
            var summary: String
            var actions: [ActionItem]
            var speakers: [String]
            var participants: [String]
        }
        let cases = [
            Expected(file: "otter-transcript.txt", title: "Weekly product sync", source: "Otter", day: [2026, 11, 30, 10, 0],
                     summary: "Imported from Otter.", actions: [],
                     speakers: ["Priya Natarajan", "Tom Becker", "Priya Natarajan", "Tom Becker"],
                     participants: ["Priya Natarajan", "Tom Becker"]),
            Expected(file: "fireflies-notes.md", title: "Vendor onboarding call", source: "Fireflies", day: [2026, 11, 24, 15, 30],
                     summary: "• Agreed the integration starts with read-only access.\n• The vendor needs a sandbox tenant before Friday.",
                     actions: [ActionItem(text: "Create the sandbox tenant", owner: "Ada Lovelace"),
                               ActionItem(text: "Share the API scopes", owner: "Ada Lovelace"),
                               ActionItem(text: "Review the data processing addendum", owner: "Grace Hopper")],
                     speakers: ["Ada Lovelace", "Grace Hopper", "Ada Lovelace"],
                     participants: ["ada@example.test", "Grace Hopper"]),
            Expected(file: "google-meet-notes.md", title: "Roadmap planning", source: "Google Meet", day: [2026, 11, 19, 0, 0],
                     summary: "Sofia and Ben agreed to move the search rewrite to the first quarter.",
                     actions: [ActionItem(text: "Index estimate: Write up the six week plan.", owner: "Ben Okafor"),
                               ActionItem(text: "Hiring: Post the backend role.", owner: "Sofia Alvarez")],
                     speakers: ["Sofia Alvarez", "Ben Okafor", "Sofia Alvarez", "Ben Okafor"],
                     participants: ["Sofia Alvarez", "Ben Okafor"]),
            Expected(file: "obsidian-note.md", title: "Pricing workshop", source: "Markdown", day: [2026, 11, 12, 14, 0],
                     summary: "Short session on the new pricing tiers.", actions: [], speakers: [],
                     participants: ["Noor Khan", "Ilya Petrov"]),
        ]
        for expected in cases {
            let export = try GranolaImport.read(try fixture(expected.file))
            XCTAssertEqual(export.skipped, [], expected.file)
            let meeting = try XCTUnwrap(export.meetings.first, expected.file)
            XCTAssertEqual(meeting.title, expected.title, expected.file)
            XCTAssertEqual(meeting.source, expected.source, expected.file)
            XCTAssertEqual(day(meeting.createdAt), expected.day, expected.file)
            let notes = try XCTUnwrap(GranolaImport.notes(meeting), expected.file)
            XCTAssertEqual(notes.summary, expected.summary, expected.file)
            XCTAssertEqual(notes.actions, expected.actions, expected.file)
            XCTAssertEqual(notes.participants, expected.participants, expected.file)
            let transcript = GranolaImport.transcript(meeting.transcript, participants: meeting.participants)
            XCTAssertEqual(transcript.map(\.speaker), expected.speakers, expected.file)
            // Header and footer lines never land in the notes.
            let shown = ([notes.summary] + (notes.sections ?? []).flatMap { [$0.title] + $0.items }).joined(separator: "\n")
            for leak in ["Date:", "Participants:", "Invited", "http", "SPEAKERS", "Notes by Gemini", "---"] {
                XCTAssertFalse(shown.contains(leak), "\(expected.file): \(leak)")
            }
        }
        // Typed notes and a section, from the front matter's note.
        let note = try XCTUnwrap(GranolaImport.notes(try GranolaImport.read(try fixture("obsidian-note.md")).meetings[0]))
        XCTAssertEqual(note.sections, [NoteSection(title: "Tiers", items: ["Keep three tiers", "Rename \"Pro\" to \"Team\""])])
        XCTAssertEqual(note.notes, ["ask finance about annual discounts"])
    }

    /// Zoom's summary and its WebVTT transcript, two files of one meeting,
    /// import as one meeting with both.
    func testANotesFileAndATranscriptFileOfOneMeetingBecomeOne() throws {
        let export = try GranolaImport.read([try fixture("zoom-summary.md"), try fixture("Design review 2026-11-20.vtt")])
        XCTAssertEqual(export.skipped, [])
        let meeting = try XCTUnwrap(export.meetings.first)
        XCTAssertEqual(export.meetings.count, 1)
        XCTAssertEqual(meeting.title, "Design review")
        XCTAssertEqual(meeting.source, "Zoom")
        XCTAssertEqual(day(meeting.createdAt), [2026, 11, 20, 0, 0])
        XCTAssertEqual(GranolaImport.notes(meeting)?.summary,
                       "The team reviewed the new settings layout and agreed to ship the compact variant.")
        XCTAssertEqual(GranolaImport.transcript(meeting.transcript), [
            TranscriptSegment(speaker: "Mateo Rossi", text: "Can everyone see my screen?", chunkIndex: 0),
            TranscriptSegment(speaker: "Aiko Tanaka", text: "Yes, the compact one.", chunkIndex: 0),
            TranscriptSegment(speaker: "Mateo Rossi", text: "Good, that's the variant we tested.", chunkIndex: 0),
        ])
    }

    /// The same file again, or under another name, changes nothing; a newer
    /// version of it updates the meeting instead of adding a second.
    @MainActor
    func testImportingTheSameMeetingAgainMakesNoDuplicate() async throws {
        let original = try fixture("otter-transcript.txt")
        _ = try await importFiles([original])
        let again = try await importFiles([original])
        XCTAssertEqual([again.imported, again.updated, again.unchanged], [0, 0, 1])

        let text = try String(contentsOf: original, encoding: .utf8)
        let copy = root.deletingLastPathComponent().appendingPathComponent("sync-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: copy) }
        try text.replacingOccurrences(of: "I'll have it by Thursday.", with: "I'll have it by Friday.")
            .write(to: copy, atomically: true, encoding: .utf8)
        let newer = try await importFiles([copy])
        XCTAssertEqual([newer.imported, newer.updated], [0, 1])
        let meetings = store.list()
        XCTAssertEqual(meetings.count, 1)
        XCTAssertEqual(try store.loadTranscript(id: meetings[0].id).last?.text, "I'll have it by Friday.")
    }

    /// The notes file first and the transcript file later make the same
    /// meeting as both at once, attendees included.
    @MainActor
    func testATranscriptFileImportedAfterItsNotesAddsItsParticipants() async throws {
        let folder = root.deletingLastPathComponent().appendingPathComponent("pair-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = folder.appendingPathComponent("notes.md"), words = folder.appendingPathComponent("words.md")
        try "# Sync\n\nNov 20, 2026\n\n- Ship it\n".write(to: notes, atomically: true, encoding: .utf8)
        try "# Sync\n\nNov 20, 2026\nParticipants: Ada Lovelace, Bob Smith\n\n## Transcript\nAda Lovelace: Hi.\nBob Smith: Hello.\n"
            .write(to: words, atomically: true, encoding: .utf8)
        _ = try await importFiles([notes])
        let report = try await importFiles([words])
        XCTAssertEqual([report.imported, report.updated], [0, 1])
        let id = try XCTUnwrap(store.list().first?.id)
        XCTAssertEqual(store.list().count, 1)
        XCTAssertEqual(try store.loadNotes(id: id).summary, "• Ship it")
        XCTAssertEqual(try store.loadNotes(id: id).participants, ["Ada Lovelace", "Bob Smith"])
        XCTAssertEqual(try store.loadTranscript(id: id).map(\.speaker), ["Ada Lovelace", "Bob Smith"])
        // Nothing more on a third import, and the notes still take a newer notes file.
        let again = try await importFiles([words])
        XCTAssertEqual([again.imported, again.updated], [0, 0])
        try "# Sync\n\nNov 20, 2026\n\n- Ship it on Friday\n".write(to: notes, atomically: true, encoding: .utf8)
        let newer = try await importFiles([notes])
        XCTAssertEqual(newer.updated, 1)
        XCTAssertEqual(try store.loadNotes(id: id).summary, "• Ship it on Friday")
        XCTAssertEqual(try store.loadNotes(id: id).participants, ["Ada Lovelace", "Bob Smith"])
        // And it settles: the same files again change nothing.
        let settled = try await importFiles([notes, words])
        XCTAssertEqual([settled.imported, settled.updated, settled.unchanged], [0, 0, 1])
        // A transcript file naming fewer people doesn't take anyone away.
        try "# Sync\n\nNov 20, 2026\nParticipants: Ada Lovelace\n\n## Transcript\nAda Lovelace: Hi.\nBob Smith: Hello.\n"
            .write(to: words, atomically: true, encoding: .utf8)
        _ = try await importFiles([words])
        XCTAssertEqual(try store.loadNotes(id: id).participants, ["Ada Lovelace", "Bob Smith"])
    }

    /// A transcript, then attendees for a meeting with no notes yet (under
    /// another casing of its title), then its notes: each arrives.
    @MainActor
    func testAttendeesForAMeetingWithoutNotesLeaveItsNotesFileWelcome() async throws {
        let folder = root.deletingLastPathComponent().appendingPathComponent("trio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let captions = folder.appendingPathComponent("design review 2026-11-20.vtt")
        let attended = folder.appendingPathComponent("attended.md"), notes = folder.appendingPathComponent("notes.md")
        try "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n<v Ada>Hi.\n".write(to: captions, atomically: true, encoding: .utf8)
        try "# Design Review\n\nNov 20, 2026\nParticipants: Ada Lovelace, Bob Smith\n\n## Transcript\nAda: Hi.\n"
            .write(to: attended, atomically: true, encoding: .utf8)
        try "# Design Review\n\nNov 20, 2026\n\n- Ship the compact layout\n".write(to: notes, atomically: true, encoding: .utf8)
        _ = try await importFiles([captions])
        _ = try await importFiles([attended])
        let id = try XCTUnwrap(store.list().first?.id)
        XCTAssertEqual(try store.loadNotes(id: id).participants, ["Ada Lovelace", "Bob Smith"])
        let report = try await importFiles([notes])
        XCTAssertEqual([report.imported, report.updated], [0, 1])
        XCTAssertEqual(store.list().count, 1)
        XCTAssertEqual(try store.loadNotes(id: id).summary, "• Ship the compact layout")
        XCTAssertEqual(try store.loadNotes(id: id).participants, ["Ada Lovelace", "Bob Smith"])
    }

    /// A meeting exported from VoiceiQ as Markdown comes back as it was.
    @MainActor
    func testVoiceiQsOwnExportComesBackTheSame() async throws {
        let other = MeetingStore(root: root.appendingPathComponent("other"))
        let id = MeetingID()
        let started = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 11, minute: 50))!
        var meta = MeetingMeta(id: id, startedAt: started, durationSeconds: 1_020, status: .done, title: "Quarterly planning")
        meta.endedAt = started.addingTimeInterval(1_020)
        _ = try other.create(meta: meta)
        let notes = MeetingNotes(
            title: "Quarterly planning", summary: "Planning for the next quarter.",
            sections: [NoteSection(title: "Scope", items: ["Ship the beta\n◦ Three pilot teams first", "Pricing waits"])],
            decisions: ["Launch on 14 March"],
            actions: [ActionItem(text: "Send the partner list", owner: "Priya", deadline: "Friday"), ActionItem(text: "Book the review")],
            notes: ["ask about SSO"])
        try other.save(notes: notes, id: id)
        let transcript = [TranscriptSegment(speaker: MeetingSpeaker.you, text: "Shall we start?", chunkIndex: 0),
                          TranscriptSegment(speaker: "s1", text: "Yes, scope first.", chunkIndex: 0),
                          TranscriptSegment(speaker: "s2", text: "Agreed.", chunkIndex: 0)]
        try other.save(transcript: transcript, id: id)
        let file = root.deletingLastPathComponent().appendingPathComponent("Quarterly planning 2026-11-26-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        try other.markdown(id: id, parts: .both).write(to: file, atomically: true, encoding: .utf8)

        _ = try await importFiles([file])
        let imported = try XCTUnwrap(store.list().first)
        XCTAssertEqual(imported.title, "Quarterly planning")
        XCTAssertEqual(day(imported.startedAt), [2026, 11, 26, 11, 50])
        let back = try store.loadNotes(id: imported.id)
        XCTAssertEqual(back.summary, notes.summary)
        XCTAssertEqual(back.sections, notes.sections)
        XCTAssertEqual(back.decisions, notes.decisions)
        XCTAssertEqual(back.actions, notes.actions)
        XCTAssertEqual(back.notes, notes.notes)
        XCTAssertEqual(try store.loadTranscript(id: imported.id), transcript)
    }

    /// A name counts as a speaker when it comes more than once, or with a
    /// time; otherwise "Remember: …" and "10:30 works" are words.
    func testALineThatOnlyLooksLikeASpeakerStaysWords() {
        let text = "Ada: Shall we?\nGrace: Sure.\nRemember: the deck is due.\n10:30 works for me.\nAda: Then it's settled."
        XCTAssertEqual(GranolaImport.transcript(text), [
            TranscriptSegment(speaker: "Ada", text: "Shall we?\nGrace: Sure.\nRemember: the deck is due.\n10:30 works for me.", chunkIndex: 0),
            TranscriptSegment(speaker: "Ada", text: "Then it's settled.", chunkIndex: 0),
        ])
        // Grace with a participant's name is a speaker the first time.
        XCTAssertEqual(GranolaImport.transcript(text, participants: ["Grace Hopper"]).map(\.speaker), ["Ada", "Grace", "Ada"])
    }

    func testDatesAsAppsWriteThem() {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7))!
        let cases: [(String, String)] = [
            ("2026-11-26", "2026-11-26"), ("Thu, 26 Nov 26", "2026-11-26"), ("November 26, 2026 at 11:50 AM", "2026-11-26 11:50"),
            ("Mon, Nov 30, 2026 10:00AM • 32:15", "2026-11-30 10:00"), ("11/26/2026", "2026-11-26"), ("26/11/2026", "2026-11-26"),
            ("Nov 26", "2026-11-26"), ("Dec 20", "2025-12-20"), ("2026-11-26T10:00:00Z", "2026-11-26 10:00 UTC"),
            ("Thursday 26th November 2026, 4:05 pm", "2026-11-26 16:05"), ("Nov 20, 2026 | 10:00 AM", "2026-11-20 10:00"),
        ]
        for (text, key) in cases { XCTAssertEqual(MarkdownMeetingImport.date(text, now: now)?.key, key, text) }
        // A written zone sets the moment; the key stays the time as written.
        let zoned = MarkdownMeetingImport.date("November 26, 2026 at 10:00 AM GMT-05:00", now: now)
        XCTAssertEqual(zoned?.key, "2026-11-26 10:00")
        XCTAssertEqual(zoned?.date, ISO8601DateFormatter().date(from: "2026-11-26T15:00:00Z"))
        XCTAssertEqual(MarkdownMeetingImport.date("2026-11-26 GMT-05:00", now: now)?.key, "2026-11-26")
        let utc = ISO8601DateFormatter()
        for (text, moment) in [("June 15, 2026 at 10:00 AM BST", "2026-06-15T09:00:00Z"), ("June 15, 2026 at 10:00 AM CEST", "2026-06-15T08:00:00Z"),
                               ("July 1, 2026 at 10:00 AM EST", "2026-07-01T15:00:00Z"), ("Nov 26, 2026 11:50 AM IST", "2026-11-26T06:20:00Z")] {
            XCTAssertEqual(MarkdownMeetingImport.date(text, now: now)?.date, utc.date(from: moment), text)
        }
        for text in ["Pricing waits", "12 people joined", "26 Nov 26 kickoff", "••••••", "||||||"] { XCTAssertNil(MarkdownMeetingImport.date(text, now: now), text) }
    }

    private func read(_ text: String, file: String = "notes.md") throws -> GranolaMeeting {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7))!
        return try MarkdownMeetingImport.meeting(text, file: file, modified: nil, now: now).get()
    }

    /// "Tue, 17 Nov 25" under the title gives the year; "Date: Nov 17" in
    /// the footer would guess this year's.
    func testADateWithItsYearWinsOverOneWithout() throws {
        let meeting = try read("# Launch review\n\nTue, 17 Nov 25\n\n## Scope\n- Ship it\n\nDate: Nov 17\n")
        XCTAssertEqual(day(meeting.createdAt), [2025, 11, 17, 0, 0])
    }

    /// Transcripts that come without a "Transcript" heading over them.
    func testTranscriptsInTheirOwnFiles() throws {
        let titled = try read("# Weekly sync - 2026/11/26 - Transcript\n\nDate: 2026-11-26\n\nAda: Hello.\nBob: Hi there.\nAda: Let's start.\nBob: Sure.\n",
                              file: "export.md")
        XCTAssertEqual(titled.title, "Weekly sync")
        XCTAssertEqual(day(titled.createdAt), [2026, 11, 26, 0, 0])
        XCTAssertEqual(GranolaImport.transcript(titled.transcript).map(\.speaker), ["Ada", "Bob", "Ada", "Bob"])
        XCTAssertFalse(titled.transcript.contains("Date:"))

        let captions = try read("WEBVTT\n\n1\n00:00:01.000 --> 00:00:04.500\nHello there.\n\n2\n00:00:05.000 --> 00:00:06.000\nWelcome back.\n",
                                file: "captions.vtt")
        XCTAssertFalse(captions.hasNotesColumns)
        XCTAssertEqual(GranolaImport.transcript(captions.transcript),
                       [TranscriptSegment(speaker: GranolaImport.unlabeledSpeaker, text: "Hello there.\nWelcome back.", chunkIndex: 0)])
        XCTAssertEqual(GranolaImport.transcript(try read("WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n<v Ada>Hello.\n", file: "one.vtt").transcript),
                       [TranscriptSegment(speaker: "Ada", text: "Hello.", chunkIndex: 0)])

        let bold = try read("**Ada Lovelace:**\nHello.\n\n**Grace Hopper:**\nHi.\n\n**Ada Lovelace:**\nLet's start.\n")
        XCTAssertEqual(GranolaImport.transcript(bold.transcript).map(\.speaker), ["Ada Lovelace", "Grace Hopper", "Ada Lovelace"])

        // Participants of a transcript-only file are kept, without making it a notes file.
        let attended = try read("Participants: Ada Lovelace, Bob Smith\n\n## Transcript\nAda Lovelace: Hi.\nBob Smith: Hello.\n")
        XCTAssertFalse(attended.hasNotesColumns)
        XCTAssertEqual(GranolaImport.notes(attended)?.participants, ["Ada Lovelace", "Bob Smith"])
        let unheaded = try read("Participants: Ada Lovelace, Grace Hopper, Bob Smith\n\nAda Lovelace: Hello all.\nGrace Hopper: Hi.\nBob Smith: Morning.\n")
        XCTAssertEqual(GranolaImport.transcript(unheaded.transcript, participants: unheaded.participants).map(\.speaker),
                       ["Ada Lovelace", "Grace Hopper", "Bob Smith"])

        let hosted = try read("Host: Welcome everyone.\nAda: Thanks.\nHost: Let's begin.\nAda: Sure.\n")
        XCTAssertEqual(GranolaImport.transcript(hosted.transcript).map(\.speaker), ["Host", "Ada", "Host", "Ada"])
        XCTAssertEqual(hosted.participants, [])
    }

    /// "Speaker A" is a numbered speaker, as before Markdown notes.
    func testLetteredSpeakersAreNumbered() {
        XCTAssertEqual(GranolaImport.transcript("Speaker A: Hello.\nSpeaker B: Hi.").map(\.speaker), ["s1", "s2"])
    }

    /// Body lines that only start like a header field stay in the notes.
    func testBodyLinesThatLookLikeFieldsStay() throws {
        let notes = try XCTUnwrap(GranolaImport.notes(try read(
            "# Plan\n\nPeople: everyone on the team\nInvited the design team to review.\nDuration: expect two sprints\n")))
        XCTAssertEqual(notes.summary, "People: everyone on the team\nInvited the design team to review.\nDuration: expect two sprints")
        XCTAssertNil(notes.participants)
        XCTAssertEqual(GranolaImport.action("Send the doc (and)", owner: "Ada"), ActionItem(text: "Send the doc (and)", owner: "Ada"))
        XCTAssertEqual(GranolaImport.action("Check status ( )", owner: nil), ActionItem(text: "Check status ( )"))
        XCTAssertEqual(GranolaImport.action("Send the deck (Friday)", owner: nil), ActionItem(text: "Send the deck", deadline: "Friday"))
        XCTAssertEqual(GranolaImport.action("Draft the plan (optional)", owner: nil), ActionItem(text: "Draft the plan (optional)"))
        XCTAssertEqual(GranolaImport.action("Update billing (may need legal review)", owner: nil).deadline, nil)
        XCTAssertEqual(GranolaImport.action("Check rate limits (100/sec)", owner: nil).deadline, nil)
        XCTAssertEqual(GranolaImport.action("Pay the invoice (12/03)", owner: nil).deadline, "12/03")
        // The attendee list ends at its blank line; the bullets after it are notes.
        let listed = try read("# Sync\n\nNov 20, 2026\n\nParticipants:\n- Ada Lovelace\n- Bob Smith\n\n- Ship the beta on Friday\n- Brief support\n")
        XCTAssertEqual(listed.participants, ["Ada Lovelace", "Bob Smith"])
        XCTAssertEqual(GranolaImport.notes(listed)?.summary, "• Ship the beta on Friday\n• Brief support")
    }

    /// A link line after the action items, with no "---" above it, is the
    /// meeting's link, written as a Markdown link or bare; not another action.
    func testLinkLinesAfterTheActionItemsAreNoActions() throws {
        let granola = "https://notes.granola.ai/t/0b7e1c2d-3a4f-4b5c-8d6e-7f8091a2b3c4"
        for link in ["Chat with meeting transcript: [\(granola)](\(granola))", "Chat with meeting transcript: <\(granola)>",
                     "[Open in Granola](\(granola))", "Recording: [Watch](https://example.test/rec/1)"] {
            let meeting = try read("# Sync\n\nNov 20, 2026\n\n## Next Steps\n\n- Send the deck\n- Book the room\n\(link)\n")
            XCTAssertEqual(GranolaImport.notes(meeting)?.actions, [ActionItem(text: "Send the deck"), ActionItem(text: "Book the room")], link)
        }
        // A labelled line that only starts like an address is a note.
        let note = try read("# Sync\n\nNov 20, 2026\n\nURL: http2 migration starts next week\nLink: https://example.test needs VPN\n")
        XCTAssertEqual(GranolaImport.notes(note)?.summary, "URL: http2 migration starts next week\nLink: https://example.test needs VPN")
    }

    /// A picked file without a Markdown extension is read as text, not as a ZIP.
    func testAFileWithoutAnExtensionIsReadAsText() throws {
        let url = root.deletingLastPathComponent().appendingPathComponent("Weekly sync \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try "# Weekly sync\n\nNov 20, 2026\n\n- Ship it\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(try GranolaImport.read([url]).meetings.map(\.title), ["Weekly sync"])
    }

    /// Round 2 of the review: bold headings over notes, repeated labels,
    /// titled transcript files, header lines, WebVTT headers and titles with dates.
    func testNotesAndTranscriptsThatLookAlike() throws {
        let headed = try read("# Q4 Planning\n\nNov 26, 2026\n\n**Launch Timeline:**\nShip in December.\n\n**Customer Feedback:**\nBeta users liked it.\n\n**Open Items:**\nLegal sign-off.\n")
        XCTAssertEqual(headed.transcript, "")
        XCTAssertEqual(GranolaImport.notes(headed)?.sections?.map(\.title), ["Launch Timeline", "Customer Feedback", "Open Items"])
        let above = try read("**Launch Timeline:**\nShip in December.\n\n**Ada Lovelace:**\nHello.\n\n**Grace Hopper:**\nHi.\n\n**Ada Lovelace:**\nLet's start.\n")
        XCTAssertEqual(GranolaImport.notes(above)?.sections?.map(\.title), ["Launch Timeline"])
        XCTAssertEqual(GranolaImport.transcript(above.transcript).map(\.speaker), ["Ada Lovelace", "Grace Hopper", "Ada Lovelace"])
        let hosted = try read("**Host:**\nWelcome everyone.\n\n**Ada:**\nThanks.\n\n**Host:**\nLet's begin.\n")
        XCTAssertEqual(GranolaImport.transcript(hosted.transcript).map(\.speaker), ["Host", "Ada", "Host"])

        let dated = try read("# Launch review\nDate: 2026-11-26\n\n## Decisions\n- Date: TBD with marketing\n")
        XCTAssertEqual(day(dated.createdAt), [2026, 11, 26, 0, 0])

        let titled = try read("# Weekly sync - Transcript\n\nNov 26, 2026\n30 minutes\n\nAda: Hello.\nBob: Hi.\nAda: Ok.\nBob: Sure.\n")
        XCTAssertEqual(titled.title, "Weekly sync")
        XCTAssertEqual(day(titled.createdAt), [2026, 11, 26, 0, 0])
        XCTAssertEqual(GranolaImport.transcript(titled.transcript).first?.text, "Hello.")
        XCTAssertEqual(try read("# Weekly sync - Transcript:\n\nAda: Hello.\nAda: More.\n").title, "Weekly sync")
        XCTAssertEqual(try read("# 📖 Meeting Transcript\n\nAda: Hello.\nAda: More.\n", file: "standup.md").title, "standup")

        let invited = try read("Invited Ada Lovelace, Grace Hopper, and Bob Smith\n\nAda Lovelace: Hi.\nGrace Hopper: Hello.\nBob Smith: Morning.\n")
        XCTAssertEqual(invited.participants, ["Ada Lovelace", "Grace Hopper", "Bob Smith"])

        // A cue whose words are a number keeps them; the cue's own number above its time doesn't.
        XCTAssertEqual(GranolaImport.transcript(try read("WEBVTT\n\n7\n00:00:01.000 --> 00:00:02.000\n<v Ada>How many?\n\n8\n00:00:02.000 --> 00:00:03.000\n<v Bob>42\n", file: "q.vtt").transcript),
                       [TranscriptSegment(speaker: "Ada", text: "How many?", chunkIndex: 0), TranscriptSegment(speaker: "Bob", text: "42", chunkIndex: 0)])
        XCTAssertEqual(GranolaImport.transcript(try read("WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n42\n", file: "n.vtt").transcript).map(\.text), ["42"])
        XCTAssertEqual(GranolaImport.transcript(try read("WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHello.\n00:00:02.000 --> 00:00:03.000\nWorld.\n", file: "t.vtt").transcript).map(\.text),
                       ["Hello.\nWorld."])
        XCTAssertEqual(GranolaImport.transcript(try read("WEBVTT\n\ncue-1\n00:00:01.000 --> 00:00:02.000\n<v Ada>Hi.\n\ncue-2\n00:00:02.000 --> 00:00:03.000\n<v Bob>Hello.\n", file: "c.vtt").transcript).map(\.text), ["Hi.", "Hello."])
        // VoiceiQ's Export of part of a transcript, and attendees listed after a blank line.
        let excerpt = try read("# Sync\n\nParticipants:\n\n- Ada Lovelace\n- Bob Smith\n\n## Transcript (0:00 to 1:00)\n\n**Ada Lovelace:** Hi.\n\n**Bob Smith:** Hello.\n")
        XCTAssertEqual(excerpt.participants, ["Ada Lovelace", "Bob Smith"])
        XCTAssertEqual(GranolaImport.transcript(excerpt.transcript, participants: excerpt.participants).map(\.speaker), ["Ada Lovelace", "Bob Smith"])
        XCTAssertEqual(GranolaImport.transcript(try read("WEBVTT - Design review\n\n00:00:01.000 --> 00:00:02.000\nHello.\n", file: "n.vtt").transcript),
                       [TranscriptSegment(speaker: GranolaImport.unlabeledSpeaker, text: "Hello.", chunkIndex: 0)])

        let barred = try read("# Weekly sync - Nov 20, 2026 | 10:00 AM\n\n- Ship it\n")
        XCTAssertEqual(barred.title, "Weekly sync")
        XCTAssertEqual(day(barred.createdAt), [2026, 11, 20, 10, 0])
    }
}
