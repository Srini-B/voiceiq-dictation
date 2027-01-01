import AVFoundation
import XCTest
@testable import VoiceIQCore

/// Rename…, Copy prompt for an AI agent, and the warning for a call whose
/// other side was never heard, in the Meetings window.
final class MeetingRenameTests: XCTestCase {
    private var root: URL!
    private var store: MeetingStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MeetingRenameTests-\(UUID().uuidString)")
        store = MeetingStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func finishedMeeting() throws -> MeetingID {
        var meta = MeetingMeta(id: MeetingID(), startedAt: Date(timeIntervalSinceReferenceDate: 800_000_000))
        _ = try store.create(meta: meta)
        try store.save(transcript: [TranscriptSegment(speaker: "s1", text: "Pricing ships in May.", chunkIndex: 0, start: 4)], id: meta.id)
        try store.save(notes: MeetingNotes(title: "Pricing sync", summary: "s", decisions: [], actions: [], notes: []), id: meta.id)
        meta.status = .done; meta.title = "Pricing sync"
        try store.save(meta: meta)
        return meta.id
    }

    private func meta(_ id: MeetingID) throws -> MeetingMeta { try XCTUnwrap(store.list().first { $0.id == id }) }

    @MainActor func testRedoDoesNotSendAnOfflineMeetingOrDiscardItsCache() throws {
        let id = try finishedMeeting()
        var saved = try meta(id)
        saved.tinyASR = LegacyOfflineRoute(packName: "en-ru-uk.tzf.gz", language: "en", live: false, meetings: true)
        try store.save(meta: saved)
        let cache = try XCTUnwrap(store.folder(for: id)).appendingPathComponent("transcribe-old")
        try Data([42]).write(to: cache)
        let engine = MeetingEngine(clients: .keyless, store: store, hasKey: { true })
        engine.retry(id: id, fresh: true)
        XCTAssertFalse(engine.isBusy(id))
        XCTAssertEqual(try Data(contentsOf: cache), Data([42]))
        XCTAssertEqual(try store.loadTranscript(id: id).first?.text, "Pricing ships in May.")
        XCTAssertEqual(try meta(id).status, .done)
    }

    @MainActor func testOfflineUpgradeKeepsSavedNotesWorkAndRetiresDownloadInstructions() throws {
        var notes = try meta(finishedMeeting())
        notes.tinyASR = LegacyOfflineRoute(packName: "en-ru-uk.tzf.gz", meetings: true)
        notes.status = .summarizing
        notes.waitsForService = .transcript
        try store.save(meta: notes)
        var failed = MeetingMeta(id: MeetingID(), startedAt: Date(), status: .failed("Download a pack and retry"))
        failed.tinyASR = notes.tinyASR
        failed.failedStep = .transcript
        _ = try store.create(meta: failed)
        _ = MeetingEngine(clients: .keyless, store: store, hasKey: { false })
        XCTAssertEqual(try meta(notes.id).waitsForService, .notes)
        XCTAssertEqual(try meta(notes.id).failedStep, .notes)
        XCTAssertEqual(try store.loadTranscript(id: notes.id).first?.text, "Pricing ships in May.")
        XCTAssertEqual(try meta(failed.id).status, .failed(LegacyOfflineRoute.notice))
    }

    /// A meeting the app died on while transcribing or writing notes fails as
    /// interrupted at the next launch instead of showing "Making notes" forever;
    /// the one that was writing notes keeps its transcript, so Retry writes the notes.
    @MainActor func testAMeetingInterruptedWhileWritingUpFailsAtLaunch() throws {
        var notes = MeetingMeta(id: MeetingID(), startedAt: Date(), status: .summarizing)
        var transcribing = MeetingMeta(id: MeetingID(), startedAt: Date(), status: .transcribing)
        transcribing.failedStep = .notes  // a notes failure before Redo transcript and notes
        _ = try store.create(meta: notes); _ = try store.create(meta: transcribing)
        _ = MeetingEngine(clients: .keyless, store: store, hasKey: { false })
        notes = try meta(notes.id); transcribing = try meta(transcribing.id)
        XCTAssertEqual(notes.status, .failed("VoiceiQ closed while writing the notes. The transcript is saved. Press Retry to write them."))
        XCTAssertEqual(notes.failedStep, .notes)
        XCTAssertEqual(transcribing.status, .failed("VoiceiQ closed while transcribing. The recording is saved. Press Retry to transcribe it."))
        XCTAssertEqual(transcribing.failedStep, .transcript)
    }

