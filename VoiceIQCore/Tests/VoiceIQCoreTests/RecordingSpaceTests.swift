#if os(macOS)
import Foundation
import os
import XCTest
@testable import VoiceIQCore

final class RecordingSpaceTests: XCTestCase {
    func testStorageStopKeepsSpeakerEvidenceForRetry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MeetingStore(root: root)
        let meta = MeetingMeta(id: MeetingID(), startedAt: Date())
        _ = try store.create(meta: meta)
        let samples = [ScreenNameSample(time: 5, names: ["Maya Patel"])]
        try store.saveForRetry(meta, reason: "Low disk space", samples: samples)
        XCTAssertEqual(store.list().first?.status, .failed("Low disk space"))
        XCTAssertEqual(store.list().first?.failedStep, .transcript)
        XCTAssertEqual(store.loadScreenSamples(id: meta.id), samples)
    }

    @MainActor func testWarnsUntilSpaceRecoversAndStopsAtCriticalSpace() async {
        let folder = URL(fileURLWithPath: "/synthetic/meeting")
        let readings = OSAllocatedUnfairLock<[Int64?]>(initialState: [100_000_000, 99_999_999, nil, 50_000_000, 100_000_000, 49_999_999])
        var events: [RecordingSpace] = []
        let watch = RecordingSpace.watch(folder, interval: .milliseconds(1), read: { url in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(url, folder)
            return readings.withLock { $0.removeFirst() }
        }) { events.append($0) }
        await watch.value
        XCTAssertEqual(events, [.low, .normal, .critical])
    }

    @MainActor func testLateCriticalReadCannotStopANewMeeting() async {
        let folder = URL(fileURLWithPath: "/synthetic/meeting")
        let entered = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        let old = RecordingSpace.watch(folder, read: { _ in
            entered.continuation.yield(())
            XCTAssertEqual(release.wait(timeout: .now() + 5), .success)
            return 0
        }) { _ in XCTFail("A stopped meeting delivered a disk warning or stop") }
        for await _ in entered.stream { break }
        old.cancel()
        var stopped = false
        let next = RecordingSpace.watch(folder, read: { _ in 1 }) { stopped = $0 == .critical }
        await next.value
        release.signal()
        await old.value
        XCTAssertTrue(stopped)
    }

    @MainActor func testBothTracksFailingRequestOnlyOneStop() async {
        var stops = 0
        let stopped = XCTestExpectation(description: "Stop on the main actor")
        let failure = MeetingWriteFailure { stops += 1; stopped.fulfill() }
        XCTAssertFalse(failure.occurred)
        await Task.detached {
            failure.report(CocoaError(.fileWriteOutOfSpace))
            failure.report(CocoaError(.fileWriteUnknown))
        }.value
        XCTAssertTrue(failure.occurred)
        await XCTWaiter.fulfillment(of: [stopped], timeout: 2)
        XCTAssertEqual(stops, 1)
    }

    func testDiskErrorsDuringDownloadIncludeRecordingSpaceOnRetry() {
        let failures: [Error] = [POSIXError(.ENOSPC), CocoaError(.fileWriteOutOfSpace), URLError(.cannotWriteToFile)]
        for (model, reserve) in [(LocalModelManifest.cohereTranscribe2NanoGGUF, Int64(1 << 30)),
                                 (LocalModelManifest.cohereTranscribe2GGUF, Int64(2 << 30))] {
            for failure in failures {
                let error = LocalModelInstallError.normalize(failure, for: model)
                guard case LocalModelInstallError.insufficientSpace(let required) = error else { return XCTFail("\(error)") }
                XCTAssertEqual(required, model.totalBytes + reserve)
            }
        }
    }

    func testMacDownloadsLeaveRoomForRecording() throws {
        let nano = LocalModelManifest.cohereTranscribe2NanoGGUF
        let full = LocalModelManifest.cohereTranscribe2GGUF
        for (models, minimum) in [([nano], nano.totalBytes + (1 << 30)),
                                  ([full], full.totalBytes + (2 << 30)),
                                  ([full, nano], full.totalBytes + nano.totalBytes + (2 << 30))] {
            let folder = URL(fileURLWithPath: "/synthetic/models")
            XCTAssertThrowsError(try LocalModelInstaller.checkFreeSpace(at: folder, for: models) { _ in minimum - 1 }) { error in
                guard case LocalModelInstallError.insufficientSpace(let required) = error else { return XCTFail("\(error)") }
                XCTAssertEqual(required, minimum)
            }
            try LocalModelInstaller.checkFreeSpace(at: folder, for: models) { _ in minimum }
        }
    }
}
#endif
