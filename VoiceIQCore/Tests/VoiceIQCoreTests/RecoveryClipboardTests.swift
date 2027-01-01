import XCTest
@testable import VoiceIQCore

/// Recovered dictations: the queue hands the app their text (so it can copy
/// it), the History row is still written, and the pill names where the text is.
@MainActor
final class RecoveryClipboardTests: XCTestCase {
    private var root: URL!
    private var store: HistoryStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecoveryClipboardTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = try HistoryStore(databaseURL: root.appendingPathComponent("history.sqlite"))
    }

    override func tearDown() async throws {
        store = nil
        try? FileManager.default.removeItem(at: root)
        UserDefaults.standard.removeObject(forKey: "copyRecoveredToClipboard")
    }

    /// Transcribes each recording to the text written next to its audio.
    private struct FolderTranscription: TranscriptionServicing {
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
            let text = try String(contentsOf: audioURL.deletingLastPathComponent().appendingPathComponent("expected.txt"), encoding: .utf8)
            let body = context.withoutStopPhrase(text)
            return TranscriptionResult(rawTranscript: "um " + body, cleanedTranscript: body, modelID: "fake")
        }
    }

    private struct OfflineTranscription: TranscriptionServicing {
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
            throw TranscriptionError.offline
        }
    }

    private struct EmptyTranscription: TranscriptionServicing {
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
            throw TranscriptionError.emptyTranscript
        }
    }

    @discardableResult
    private func queuedSession(_ text: String, secondsAgo: TimeInterval, rawTranscript: String? = nil) throws -> SessionMeta {
        var meta = SessionMeta(id: UUID(), startedAt: Date().addingTimeInterval(-secondsAgo), status: .queuedForRetry)
        meta.errorCode = "offline"
        meta.audioDurationSeconds = 3
        meta.rawTranscript = rawTranscript
        let folder = root.appendingPathComponent(meta.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([0]).write(to: FileLayout.audioCAF(in: folder))
        try text.write(to: folder.appendingPathComponent("expected.txt"), atomically: true, encoding: .utf8)
        meta.write(to: folder)
        store.upsert(meta: meta, folder: folder)
        return meta
    }

    func testDrainHandsOverRecoveredTextOldestFirstAndKeepsHistory() async throws {
        let older = try queuedSession("First one.", secondsAgo: 60)
        let newer = try queuedSession("Second one.", secondsAgo: 10)
        let queue = RetryQueue(store: store, transcription: FolderTranscription())
        var delivered: [[String]] = []
        queue.onDrained = { delivered.append($0) }

        await queue.drain()

        XCTAssertEqual(delivered, [["First one.", "Second one."]])
        for (meta, text) in [(older, "First one."), (newer, "Second one.")] {
            let record = try XCTUnwrap(store.record(id: meta.id.uuidString))
            XCTAssertEqual(record.status, SessionMeta.Status.recovered.rawValue)
            XCTAssertEqual(record.cleanedTranscript, text)
        }
    }

    func testDrainHandsOverTextThatWasAlreadyTranscribed() async throws {
        try queuedSession("unused", secondsAgo: 5, rawTranscript: "Saved before the crash.")
        let queue = RetryQueue(store: store, transcription: OfflineTranscription())
        var delivered: [String] = []
        queue.onDrained = { delivered = $0 }

        await queue.drain()

        XCTAssertEqual(delivered, ["Saved before the crash."])
    }

    func testOfflineDrainHandsOverNothing() async throws {
        let meta = try queuedSession("Never reached.", secondsAgo: 5)
        let queue = RetryQueue(store: store, transcription: OfflineTranscription())
        var called = false
        queue.onDrained = { _ in called = true }

        await queue.drain()

        XCTAssertFalse(called)
        XCTAssertEqual(store.record(id: meta.id.uuidString)?.status, SessionMeta.Status.queuedForRetry.rawValue)
    }

    func testApprovalWhileOnlineRestartsWaitingDictations() async throws {
        let queue = RetryQueue(store: store, transcription: FolderTranscription(), hasKey: { true })
        var delivered: [String] = []
        queue.onDrained = { delivered += $0 }
        queue.start()
        // After launch, a second change must work without a network transition.
        for (index, text) in ["Approved.", "Switched."].enumerated() {
            try queuedSession(text, secondsAgo: 5)
            if index == 0 {
                NotificationCenter.default.post(name: .apiKeySaved, object: nil)
            } else {
                NotificationCenter.default.post(name: .gtSettingDidChange, object: SettingsStore.cloudProviderKey)
            }
            for _ in 0..<100 where delivered.count <= index { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(delivered.last, text)
        }
        XCTAssertEqual(delivered, ["Approved.", "Switched."])
    }

    func testRetryReplacesApprovalReasonAndHonorsAudioRetention() async throws {
        let old = UserDefaults.standard.object(forKey: "audioRetentionDays")
        defer { UserDefaults.standard.set(old, forKey: "audioRetentionDays") }
        SettingsStore().setAudioRetentionDays(-1)
        var meta = try queuedSession("Recovered.", secondsAgo: 1)
        let folder = root.appendingPathComponent(meta.id.uuidString, isDirectory: true)
        meta.errorCode = "approval"
        meta.write(to: folder)
        store.upsert(meta: meta, folder: folder)
        await RetryQueue(store: store, transcription: OfflineTranscription()).drain()
        XCTAssertEqual(store.record(id: meta.id.uuidString)?.errorCode, "offline")
        XCTAssertEqual(SessionMeta.read(from: folder)?.errorCode, "offline")
        XCTAssertTrue(FileManager.default.fileExists(atPath: FileLayout.audioCAF(in: folder).path))
        await RetryQueue(store: store, transcription: FolderTranscription()).drain()
        XCTAssertEqual(SessionMeta.read(from: folder)?.cleanedTranscript, "Recovered.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: FileLayout.audioCAF(in: folder).path))
    }

    func testRejectedQueuedDictationNeedsManualRetry() async throws {
        let meta = try queuedSession("Rejected.", secondsAgo: 1)
        var service = DictationCoordinatorTests.FakeTranscription()
        service.result = .failure(.auth)
        let queue = RetryQueue(store: store, transcription: service)
        await queue.drain()
        await queue.drain()
        XCTAssertEqual(service.audioCalls.value, 1)
        XCTAssertEqual(store.record(id: meta.id.uuidString)?.errorCode, "auth")
        XCTAssertTrue(store.retryableRecords().isEmpty)
    }

    func testDrainReportsBlockerAfterRecoveredText() async throws {
        try queuedSession("Earlier", secondsAgo: 10, rawTranscript: "Earlier")
        try queuedSession("Waiting", secondsAgo: 1)
        var service = DictationCoordinatorTests.FakeTranscription()
        service.result = .failure(.approvalRequired)
        let queue = RetryQueue(store: store, transcription: service)
        var notices: [String] = []
        queue.onDrained = { notices += $0 }
        queue.onDrainBlocked = { _ in notices.append("Blocked") }
        await queue.drain()
        XCTAssertEqual(notices, ["Earlier", "Blocked"])
    }

    func testRecoveryOfExistingWordsHonorsNeverKeepAudio() async throws {
        let old = UserDefaults.standard.object(forKey: "audioRetentionDays")
        defer { UserDefaults.standard.set(old, forKey: "audioRetentionDays") }
        SettingsStore().setAudioRetentionDays(-1)
        var meta = try queuedSession("Unused", secondsAgo: 5, rawTranscript: "Earlier")
        let folder = root.appendingPathComponent(meta.id.uuidString, isDirectory: true)
        meta.status = .transcribing
        meta.write(to: folder)
        store.upsert(meta: meta, folder: folder)
        await RecoveryScanner(store: store, transcription: OfflineTranscription(), recordingsRoot: root).scanAndRecover()
        XCTAssertEqual(store.record(id: meta.id.uuidString)?.displayText, "Earlier")
        XCTAssertFalse(FileManager.default.fileExists(atPath: FileLayout.audioCAF(in: folder).path))
    }

    func testDeletedDictationCannotReturnFromAnInFlightRetry() async throws {
        let meta = try queuedSession("Deleted.", secondsAgo: 1)
        var service = DictationCoordinatorTests.FakeTranscription()
        service.during = { [store] in store?.delete(id: meta.id.uuidString, removeFolder: true) }
        let queue = RetryQueue(store: store, transcription: service)
        queue.onDrained = { _ in XCTFail("Deleted text must not reach the clipboard") }
        await queue.drain()
        XCTAssertNil(store.record(id: meta.id.uuidString))
    }

    func testOfflineRecordingsNeverReachTranscriptionAfterUpgrade() async throws {
        let queue = RetryQueue(store: store, transcription: FolderTranscription(), hasKey: { true })
        for status in [SessionMeta.Status.transcribing, .queuedForRetry, .inserted] {
            var meta = try queuedSession("Should not be sent", secondsAgo: 5, rawTranscript: status == .inserted ? "Saved" : nil)
            meta.status = status
            let folder = root.appendingPathComponent(meta.id.uuidString)
            meta.write(to: folder)
            let url = FileLayout.metaJSON(in: folder)
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            json["tinyASR"] = ["packName": "en-ru-uk.tzf.gz", "language": "en", "live": true, "meetings": false] as [String: Any]
            try JSONSerialization.data(withJSONObject: json).write(to: url)
            store.upsert(meta: meta, folder: folder)
            await RecoveryScanner(store: store, transcription: FolderTranscription(), recordingsRoot: root).scanAndRecover()
            await queue.drain()
            let record = try XCTUnwrap(store.record(id: meta.id.uuidString))
            XCTAssertFalse(RetryQueue.canRetry(record))
            _ = await queue.retrySingle(record)
            let saved = try XCTUnwrap(SessionMeta.read(from: folder))
            XCTAssertEqual(saved.rawTranscript, meta.rawTranscript)
            XCTAssertEqual(saved.status, status == .inserted ? .inserted : .failed)
            XCTAssertTrue(FileManager.default.fileExists(atPath: FileLayout.audioCAF(in: folder).path))
        }
    }

    func testRetryAndRecoveryUseTheRecordedVoiceStop() async throws {
        let phrase = try XCTUnwrap(StopPhrase("finish now"))
        for interrupted in [false, true] {
            var meta = try queuedSession(interrupted ? "Send it. Finnish now." : "Send it! Finish now.", secondsAgo: 5)
            meta.voiceStop = VoiceStop(phrase: phrase, body: "Send it.")
            if interrupted { meta.status = .transcribing }
            let folder = root.appendingPathComponent(meta.id.uuidString, isDirectory: true)
            meta.write(to: folder)
            store.upsert(meta: meta, folder: folder)
            if interrupted {
                await RecoveryScanner(store: store, transcription: FolderTranscription(), recordingsRoot: root).scanAndRecover()
            } else {
                let record = try XCTUnwrap(store.record(id: meta.id.uuidString))
                _ = await RetryQueue(store: store, transcription: FolderTranscription()).retrySingle(record)
            }
            XCTAssertEqual(SessionMeta.read(from: folder)?.cleanedTranscript, interrupted ? "Send it." : "Send it!")
        }
    }

    func testManualRetryReturnsTheNewText() async throws {
        let meta = try queuedSession("Retried text.", secondsAgo: 5)
        let queue = RetryQueue(store: store, transcription: FolderTranscription())
        let record = try XCTUnwrap(store.record(id: meta.id.uuidString))

        guard case .recovered(let text) = await queue.retrySingle(record) else {
            return XCTFail("expected a recovered outcome")
        }
        XCTAssertEqual(text, "Retried text.")
        XCTAssertEqual(store.record(id: meta.id.uuidString)?.cleanedTranscript, "Retried text.")
    }

    /// The launch recovery scan leaves the app's own running dictation
    /// alone: it is unfinished, not interrupted.
    func testRecoverySparesTheActiveSession() async throws {
        var folders: [URL] = []
        for text in ["Interrupted.", "Still recording."] {
            let meta = try queuedSession(text, secondsAgo: text == "Interrupted." ? 60 : 5)
            var interrupted = meta
            interrupted.status = .recording
            let folder = root.appendingPathComponent(meta.id.uuidString, isDirectory: true)
            interrupted.write(to: folder)
            store.upsert(meta: interrupted, folder: folder)
            folders.append(folder)
        }
        let active = folders[1]
        let scanner = RecoveryScanner(store: store, transcription: FolderTranscription(), recordingsRoot: root)
        await scanner.scanAndRecover(sparing: { [active] })

        let live = try XCTUnwrap(SessionMeta.read(from: active))
        XCTAssertEqual(live.status, .recording, "the running dictation's meta is untouched")
        XCTAssertNil(live.rawTranscript)
        XCTAssertEqual(SessionMeta.read(from: folders[0])?.status, .recovered, "a real interrupted one is still recovered")
    }

    /// Launch recovery of a dictation the model heard no words in: it fails
    /// as empty and is not queued, so no later drain can send its audio to
    /// AssemblyAI while the model is busy.
    func testEmptyRecoveryIsNotQueued() async throws {
        let meta = try queuedSession("", secondsAgo: 60)
        var interrupted = meta
        interrupted.status = .recording
        let folder = root.appendingPathComponent(meta.id.uuidString, isDirectory: true)
        interrupted.write(to: folder)
        store.upsert(meta: interrupted, folder: folder)

        await RecoveryScanner(store: store, transcription: EmptyTranscription(), recordingsRoot: root).scanAndRecover()

        let after = try XCTUnwrap(SessionMeta.read(from: folder))
        XCTAssertEqual(after.status, .failed)
        XCTAssertEqual(after.errorCode, "empty")
    }

    /// Retry is offered only when it can do something: a recording to
    /// transcribe again, or the words of an unfinished dictation. A finished
    /// one whose audio is gone would only fail.
    func testRetryIsOfferedOnlyWithSomethingToRetry() throws {
        func offered(_ meta: SessionMeta) throws -> Bool {
            RetryQueue.canRetry(try XCTUnwrap(store.record(id: meta.id.uuidString)))
        }
        func dropAudio(_ meta: SessionMeta) throws {
            try FileManager.default.removeItem(at: FileLayout.audioCAF(in: root.appendingPathComponent(meta.id.uuidString)))
        }
        let withAudio = try queuedSession("a", secondsAgo: 5)
        XCTAssertTrue(try offered(withAudio))

        var finished = try queuedSession("b", secondsAgo: 4, rawTranscript: "b")
        finished.status = .inserted
        let folder = root.appendingPathComponent(finished.id.uuidString, isDirectory: true)
        finished.write(to: folder); store.upsert(meta: finished, folder: folder)
        try dropAudio(finished)
        XCTAssertFalse(try offered(finished))

        let unfinished = try queuedSession("c", secondsAgo: 3, rawTranscript: "c")
        try dropAudio(unfinished)
        XCTAssertTrue(try offered(unfinished))

        let nothing = try queuedSession("d", secondsAgo: 2)
        try dropAudio(nothing)
        XCTAssertFalse(try offered(nothing))
    }

    func testPillNamesTheClipboardOnlyWhenCopied() {
        XCTAssertEqual(RecoveryNotice.message(for: .queue(count: 1), copied: true),
                       "Your queued dictation is ready — copied to the clipboard")
        XCTAssertEqual(RecoveryNotice.message(for: .queue(count: 1), copied: false),
                       "Your queued dictation is ready — it's in History")
        XCTAssertEqual(RecoveryNotice.message(for: .queue(count: 3), copied: true),
                       "3 queued dictations are ready — copied to the clipboard")
        XCTAssertEqual(RecoveryNotice.message(for: .queue(count: 3), copied: false),
                       "3 queued dictations are ready — they're in History")
        XCTAssertEqual(RecoveryNotice.message(for: .retry, copied: true),
                       "Transcribed again — copied to the clipboard")
        XCTAssertEqual(RecoveryNotice.message(for: .retry, copied: false),
                       "Transcribed again — the new text is in History")
        XCTAssertEqual(RecoveryNotice.message(for: .relaunch, copied: true),
                       "Recovered your last dictation — copied to the clipboard")
        XCTAssertEqual(RecoveryNotice.message(for: .relaunch, copied: false),
                       "Recovered your last dictation — it's in History")
    }

    func testClipboardTextKeepsOrderAndSkipsEmpty() {
        XCTAssertEqual(RecoveryNotice.clipboardText([" First. ", "", "Second.\n"]), "First.\n\nSecond.")
        XCTAssertNil(RecoveryNotice.clipboardText(["", "  \n"]))
        XCTAssertNil(RecoveryNotice.clipboardText([]))
    }

    func testCopySettingIsOnByDefaultAndKeepsAnExplicitOff() {
        let settings = SettingsStore()
        UserDefaults.standard.removeObject(forKey: "copyRecoveredToClipboard")
        XCTAssertTrue(settings.copyRecoveredToClipboard, "no stored choice means the default, On")

        let posted = expectation(description: "setting change posted")
        let observer = NotificationCenter.default.addObserver(forName: .gtSettingDidChange, object: nil, queue: nil) { note in
            if note.object as? String == "copyRecoveredToClipboard" { posted.fulfill() }
        }
        settings.setCopyRecoveredToClipboard(false)
        wait(for: [posted], timeout: 1)
        NotificationCenter.default.removeObserver(observer)
        XCTAssertFalse(settings.copyRecoveredToClipboard, "an explicit Off is kept")
    }
}