    /// Only Stop records the length, so a recording the app died on listed as
    /// "0 s" (release smoke test, 2026-11-29). It takes the longer track's,
    /// and so does a failed one an earlier build already recovered at 0 s.
    /// A done one waits for sync's first fetch, or the repair would win a
    /// sync conflict.
    @MainActor func testARecordingInterruptedAtLaunchTakesItsTracksLength() throws {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let meeting = MeetingMeta(id: MeetingID(), startedAt: start, status: .recording)
        let folder = try store.create(meta: meeting)
        try writeTrack("mic.caf", seconds: 12, in: folder)
        try writeTrack("system.caf", seconds: 20, in: folder)
        // As 0.7.18 left it: failed, 0 s, ended when it started.
        var earlier = MeetingMeta(id: MeetingID(), startedAt: start, status: .failed("interrupted"))
        earlier.endedAt = start
        try writeTrack("system.caf", seconds: 30, in: try store.create(meta: earlier))
        var retried = earlier
        retried.id = MeetingID(); retried.status = .done
        try writeTrack("system.caf", seconds: 30, in: try store.create(meta: retried))
        var imported = MeetingMeta(id: MeetingID(), startedAt: start, status: .done)
        imported.importedFrom = "Voice Memos"
        try writeTrack("mic.caf", seconds: 40, in: try store.create(meta: imported))

        _ = MeetingEngine(clients: .keyless, store: store, hasKey: { false })
        let recovered = try meta(meeting.id)
        XCTAssertEqual(recovered.durationSeconds, 20, accuracy: 0.01)
        XCTAssertEqual(recovered.endedAt, start.addingTimeInterval(20))
        let repaired = try meta(earlier.id)
        XCTAssertEqual(repaired.durationSeconds, 30, accuracy: 0.01)
        XCTAssertEqual(repaired.endedAt, start.addingTimeInterval(30))
        XCTAssertEqual(repaired.status, .failed("interrupted"))
        XCTAssertEqual(try meta(retried.id).durationSeconds, 0)
        XCTAssertEqual(try meta(imported.id).durationSeconds, 0)

        // Once sync has read its iCloud copy, the done one is repaired too.
        XCTAssertEqual(store.unmeasuredDoneMeetings(), [retried.id])
        store.measureDoneMeetings()
        XCTAssertEqual(store.unmeasuredDoneMeetings(), [])
        let measured = try meta(retried.id)
        XCTAssertEqual(measured.durationSeconds, 30, accuracy: 0.01)
        XCTAssertEqual(measured.endedAt, start.addingTimeInterval(30))
        XCTAssertEqual(measured.status, .done)
        XCTAssertEqual(try meta(imported.id).durationSeconds, 0)
    }

    func testARenameOutlivesRedoNotesAndEmptyPutsTheNotesTitleBack() throws {
        let id = try finishedMeeting()
        try store.renameMeeting(id: id, title: "  Q3 pricing with Priya \n")
        XCTAssertEqual(try MeetingStore(root: root).list().first?.shownTitle(), "Q3 pricing with Priya")

        // Redo notes, as `MeetingEngine` saves them: new notes, their title into meta.title.
        let notes = MeetingNotes(title: "Pricing follow-up", summary: "s", decisions: [], actions: [], notes: [])
        try store.save(notes: notes, id: id)
        var redone = try meta(id)
        redone.title = notes.title
        try store.save(meta: redone)
        XCTAssertEqual(try meta(id).shownTitle(notes: try store.loadNotes(id: id)), "Q3 pricing with Priya")
        XCTAssertTrue(try store.markdown(id: id, parts: .notes).hasPrefix("# Q3 pricing with Priya\n"))

        try store.renameMeeting(id: id, title: " ")
        XCTAssertEqual(try meta(id).shownTitle(notes: try store.loadNotes(id: id)), "Pricing follow-up")
    }

