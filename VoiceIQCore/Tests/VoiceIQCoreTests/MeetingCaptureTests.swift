import AVFoundation
import XCTest
#if os(macOS)
import CoreAudio
#endif
@testable import VoiceIQCore

final class MeetingCaptureTests: XCTestCase {
    #if os(macOS)
    func testLateFirstMicBufferKeepsRemoteTimeline() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let failure = MeetingWriteFailure {}
        let mic = MicTap(url: folder.appendingPathComponent("mic.caf"), failure: failure, source: nil) { _ in }
        let system = SystemAudioTap(url: folder.appendingPathComponent("system.caf"), failure: failure, clock: mic.clock)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        input.frameLength = 16_000
        input.floatChannelData![0].update(repeating: 0.25, count: 16_000)
        mic.clock.captureStarted(at: 10) // Device started, no callbacks yet.
        var remoteFrames = 0
        for second in 10..<15 {
            let remote = try XCTUnwrap(system.accept(input, at: Double(second)))
            remoteFrames += (remote.padding ?? 0) + Int(remote.audio.frameLength)
        }
        XCTAssertEqual(remoteFrames, 80_000)
        let first = try XCTUnwrap(mic.accept(input, at: 15))
        XCTAssertEqual(first.padding ?? 0, remoteFrames)
        XCTAssertNil(mic.accept(input, at: 16)?.padding)
    }

    func testMissingMicWarningClearsEvenOnDigitalSilence() throws {
        let mic = MicTap(url: FileManager.default.temporaryDirectory.appendingPathComponent("mic.caf"),
                         failure: MeetingWriteFailure {}, source: nil) { _ in }
        mic.clock.captureStarted(at: 10)
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 10))
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 14.99))
        XCTAssertTrue(mic.missingBuffers(muted: false, now: 15))
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160))
        input.frameLength = 160
        input.floatChannelData![0].update(repeating: 0, count: 160)
        XCTAssertNotNil(mic.accept(input, at: 15))
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 15.1))
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 22))
    }

    func testShortExcludedDictationRestartsMicGraceBetweenTicks() {
        let mic = MicTap(url: FileManager.default.temporaryDirectory.appendingPathComponent("mic.caf"),
                         failure: MeetingWriteFailure {}, source: nil) { _ in }
        mic.clock.captureStarted(at: 10)
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 10))
        mic.excludeDictation(true, at: 14.2)
        mic.excludeDictation(false, at: 14.7)
        mic.finishDictationDrain()
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 15))
        XCTAssertTrue(mic.missingBuffers(muted: false, now: 19.7))
    }

    func testFirstMicBufferAfterMutePauseAndRouteChange() throws {
        let mic = MicTap(url: FileManager.default.temporaryDirectory.appendingPathComponent("mic.caf"),
                         failure: MeetingWriteFailure {}, source: nil) { _ in }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160))
        mic.clock.captureStarted(at: 10)
        XCTAssertNil(mic.accept(input, at: 10)) // Empty callback.
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 10))
        XCTAssertFalse(mic.missingBuffers(muted: true, now: 16))
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 20))
        mic.excludeDictation(true, at: 21)
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 26))
        mic.excludeDictation(false, at: 26)
        mic.finishDictationDrain()
        mic.clock.setPaused(true, at: 27)
        input.frameLength = 160
        input.floatChannelData![0].update(repeating: 0.00001, count: 160)
        XCTAssertNil(mic.accept(input, at: 30))
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 40))
        mic.clock.setPaused(false, at: 47)
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 47))
        XCTAssertTrue(mic.missingBuffers(muted: false, now: 52))
        XCTAssertNil(mic.accept(input, at: 46))
        XCTAssertTrue(mic.missingBuffers(muted: false, now: 53))
        XCTAssertEqual(mic.accept(input, at: 53)?.padding, 23 * 16_000)
        XCTAssertFalse(mic.missingBuffers(muted: false, now: 54))

        // A replacement input continues the file, excluding the same pause.
        var replacement = MeetingClock.Track()
        XCTAssertTrue(replacement.waitingForBuffer)
        let next = replacement.accept(input, at: 55, clock: mic.clock.snapshot, written: 368_160)
        XCTAssertEqual(next?.padding, 31_840)
        XCTAssertFalse(replacement.waitingForBuffer)
    }

    @MainActor func testWriteFailureClosesBothInputsBeforeStopRuns() throws {
        let failure = MeetingWriteFailure {}
        let folder = FileManager.default.temporaryDirectory
        let mic = MicTap(url: folder.appendingPathComponent("mic.caf"), failure: failure, source: nil) { _ in }
        let system = SystemAudioTap(url: folder.appendingPathComponent("system.caf"), failure: failure, clock: mic.clock)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        input.frameLength = 480
        let start = MeetingClock.now
        XCTAssertNotNil(mic.accept(input, at: start))
        XCTAssertNotNil(system.accept(input, at: start))
        // Simulate ENOSPC after only part of a resume gap was written. The
        // main actor cannot run the scheduled Stop until this test yields.
        mic.clock.setPaused(true, at: start + 2)
        mic.clock.setPaused(false, at: start + 7)
        XCTAssertNotNil(mic.accept(input, at: start + 7)?.padding)
        failure.report(POSIXError(.ENOSPC))
        XCTAssertNil(mic.accept(input, at: start + 7.01))
        XCTAssertNil(system.accept(input, at: start + 7.01))
    }

    func testSlowMicStartupDoesNotBecomeElapsedTimeOrResumePadding() throws {
        let mic = MicTap(url: FileManager.default.temporaryDirectory.appendingPathComponent("mic.caf"),
                         failure: MeetingWriteFailure {}, source: nil) { _ in }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        input.frameLength = 480
        let first = MeetingClock.now + 8
        XCTAssertEqual(mic.clock.snapshot.elapsed(at: first), 0)
        XCTAssertNotNil(mic.accept(input, at: first))
        XCTAssertNotNil(mic.accept(input, at: first + 0.25))
        mic.clock.setPaused(true, at: first + 0.5)
        XCTAssertEqual(mic.clock.snapshot.elapsed(at: first + 3), 0.5, accuracy: 0.0001)
        mic.clock.setPaused(false, at: first + 4)
        // No writer in this probe: the active half second alone needs filling.
        XCTAssertEqual(mic.accept(input, at: first + 4)?.padding, 8_000)
    }
    #endif

    func testCaptureStartingDuringPauseCountsFromResume() {
        let clock = MeetingClock()
        clock.setPaused(true, at: 10)
        clock.captureStarted(at: 12)
        clock.setPaused(false, at: 20)
        XCTAssertEqual(clock.snapshot.elapsed(at: 21), 1)

        let delayed = MeetingClock()
        delayed.setPaused(true, at: 10)
        delayed.setPaused(false, at: 20)
        delayed.captureStarted(at: 19.5)
        XCTAssertEqual(delayed.snapshot.elapsed(at: 21), 1)

        let repeated = MeetingClock()
        repeated.setPaused(true, at: 10)
        repeated.setPaused(false, at: 20)
        repeated.setPaused(true, at: 25)
        repeated.captureStarted(at: 19.5)
        repeated.setPaused(false, at: 30)
        XCTAssertEqual(repeated.snapshot.elapsed(at: 31), 1)
    }

    func testRepeatedPausesKeepBothFilesOnActiveTimeAndExcludeQueuedSpeech() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        let clock = MeetingClock(start: 10)
        let urls = ["mic.caf", "system.caf"].map { folder.appendingPathComponent($0) }
        let writers = try urls.map { try CAFWriter(url: $0, format: format) }
        var tracks = [MeetingClock.Track(), MeetingClock.Track()]
        var frames: [Int64] = [0, 0]
        func feed(_ side: Int, _ time: Double?, _ value: Int16, count: Int = 4_000, privatePrefix: Int = 0) throws {
            let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            input.frameLength = input.frameCapacity
            input.int16ChannelData![0].update(repeating: value, count: count)
            input.int16ChannelData![0].update(repeating: 999, count: privatePrefix)
            guard let chunk = tracks[side].accept(input, at: time, clock: clock.snapshot, written: frames[side]) else { return }
            let pad = chunk.padding ?? 0
            try writers[side].padMeeting(frames: pad, format: format, written: &frames[side])
            try writers[side].write(chunk.audio)
            frames[side] += Int64(chunk.audio.frameLength)
        }
        try feed(0, 10, 11)
        try feed(1, 10, 21, count: 3_000)
        clock.setPaused(true, at: 10.25)
        clock.setPaused(true, at: 11)
        for side in 0...1 { try feed(side, 12, 999) }
        XCTAssertEqual(clock.snapshot.elapsed(at: 19), 0.25)
        clock.setPaused(false, at: 20)
        try feed(1, 19.75, 999)
        var invalid = AudioTimeStamp()
        invalid.mHostTime = AVAudioTime.hostTime(forSeconds: 21)
        try feed(0, MeetingClock.inputTime(invalid), 999)
        try feed(0, 19.875, 12, count: 6_000, privatePrefix: 2_000)
        try feed(1, 20, 22)
        clock.setPaused(true, at: 20.25)
        clock.setPaused(false, at: 32)
        try feed(0, 32, 13)
        try feed(1, 31.9375, 23, count: 5_000, privatePrefix: 1_000)
        clock.setPaused(true, at: 32.25)
        for side in 0...1 {
            try feed(side, 40, 999)
            writers[side].close()
            let file = try AVAudioFile(forReading: urls[side], commonFormat: .pcmFormatInt16, interleaved: true)
            XCTAssertEqual(file.length, 12_000)
            XCTAssertEqual(Double(file.length) / 16_000, clock.snapshot.elapsed(at: 50))
            let saved = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 12_000)!
            try file.read(into: saved)
            let samples = UnsafeBufferPointer(start: saved.int16ChannelData![0], count: Int(saved.frameLength))
            for (index, sample) in samples.enumerated() {
                let expected = side == 1 && (3_000..<4_000).contains(index) ? 0 : 11 + side * 10 + index / 4_000
                if sample != Int16(expected) { XCTFail("side \(side), sample \(index): \(sample) instead of \(expected)"); break }
            }
        }
    }

    /// A call never heard from the start is caught after 15 s: m2 and m3 of the live-call probe.
    func testSilenceFiresOnATrackThatWasQuietFromTheStart() {
        var silence = SystemTapWatch.Silence()
        XCTAssertFalse(silence.hear(seconds: 14.5, quiet: true))
        XCTAssertTrue(silence.hear(seconds: 0.5, quiet: true))
        // Output was idle the first time: the watch asks again after another stretch.
        XCTAssertFalse(silence.hear(seconds: 14.5, quiet: true))
        XCTAssertTrue(silence.hear(seconds: 0.5, quiet: true))
    }

    /// Noise near −84 dBFS is quiet; a Meet call's speech near −60 dBFS is not.
    func testQuietIsBelowAboutSeventyTwoDecibelsUnderFullScale() {
        XCTAssertTrue(([2, -3, 1, 8, -8] as [Int16]).withUnsafeBufferPointer(SystemTapWatch.isQuiet))
        XCTAssertFalse(([2, -3, 1, 9] as [Int16]).withUnsafeBufferPointer(SystemTapWatch.isQuiet))
        XCTAssertFalse(([Int16(-9)]).withUnsafeBufferPointer(SystemTapWatch.isQuiet))
        XCTAssertFalse(([Int16(32)]).withUnsafeBufferPointer(SystemTapWatch.isQuiet))
    }

    /// Once the far side was heard, a quiet stretch is waited out for 60 s,
    /// so the owner's long turn does not rebuild the tap (Neon on #137).
    func testAfterSoundTheWatchWaitsSixtySeconds() {
        var silence = SystemTapWatch.Silence()
        XCTAssertFalse(silence.hear(seconds: 1, quiet: false))
        XCTAssertFalse(silence.hear(seconds: 59.5, quiet: true))
        XCTAssertTrue(silence.hear(seconds: 0.5, quiet: true))
    }

    func testSoundRestartsTheQuietCount() {
        var silence = SystemTapWatch.Silence()
        _ = silence.hear(seconds: 1, quiet: false)
        XCTAssertFalse(silence.hear(seconds: 50, quiet: true))
        XCTAssertFalse(silence.hear(seconds: 0.01, quiet: false))
        XCTAssertFalse(silence.hear(seconds: 50, quiet: true))
        XCTAssertTrue(silence.hear(seconds: 10, quiet: true))
    }

    /// A replacement tap that also delivers only quiet is caught again, each
    /// time after a longer wait, and sound resets the wait.
    func testRebuildsBackOffUntilSoundReturns() {
        var silence = SystemTapWatch.Silence()
        XCTAssertTrue(silence.hear(seconds: 15, quiet: true))
        silence.rebuilt()
        XCTAssertFalse(silence.hear(seconds: 59, quiet: true))
        XCTAssertTrue(silence.hear(seconds: 1, quiet: true))
        silence.rebuilt()
        XCTAssertFalse(silence.hear(seconds: 239, quiet: true))
        XCTAssertTrue(silence.hear(seconds: 1, quiet: true))
        silence.rebuilt()
        XCTAssertFalse(silence.hear(seconds: 239, quiet: true))
        XCTAssertTrue(silence.hear(seconds: 1, quiet: true))
        XCTAssertFalse(silence.hear(seconds: 0.01, quiet: false))
        XCTAssertFalse(silence.hear(seconds: 59, quiet: true))
        XCTAssertTrue(silence.hear(seconds: 1, quiet: true))
    }

    /// Headphones flipping the output twice must not push the next stall check out.
    func testAnOutputMoveRebuildDoesNotBackOff() {
        var silence = SystemTapWatch.Silence()
        silence.rebuilt(backingOff: false)
        silence.rebuilt(backingOff: false)
        XCTAssertFalse(silence.hear(seconds: 14, quiet: true))
        XCTAssertTrue(silence.hear(seconds: 1, quiet: true))
    }

    func testOnlyAMoveToAnotherReadableOutputRebuilds() {
        XCTAssertFalse(SystemTapWatch.outputMoved(from: 73, to: 73))
        XCTAssertTrue(SystemTapWatch.outputMoved(from: 91, to: 73))
        XCTAssertFalse(SystemTapWatch.outputMoved(from: 91, to: 0))
        XCTAssertFalse(SystemTapWatch.outputMoved(from: 0, to: 73))
    }

    /// The time between the old tap's last buffer and the new tap's first is
    /// written as silence, so the system track stays on the mic's clock.
    func testTheGapAcrossARebuildIsPaddedAndJitterIsNot() {
        XCTAssertEqual(SystemTapWatch.gapFrames(lastBufferAt: 100, now: 101.51, bufferSeconds: 0.01, sampleRate: 16_000), 24_000)
        XCTAssertEqual(SystemTapWatch.gapFrames(lastBufferAt: 100, now: 100.03, bufferSeconds: 0.01, sampleRate: 16_000), 0)
        XCTAssertEqual(SystemTapWatch.gapFrames(lastBufferAt: 100, now: 99.9, bufferSeconds: 0.01, sampleRate: 16_000), 0)
    }

    #if os(macOS)
    /// A call app can list the built-in speakers among its devices; the mic never follows them.
    func testTheCallMicIsTheFirstDeviceWithInputChannels() {
        let channels: [AudioDeviceID: UInt32] = [41: 0, 52: 1, 63: 2]
        XCTAssertEqual(CallDetector.firstInput([41, 52, 63], inputChannels: { channels[$0] ?? 0 }), 52)
        XCTAssertNil(CallDetector.firstInput([41], inputChannels: { channels[$0] ?? 0 }))
        XCTAssertNil(CallDetector.firstInput([], inputChannels: { channels[$0] ?? 0 }))
    }

    /// Locked, a browser that only keeps its output open has ended its call; a call app has not.
    func testALockedMacStopsOnlyABrowsersPlaybackCounting() {
        let playing = CallProcesses(objects: [1], inputDevice: nil, isRunningAudio: true, isRunningInput: false)
        XCTAssertFalse(playing.isLive(locked: true, browser: true))
        XCTAssertTrue(playing.isLive(locked: true, browser: false))
        XCTAssertTrue(playing.isLive(locked: false, browser: true))
        let capturing = CallProcesses(objects: [1], inputDevice: nil, isRunningAudio: true, isRunningInput: true)
        XCTAssertTrue(capturing.isLive(locked: true, browser: true))
    }
    #endif

    /// Only AssemblyAI being out of reach makes a meeting wait to be sent again;
    /// a rejected key or a refusal would fail the same way on every retry.
    func testOnlyAnUnreachableServiceMakesAMeetingWait() {
        XCTAssertTrue(MeetingFailure.waitsForService(MeetingFailure.noKey))
        XCTAssertTrue(MeetingFailure.waitsForService(TranscriptionError.missingKey(for: .meetingSummary, submitting: true)))
        XCTAssertFalse(MeetingFailure.waitsForService(TranscriptionError.missingKey(for: .meetingTranscribe, submitting: false)))
        XCTAssertTrue(MeetingFailure.waitsForService(TranscriptionError.offline))
        XCTAssertTrue(MeetingFailure.waitsForService(TranscriptionError.network("-1004")))
        XCTAssertTrue(MeetingFailure.waitsForService(TranscriptionError.network("http_503")))
        XCTAssertTrue(MeetingFailure.waitsForService(TranscriptionError.network("transcript_server_error")))
        XCTAssertFalse(MeetingFailure.waitsForService(TranscriptionError.network("unparseable_response")))
        XCTAssertFalse(MeetingFailure.waitsForService(TranscriptionError.network("bad_url")))
        XCTAssertFalse(MeetingFailure.waitsForService(TranscriptionError.rateLimitedDaily))
        XCTAssertTrue(MeetingFailure.waitsForService(TranscriptionError.rateLimitedTransient(retryAfter: 30)))
        XCTAssertFalse(MeetingFailure.waitsForService(TranscriptionError.auth))
        XCTAssertFalse(MeetingFailure.waitsForService(TranscriptionError.safetyBlocked))
        XCTAssertFalse(MeetingFailure.waitsForService(TranscriptionError.badRequest("bad")))
        XCTAssertFalse(MeetingFailure.waitsForService(CancellationError()))
    }
}
