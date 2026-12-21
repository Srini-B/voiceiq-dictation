import XCTest
@testable import VoiceIQCore

/// Editing and deleting one turn of a saved transcript: what the Mac and
/// iPhone transcript views, sync and agent access rely on.
final class MeetingTranscriptEditTests: XCTestCase {
    private var root: URL!
    private var store: MeetingStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MeetingTranscriptEditTests-\(UUID().uuidString)")
        store = MeetingStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private let transcript = [
        TranscriptSegment(speaker: "you", text: "Where are we on pricing?", chunkIndex: 0, start: 3, end: 5),
        TranscriptSegment(speaker: "s1", text: "Pricing ships after the budget revue.", chunkIndex: 0, start: 6, end: 9),
        TranscriptSegment(speaker: "s2", text: "Um, sorry, my dog.", chunkIndex: 0, start: 10, end: 11),
        TranscriptSegment(speaker: "you", text: "Then Friday it is.", chunkIndex: 0, start: 12, end: 14),
    ]

    /// The views show one heading per run of one speaker; a one- or two-word
    /// reply sits inside the run without breaking it, and a lone letter is
    /// dropped. Each line keeps its own id for Edit and Delete.
    func testTurnsKeepShortRepliesInsideTheRun() {
        func line(_ speaker: String, _ text: String) -> TranscriptSegment {
            TranscriptSegment(speaker: speaker, text: text, chunkIndex: 0)
        }
        let lines = [
            line("you", "Okay."),
            line("s1", "So we've got both of these clipped on."),
            line("you", "Okay."),
            line("s1", "Is she going to answer me or not?"),
            line("you", "a"),
            line("s2", "Yes."),
            line("s1", "Right, then."),
            line("you", "Then Friday it is, everyone."),
        ]
        let turns = MeetingSpeaker.turns(in: lines)
        XCTAssertEqual(turns.map(\.speaker), ["you", "s1", "you"])
        XCTAssertEqual(turns[1].lines.map(\.segment.text), [
            "So we've got both of these clipped on.", "Okay.", "Is she going to answer me or not?", "Yes.", "Right, then.",
        ])
        XCTAssertEqual(turns[1].lines.map(\.aside), [false, true, false, true, false])
        XCTAssertEqual(turns[1].lines.map(\.id), [lines[1].id, lines[2].id, lines[3].id, lines[5].id, lines[6].id])
        // Written without spaces, a whole turn is one "word"; it still gets its own heading.
        let chinese = MeetingSpeaker.turns(in: [line("you", "我们先看一下上周的数据。"),
                                                line("s1", "注册量上周增长了百分之八，主要来自新的推荐链接。")])
        XCTAssertEqual(chinese.map(\.speaker), ["you", "s1"])
        // A short line that opens its speaker's next turn keeps its heading; an answer "B." stays.
        let opening = MeetingSpeaker.turns(in: [line("you", "Should we ship Friday?"), line("s1", "Good point."),
                                                line("s1", "We should move the launch to Friday."), line("you", "A or B?"), line("s2", "B.")])
        XCTAssertEqual(opening.map(\.speaker), ["you", "s1", "you"])
        XCTAssertEqual(opening[1].lines.map(\.segment.text), ["Good point.", "We should move the launch to Friday."])
        XCTAssertEqual(opening[2].lines.map(\.aside), [false, true])
        // Two short replies from two people inside one run stay asides; a Chinese sentence does not.
        let chorus = MeetingSpeaker.turns(in: [line("s1", "Let's ship it Friday then."), line("s2", "Okay."), line("s3", "Yes."),
                                               line("s1", "Great."), line("you", "我们先看一下上周的数据。"), line("s1", "Done, see you all Friday.")])
        XCTAssertEqual(chorus.map(\.speaker), ["s1", "you", "s1"])
        XCTAssertEqual(chorus[0].lines.map(\.aside), [false, true, true, false])
        // A speaker who goes on in short lines holds the floor (Neon); short Russian and Korean replies stay asides.
        let floor = MeetingSpeaker.turns(in: [line("s1", "Should we ship Friday?"), line("s2", "Good point."),
                                              line("s2", "Maybe Monday."), line("s2", "Let's check."), line("s1", "Okay."),
                                              line("s1", "Monday works for me then."), line("s3", "Спасибо, понятно."), line("s1", "Good."), line("s2", "네, 알겠습니다."), line("s1", "Then Monday.")])
        XCTAssertEqual(floor.map(\.speaker), ["s1", "s2", "s1"])
        XCTAssertEqual(floor[2].lines.map(\.aside), [false, false, true, false, true, false])
    }