    func testARenameSyncsAndAgentsSeeIt() throws {
        let id = try finishedMeeting()
        store.markSent(try XCTUnwrap(store.synced(id: id)), systemFields: Data("fields".utf8))
        try store.renameMeeting(id: id, title: "Q3 pricing")
        XCTAssertEqual(store.pendingUploads(), [id])

        // Another device that had the meeting unchanged takes the renamed copy.
        let other = MeetingStore(root: root.appendingPathComponent("other"))
        other.applyFromCloud(try XCTUnwrap(store.synced(id: id)), systemFields: Data("fields".utf8))
        XCTAssertEqual(other.list().first?.shownTitle(), "Q3 pricing")

        let library = AgentLibrary(history: nil, meetings: store)
        XCTAssertEqual(try library.meeting(id.uuid.uuidString).meeting.title, "Q3 pricing")
        XCTAssertEqual(library.meetings(query: nil, since: nil, limit: 5).first?.title, "Q3 pricing")
        XCTAssertEqual(library.meetings(query: "q3", since: nil, limit: 5).map(\.id), [id.uuid.uuidString])
    }

    func testTheAgentPromptNamesToolsAgentAccessHasAndTheMeetingsID() throws {
        let id = MeetingID()
        let prompt = AgentAPI.meetingPrompt(id: id, title: "Q3 pricing")
        let tools = AgentAPI.tools.compactMap { $0["name"] as? String }
        for tool in ["get_meeting", "list_meetings"] {
            XCTAssertTrue(tools.contains(tool), tool)
            XCTAssertTrue(prompt.contains(tool), tool)
        }
        XCTAssertTrue(prompt.contains("\"\(id.uuid.uuidString)\""))
    }

    private func writeSystemTrack(seconds: Double, soundAt: Int? = nil, level: Int16 = 1_000) throws -> URL {
        let folder = root.appendingPathComponent("call", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeTrack("system.caf", seconds: seconds, in: folder, soundAt: soundAt, level: level)
        return folder
    }

    private func writeTrack(_ name: String, seconds: Double, in folder: URL, soundAt: Int? = nil, level: Int16 = 1_000) throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: TrackAudio.sampleRate, channels: 1, interleaved: true)!
        let file = try AVAudioFile(forWriting: folder.appendingPathComponent(name), settings: format.settings,
                                   commonFormat: .pcmFormatInt16, interleaved: true)
        let frames = AVAudioFrameCount(seconds * TrackAudio.sampleRate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.int16ChannelData?[0])
        samples.update(repeating: 0, count: Int(frames))
        if let soundAt { samples[soundAt] = level }
        try file.write(from: buffer)
    }

    func testOnlyALongCallWithAQuietSystemTrackIsUnheard() throws {
        let call = MeetingMeta(id: MeetingID(), startedAt: Date(), source: .app(bundleID: "us.zoom.xos", name: "zoom.us"),
                               durationSeconds: 90, status: .done)
        let silent = try writeSystemTrack(seconds: 90)
        XCTAssertEqual(SilentSystemAudio.check(call, folder: silent), .zeros)

        var byHand = call
        byHand.source = nil
        XCTAssertNil(SilentSystemAudio.check(byHand, folder: silent))
        var short = call
        short.durationSeconds = 45
        XCTAssertNil(SilentSystemAudio.check(short, folder: silent))
        XCTAssertNil(SilentSystemAudio.check(call, folder: root.appendingPathComponent("no-audio")))

        // Noise near −80 dBFS, as m2 and m3 of the live-call probe wrote, heard nobody, with the permission granted.
        let noise = try writeSystemTrack(seconds: 90, soundAt: 80 * 16_000, level: 3)
        XCTAssertEqual(SilentSystemAudio.check(call, folder: noise), .quiet)
        // A Meet call's speech peaked near −60 dBFS (TrackAudio.gain): heard.
        let meet = try writeSystemTrack(seconds: 90, soundAt: 80 * 16_000, level: 32)
        XCTAssertNil(SilentSystemAudio.check(call, folder: meet))
    }
}
