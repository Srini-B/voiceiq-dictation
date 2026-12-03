import CloudKit
import XCTest
@testable import VoiceIQCore

/// What past releases saved (`SavedData/<tag>/`), read through today's code.
/// Every reader here drops what it can't decode without a word: a dictation
/// whose meta.json fails is missing from History, a meeting from the list, a
/// synced meeting never lands, a Dictionary entry is skipped, and a trigger or
/// shortcut reads back as its default. Each fixture was encoded by the tag's
/// own types and encoder, so a field made required, renamed or retyped fails
/// here instead of on a user's disk. docs/design/architecture.md (Test
/// strategy) says how to add one.
final class SavedDataCompatibilityTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SavedDataCompatibilityTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        clearDefaults()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        clearDefaults()
    }

    private func clearDefaults() {
        for key in ["dictionaryEntries", "dictionaryTombstones", DictionaryStore.backupKey, "dictationTrigger", "hotkeyKey"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func fixture(_ path: String) throws -> URL {
        let folder = try XCTUnwrap(Bundle.module.url(forResource: "SavedData", withExtension: nil))
        let url = folder.appendingPathComponent(path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "missing fixture \(path)")
        return url
    }

    private func iso(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    // MARK: - Dictations (History)

    /// The oldest dictation still read: Jot's data folder moves over. Jot
    /// 0.1.0 wrote no `noiseFloorDBFS` or `speechPeakDBFS` (they came in 0.1.2).
    func testDictationFromV0_1_0() throws {
        let meta = try XCTUnwrap(SessionMeta.read(from: fixture("v0.1.0/dictation")))
        XCTAssertEqual(meta.id, UUID(uuidString: "1A2B3C4D-5E6F-4A7B-8C9D-0E1F2A3B4C00"))
        XCTAssertEqual(meta.startedAt, iso("2026-08-19T18:42:07Z"))
        XCTAssertEqual(meta.status, .inserted)
        XCTAssertEqual(meta.rawTranscript, "remind me to call the dentist tomorrow")
        XCTAssertEqual(meta.cleanedTranscript, "Remind me to call the dentist tomorrow.")
        XCTAssertEqual(meta.targetAppBundleID, "com.apple.TextEdit")
        XCTAssertEqual(meta.targetAppName, "TextEdit")
        XCTAssertEqual(meta.modelID, "gemini-3.5-transcribe+gemini-3.5-flash-lite")
        XCTAssertEqual(meta.audioDurationSeconds, 2.6)
        XCTAssertEqual(meta.gapMarkers, [])
        XCTAssertEqual(meta.pipelineSeconds, 1.62)
        XCTAssertNil(meta.noiseFloorDBFS)
        XCTAssertNil(meta.speechPeakDBFS)
        XCTAssertNil(meta.steps)
        XCTAssertNil(meta.keptDraft)
    }

    /// v0.2.0's meta.json: the room levels, but no `steps` and no `keptDraft`.
    func testDictationFromV0_2_0() throws {
        let meta = try XCTUnwrap(SessionMeta.read(from: fixture("v0.2.0/dictation")))
        XCTAssertEqual(meta.id, UUID(uuidString: "6F1C2A8E-3B7D-4E21-9A55-0C1D2E3F4A01"))
        XCTAssertEqual(meta.startedAt, iso("2026-08-24T09:30:15Z"))
        XCTAssertEqual(meta.status, .inserted)
        XCTAssertEqual(meta.rawTranscript, "um send the quarterly numbers to priya by friday")
        XCTAssertEqual(meta.cleanedTranscript, "Send the quarterly numbers to Priya by Friday.")
        XCTAssertEqual(meta.targetAppBundleID, "com.apple.mail")
        XCTAssertEqual(meta.targetAppName, "Mail")
        XCTAssertEqual(meta.modelID, "gemini-3.5-transcribe/smart+gemini-3.5-flash-lite")
        XCTAssertEqual(meta.audioDurationSeconds, 4.25)
        XCTAssertEqual(meta.gapMarkers, [1.5])
        XCTAssertEqual(meta.pipelineSeconds, 1.18)
        XCTAssertEqual(meta.noiseFloorDBFS, -52.5)
        XCTAssertEqual(meta.speechPeakDBFS, -14)
        XCTAssertNil(meta.steps)
        XCTAssertNil(meta.keptDraft)
    }

    /// `steps` as v0.7.10 and v0.7.11 wrote it for an Ask Anything answer:
    /// `live` and `handoff` (both gone since v0.7.12) and no `insert`.
    func testDictationStepsFromV0_7_10() throws {
        let meta = try XCTUnwrap(SessionMeta.read(from: fixture("v0.7.10/dictation")))
        XCTAssertEqual(meta.startedAt, iso("2026-11-19T14:05:42Z"))
        XCTAssertEqual(meta.status, .inserted)
        XCTAssertEqual(meta.rawTranscript, "what time is the launch review on thursday")
        XCTAssertEqual(meta.cleanedTranscript, "The launch review is on Thursday at 3 PM.")
        XCTAssertEqual(meta.targetAppBundleID, "com.tinyspeck.slackmacgap")
        XCTAssertEqual(meta.modelID, "gemini-3.5-transcribe-live+gemini-3.8-flash")
        XCTAssertEqual(meta.pipelineSeconds, 0.92)
        XCTAssertEqual(meta.noiseFloorDBFS, -48)
        XCTAssertEqual(meta.speechPeakDBFS, -11.5)
        let steps = try XCTUnwrap(meta.steps)
        XCTAssertEqual(steps.finishRecording, 0.31)
        XCTAssertEqual(steps.transcription, 0.44)
        XCTAssertEqual(steps.writing, 0.15)
        XCTAssertNil(steps.insert)
    }

    func testDictationKeptDraftFromV0_9_0() throws {
        let meta = try XCTUnwrap(SessionMeta.read(from: fixture("v0.9.0/dictation")))
        XCTAssertEqual(meta.startedAt, iso("2026-12-01T08:12:09Z"))
        XCTAssertEqual(meta.cleanedTranscript, "Buy oat milk and coffee filters.")
        XCTAssertEqual(meta.targetAppBundleID, "com.apple.Notes")
        XCTAssertEqual(meta.modelID, "assemblyai-stt-3-7-realtime+gpt-6-luna/writing-rules")
        XCTAssertEqual(meta.noiseFloorDBFS, -55)
        XCTAssertEqual(meta.speechPeakDBFS, -9)
        XCTAssertEqual(meta.keptDraft, KeptDraft(reason: "you were typing", heard: "buy oat milk and coffee filters"))
        XCTAssertEqual(meta.steps?.transcription, 0.9)
        XCTAssertEqual(meta.steps?.insert, 0.2)
        XCTAssertNil(meta.steps?.writing)
    }

    // MARK: - Meetings

    /// Copies a fixture meeting folder into a store root the way MeetingStore names folders.
    private func meetingStore(_ path: String, uuid: String, day: String) throws -> MeetingStore {
        let folder = root.appendingPathComponent("\(day)-\(uuid)", isDirectory: true)
        try FileManager.default.copyItem(at: fixture(path), to: folder)
        return MeetingStore(root: root)
    }

    /// The first meeting shape: no screen names, calendar event, user title or waiting step.
    func testMeetingFromV0_5_4() throws {
        let uuid = "5A4E3D2C-1B0A-4F9E-8D7C-6B5A4E3D2C04"
        let store = try meetingStore("v0.5.4/meeting", uuid: uuid, day: "2026-09-29")
        let meta = try XCTUnwrap(store.list().first, "the meeting is missing from the list")
        XCTAssertEqual(meta.id, MeetingID(uuid: UUID(uuidString: uuid)!))
        XCTAssertEqual(meta.startedAt, iso("2026-09-29T15:00:00Z"))
        XCTAssertEqual(meta.endedAt, iso("2026-09-29T15:30:34Z"))
        XCTAssertEqual(meta.durationSeconds, 1834)
        XCTAssertEqual(meta.source, .app(bundleID: "us.zoom.xos", name: "Zoom"))
        XCTAssertEqual(meta.status, .done)
        XCTAssertEqual(meta.displayTitle(), "Pricing page review")
        XCTAssertEqual(meta.speakerNames, ["s1": "Priya"])

        let transcript = try store.loadTranscript(id: meta.id)
        XCTAssertEqual(transcript.map(\.speaker), ["you", "s1", "s2"])
        XCTAssertEqual(transcript.map(\.text), ["Thanks for joining. Let's start with the pricing page.",
                                                "I think the annual plan should come first.", "Agreed."])
        guard transcript.count == 3 else { return XCTFail("expected 3 turns, got \(transcript.count)") }
        XCTAssertEqual(transcript.map(\.start), [2.4, 6.8, 10.2])
        XCTAssertEqual(transcript.map(\.end), [6.1, 9.9, 10.7])
        XCTAssertEqual(transcript.map(\.chunkIndex), [0, 0, 1])
        XCTAssertEqual(meta.displayName("s1", notes: nil), "Priya")
    }

    /// v0.7.18's last shape before AssemblyAI: `waitsForGemini` (renamed
    /// `waitsForService` in v0.8.0, so today it is ignored), a failed status,
    /// a user title, a calendar event, and an edited turn with its saved id.
    func testMeetingFromV0_7_18() throws {
        let uuid = "2C3D4E5F-6A7B-4C8D-9EAF-B0C1D2E3F409"
        let store = try meetingStore("v0.7.18/meeting", uuid: uuid, day: "2026-11-27")
        let meta = try XCTUnwrap(store.list().first, "the meeting is missing from the list")
        XCTAssertEqual(meta.startedAt, iso("2026-11-27T05:45:00Z"))
        XCTAssertEqual(meta.status, .failed("The notes could not be written: the service timed out."))
        XCTAssertEqual(meta.userTitle, "Design review: onboarding")
        XCTAssertEqual(meta.displayTitle(), "Design review: onboarding")
        XCTAssertEqual(meta.calendarEvent, CalendarMeetings.Event(title: "Weekly design review", attendees: ["Mei Chen", "Tom Ward"]))
        XCTAssertEqual(meta.screenNames?.speakers["s1"]?.name, "Mei Chen")
        XCTAssertEqual(meta.screenNames?.remote, 2)
        XCTAssertEqual(meta.screenNames?.probablyMerged, true)
        XCTAssertEqual(meta.source, .app(bundleID: "com.microsoft.teams2", name: "Microsoft Teams"))

        let transcript = try store.loadTranscript(id: meta.id)
        XCTAssertEqual(transcript.map(\.speaker), ["you", "s1", "s2"])
        guard transcript.count == 3 else { return XCTFail("expected 3 turns, got \(transcript.count)") }
        XCTAssertEqual(transcript[1].text, "The second onboarding screen can go.")
        XCTAssertEqual(transcript[1].id, "3f9a1c0d7e2b4a65")
        XCTAssertEqual(meta.displayName("s1", notes: nil), "Mei")
    }

    /// A meeting as v0.7.10 sent it to iCloud: no `folderIDs`, and screen
    /// names with `talkStart` and `talkSeconds`, gone since.
    func testSyncedMeetingFromV0_7_10() throws {
        let json = try Data(contentsOf: fixture("v0.7.10/synced-meeting.json"))
        let uuid = "9E8D7C6B-5A49-4382-A1F0-E9D8C7B6A507"
        let record = CKRecord(recordType: MeetingSync.recordType,
                              recordID: CKRecord.ID(recordName: uuid, zoneID: MeetingSync.zoneID))
        record[MeetingSync.payloadKey] = try (json as NSData).compressed(using: .lzfse) as Data

        let meeting = try XCTUnwrap(MeetingSync.meeting(from: record), "the synced meeting was dropped")
        XCTAssertEqual(meeting.meta.id, MeetingID(uuid: UUID(uuidString: uuid)!))
        XCTAssertEqual(meeting.meta.startedAt, iso("2026-11-18T16:30:00Z"))
        XCTAssertEqual(meeting.meta.title, "Launch sync")
        XCTAssertEqual(meeting.meta.status, .done)
        XCTAssertEqual(meeting.meta.durationSeconds, 2410)
        XCTAssertEqual(meeting.meta.source, .browser(bundleID: "com.google.Chrome", host: "meet.google.com"))
        XCTAssertEqual(meeting.meta.speakerNames, ["s1": "Rohan"])
        XCTAssertEqual(meeting.meta.notesSpeakerNames, ["s1": "Rohan"])
        XCTAssertEqual(meeting.meta.screenNames?.seen, ["Rohan Mehta", "Dana Lee"])
        XCTAssertEqual(meeting.meta.screenNames?.speakers["s1"]?.name, "Rohan Mehta")
        XCTAssertNil(meeting.folderIDs)

        // MeetingNotes decodes every key with a default and SpeakerSuggestion
        // drops an unreadable `evidence`, so compare the whole value: a
        // renamed key reads back empty instead of failing the decode.
        let notes = try XCTUnwrap(meeting.notes)
        XCTAssertEqual(notes, MeetingNotes(
            type: "planning", title: "Launch sync", summary: "Agreed to ship the beta on 2 December.",
            sections: [NoteSection(title: "Timeline", items: ["Beta on 2 December"])],
            decisions: ["Ship the beta first"],
            actions: [ActionItem(text: "Send the beta invite", owner: "Rohan", deadline: "Monday")],
            notes: ["Pricing waits for the beta"],
            speakers: [SpeakerSuggestion(label: "Speaker 2", name: "Dana", evidence: "Thanks, Dana")],
            participants: ["Rohan Mehta", "Dana Lee"]
        ))
        XCTAssertEqual(meeting.meta.displayTitle(notes: notes), "Launch sync")
        XCTAssertEqual(meeting.meta.displayName("s2", notes: notes), "Dana")

        XCTAssertEqual(meeting.transcript.map(\.speaker), ["you", "s1"])
        XCTAssertEqual(meeting.transcript.map(\.text), ["Where are we on the beta?", "I'll own the launch."])
        XCTAssertEqual(meeting.chat, [MeetingChatTurn(
            id: UUID(uuidString: "ABCDEF01-2345-4678-89AB-CDEF01234508")!, question: "Who owns the launch?",
            answer: "Rohan.", askedAt: iso("2026-11-18T17:20:00Z"), model: "gemini-3.8-flash"
        )])
    }

    // MARK: - Settings stored as data

    /// `dictionaryEntries` as v0.5.4 wrote it: a hand-added term with a
    /// misspelling, and an auto-learned one.
    func testDictionaryFromV0_5_4() throws {
        UserDefaults.standard.set(try Data(contentsOf: fixture("v0.5.4/defaults/dictionaryEntries.json")), forKey: "dictionaryEntries")
        let entries = DictionaryStore().entries()
        XCTAssertEqual(entries.map(\.term), ["Kubernetes", "Ammaar"])
        XCTAssertNil(UserDefaults.standard.data(forKey: DictionaryStore.backupKey), "an entry was skipped")
        guard entries.count == 2 else { return XCTFail("expected 2 entries, got \(entries.count)") }

        XCTAssertEqual(entries[0].id, UUID(uuidString: "11111111-2222-4333-8444-555555555505"))
        XCTAssertEqual(entries[0].misspellings, ["cooper netties"])
        XCTAssertTrue(entries[0].starred)
        XCTAssertEqual(entries[0].source, .manual)
        XCTAssertEqual(entries[0].createdAt, iso("2026-09-28T10:00:00Z"))
        XCTAssertEqual(entries[0].updatedAt, iso("2026-09-29T11:30:00Z"))

        XCTAssertEqual(entries[1].source, .auto)
        XCTAssertEqual(entries[1].learnedFrom, ["Amar"])
        XCTAssertEqual(entries[1].misspellings, [])
        XCTAssertFalse(entries[1].starred)
    }

    /// A combo trigger (v0.5.4) and the middle mouse button (v0.7.16). Neither
    /// is the default, so a fallback fails.
    func testDictationTriggerFromV0_5_4AndV0_7_16() throws {
        UserDefaults.standard.set(try Data(contentsOf: fixture("v0.5.4/defaults/dictationTrigger.json")), forKey: "dictationTrigger")
        XCTAssertEqual(SettingsStore().dictationTrigger, .combo(KeyShortcut(keyCode: 2, modifiers: [.control, .option], side: .left)))

        UserDefaults.standard.set(try Data(contentsOf: fixture("v0.7.16/defaults/dictationTrigger.json")), forKey: "dictationTrigger")
        XCTAssertEqual(SettingsStore().dictationTrigger, .middleMouse)
    }

    /// Both shortcuts as v0.5.4 saved them, each unlike its default.
    func testShortcutsFromV0_5_4() throws {
        let suite = "SavedDataCompatibilityTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for action in [ShortcutAction.pasteLastTranscript, .meetingToggle] {
            let key = "shortcut.\(action.rawValue)"
            defaults.set(try Data(contentsOf: fixture("v0.5.4/defaults/\(key).json")), forKey: key)
        }
        let store = ShortcutStore(defaults: defaults)
        XCTAssertEqual(store.shortcut(for: .pasteLastTranscript), KeyShortcut(keyCode: 35, modifiers: [.command, .option]))
        XCTAssertEqual(store.shortcut(for: .meetingToggle), KeyShortcut(keyCode: 46, modifiers: [.control, .shift], side: .right))
    }
}