    /// After an aside the run's speaker is named again, so their next line does
    /// not read as the aside's speaker going on (cyron, 2026-12-03). When the
    /// short reply's speaker answers instead, it is their turn, not an aside.
    func testTheRunSpeakerIsNamedAgainAfterAnAside() {
        func line(_ speaker: String, _ text: String) -> TranscriptSegment {
            TranscriptSegment(speaker: speaker, text: text, chunkIndex: 0)
        }
        let goesOn = MeetingSpeaker.turns(in: [line("s1", "Let's move the launch to Friday."), line("you", "Okay."),
                                               line("s1", "Then marketing needs the copy by Wednesday."),
                                               line("s1", "And QA gets Thursday.")])
        XCTAssertEqual(goesOn.map(\.speaker), ["s1"])
        XCTAssertEqual(goesOn[0].lines.map(\.aside), [false, true, false, false])
        XCTAssertEqual(goesOn[0].lines.indices.map(goesOn[0].resumes), [false, false, true, false])
        // Two asides in a row: only the run's own line after them names its speaker; the same words twice still count apart.
        let chorus = MeetingSpeaker.turns(in: [line("s1", "Right."), line("s2", "Okay."), line("s3", "Yes."),
                                               line("s1", "Right."), line("s1", "Right.")])
        XCTAssertEqual(chorus.map(\.speaker), ["s1"])
        XCTAssertEqual(chorus[0].lines.indices.map(chorus[0].resumes), [false, false, false, true, false])

        let answers = MeetingSpeaker.turns(in: [line("s1", "Let's move the launch to Friday."), line("you", "Okay."),
                                                line("you", "But QA needs two more days for the release.")])
        XCTAssertEqual(answers.map(\.speaker), ["s1", "you"])
        XCTAssertEqual(answers.flatMap(\.lines).map(\.aside), [false, false, false])
        XCTAssertFalse(answers.contains { turn in turn.lines.indices.contains(where: turn.resumes) })
    }

    private func finishedMeeting(_ transcript: [TranscriptSegment]) throws -> MeetingID {
        var meta = MeetingMeta(id: MeetingID(), startedAt: Date(timeIntervalSinceReferenceDate: 800_000_000))
        _ = try store.create(meta: meta)
        try store.save(transcript: transcript, id: meta.id)
        try store.save(notes: MeetingNotes(title: "Pricing", summary: "s", decisions: [], actions: [], notes: []), id: meta.id)
        meta.status = .done
        try store.save(meta: meta)
        return meta.id
    }

    func testWordFixIdentityFollowsTheOccurrence() throws {
        let line = TranscriptSegment(speaker: "you", text: "Jon and Jon", chunkIndex: 0)
        let id = try finishedMeeting([line, line])
        let lines = try store.loadTranscript(id: id)
        let first = try XCTUnwrap(TranscriptWord(lines[0], utf16Offset: 0))
        XCTAssertEqual(first.id, try XCTUnwrap(TranscriptWord(lines[0], utf16Offset: 2)).id)
        XCTAssertNotEqual(first.id, try XCTUnwrap(TranscriptWord(lines[0], utf16Offset: 8)).id)
        XCTAssertNotEqual(first.id, try XCTUnwrap(TranscriptWord(lines[1], utf16Offset: 0)).id)
    }

    func testWordFixIdentitySurvivesBridgingButNotAnEditInPlace() throws {
        var line = TranscriptSegment(speaker: "you", text: "🎙 Jon", chunkIndex: 0)
        line.savedID = line.id
        let original = try XCTUnwrap(TranscriptWord(line, utf16Offset: 3))
        line.text = NSString(string: line.text) as String
        XCTAssertEqual(original.id, try XCTUnwrap(TranscriptWord(line, utf16Offset: 3)).id)
        line.text = "🎙 Dan"
        XCTAssertNotEqual(original.id, try XCTUnwrap(TranscriptWord(line, utf16Offset: 3)).id)
    }

    func testFixSecondWordAndUndoWithoutOverwritingLaterEdits() throws {
        let line = TranscriptSegment(speaker: "you", text: "🎙 Revue, revue!", chunkIndex: 0)
        let id = try finishedMeeting([line, line])
        let second = try store.loadTranscript(id: id)[1]
        XCTAssertNil(TranscriptWord(second, utf16Offset: 8))
        let word = try XCTUnwrap(TranscriptWord(second, utf16Offset: 11))
        XCTAssertEqual(word.heard, "revue")
        let fixed = try XCTUnwrap(store.replaceSegment(second.id, expected: second, text: word.replacing(with: "review"), meeting: id))
        XCTAssertEqual(try store.loadTranscript(id: id).map(\.text), [line.text, "🎙 Revue, review!"])
        XCTAssertNil(try store.replaceSegment(second.id, expected: second, text: "stale", meeting: id))
        XCTAssertNotNil(try store.replaceSegment(fixed.id, expected: fixed, text: second.text, meeting: id))
        XCTAssertEqual(try store.loadTranscript(id: id), [line, second])
        XCTAssertNil(try store.replaceSegment(fixed.id, expected: fixed, text: "stale undo", meeting: id))
    }

    func testCountOtherMeetingsOnceAndSuggestSavedSpellings() throws {
        let id = try finishedMeeting(transcript)
        let word = try XCTUnwrap(TranscriptWord(transcript[1], utf16Offset: 0))
        _ = try finishedMeeting(transcript + transcript)
        _ = try finishedMeeting([transcript[0]])
        _ = try finishedMeeting([TranscriptSegment(speaker: "you", text: "Repricing", chunkIndex: 0)])
        XCTAssertEqual(store.otherMeetingCount(with: word, excluding: id), 2)
        let entries = [DictionaryEntry(term: "Prize", misspellings: ["price", "pricing"]), DictionaryEntry(term: "Prising")]
        let names = ["Princing Lee", "Prising", "Printing", "Stella"]
        XCTAssertEqual(word.suggestions(for: "", entries: entries, names: names), ["Prize", "Princing", "Prising"])
        XCTAssertEqual(word.suggestions(for: "ste", entries: entries, names: names), ["Stella"])
    }

    func testEditAndDeleteChangeOnlyTheirTurnAndKeepEveryID() throws {
        let id = try finishedMeeting(transcript)
        let before = try store.loadTranscript(id: id)
        XCTAssertEqual(Set(before.map(\.id)).count, 4)

        try store.editTranscriptSegment(before[1].id, text: " Pricing ships after the budget review.\n", meeting: id)
        try store.deleteTranscriptSegment(before[2].id, meeting: id)

        // A new store reads it from disk, as after a relaunch.
        let after = try MeetingStore(root: root).loadTranscript(id: id)
        XCTAssertEqual(after.map(\.id), [before[0].id, before[1].id, before[3].id])
        XCTAssertEqual(after[0], before[0])
        XCTAssertEqual(after[2], before[3])
        XCTAssertEqual(after[1].text, "Pricing ships after the budget review.")
        XCTAssertEqual(after[1].speaker, "s1")
        XCTAssertEqual(after[1].start, 6)
        XCTAssertEqual(after[1].end, 9)

        // The edited turn keeps its id through a second edit.
        try store.editTranscriptSegment(before[1].id, text: "Pricing ships in May.", meeting: id)
        XCTAssertEqual(try store.loadTranscript(id: id).map(\.text),
                       ["Where are we on pricing?", "Pricing ships in May.", "Then Friday it is."])
        XCTAssertEqual(try store.loadNotes(id: id).title, "Pricing")
    }

    /// A speaker's last turn takes their voice and names with it, so nothing
    /// left in the meeting can teach or name that voice; earlier turns don't.
    func testDeletingASpeakersLastTurnForgetsTheirVoiceAndName() throws {
        let id = try finishedMeeting(transcript + [TranscriptSegment(speaker: "s1", text: "Friday works.", chunkIndex: 0, start: 15, end: 16)])
        var meta = try XCTUnwrap(store.list().first { $0.id == id })
        meta.speakerNames = ["s1": "Priya", "s2": "Arun"]
        meta.screenNames = ScreenNames(seen: ["Priya", "Arun"], speakers: [
            "s1": .init(name: "Priya", seen: 3, of: 4), "s2": .init(name: "Arun", seen: 2, of: 2),
        ])
        try store.save(meta: meta)
        let folder = try XCTUnwrap(store.folder(for: id))
        let voice = SpeakerVoice(embedding: [1, 0], seconds: 5)
        SpeakerVoices.save(["s1": voice, "s2": voice, "you": voice], folder: folder)
        let turns = try store.loadTranscript(id: id)

        try store.deleteTranscriptSegment(turns[1].id, meeting: id)
        XCTAssertEqual(Set(SpeakerVoices.load(folder: folder).keys), ["s1", "s2", "you"], "s1 still talks later")
        try store.deleteTranscriptSegment(turns[2].id, meeting: id)

        XCTAssertEqual(Set(SpeakerVoices.load(folder: folder).keys), ["s1", "you"])
        let after = try XCTUnwrap(MeetingStore(root: root).list().first { $0.id == id })
        XCTAssertEqual(after.speakerNames, ["s1": "Priya"])
        XCTAssertEqual(after.screenNames?.speakers.keys.sorted(), ["s1"])
        XCTAssertEqual(try store.synced(id: id)?.voices?.keys.sorted(), ["s1", "you"])
    }

    func testARepeatedTurnIsEditedAndDeletedOnItsOwn() throws {
        let yeah = TranscriptSegment(speaker: "s1", text: "Yeah.", chunkIndex: 0)
        let id = try finishedMeeting([yeah, TranscriptSegment(speaker: "you", text: "Friday?", chunkIndex: 0), yeah])
        let before = try store.loadTranscript(id: id)
        XCTAssertNotEqual(before[0].id, before[2].id)

        try store.editTranscriptSegment(before[2].id, text: "Yeah, Friday.", meeting: id)
        XCTAssertEqual(try store.loadTranscript(id: id).map(\.text), ["Yeah.", "Friday?", "Yeah, Friday."])
        try store.deleteTranscriptSegment(before[0].id, meeting: id)
        let after = try store.loadTranscript(id: id)
        XCTAssertEqual(after.map(\.text), ["Friday?", "Yeah, Friday."])
        XCTAssertEqual(after.map(\.id), [before[1].id, before[2].id])
    }

    func testAnEditGoesUpAndAnOlderCopyFromICloudDoesNotUndoIt() throws {
        let id = try finishedMeeting(transcript)
        let synced = try XCTUnwrap(store.synced(id: id))
        store.markSent(synced, systemFields: Data("fields".utf8))
        XCTAssertEqual(store.pendingUploads(), [])

        try store.deleteTranscriptSegment(try store.loadTranscript(id: id)[2].id, meeting: id)
        XCTAssertEqual(store.pendingUploads(), [id])
        XCTAssertTrue(store.applyFromCloud(synced, systemFields: Data("fields".utf8)))
        XCTAssertEqual(try store.loadTranscript(id: id).count, 3)
    }

    func testAgentAccessReadsTheEditedWords() throws {
        let id = try finishedMeeting(transcript)
        try store.editTranscriptSegment(try store.loadTranscript(id: id)[1].id, text: "Pricing ships in May.", meeting: id)
        let library = AgentLibrary(history: nil, meetings: store)
        XCTAssertEqual(try library.meeting(id.uuid.uuidString).transcript[1].text, "Pricing ships in May.")
        XCTAssertEqual(library.meetings(query: "in May", since: nil, limit: 5).map(\.id), [id.uuid.uuidString])
        XCTAssertEqual(library.meetings(query: "revue", since: nil, limit: 5).count, 0)
    }
}
