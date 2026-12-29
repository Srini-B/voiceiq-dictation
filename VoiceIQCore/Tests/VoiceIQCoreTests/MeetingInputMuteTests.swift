#if os(macOS)
import AVFoundation
import XCTest
@testable import VoiceIQCore

final class MeetingInputMuteTests: XCTestCase {
    private let mic = MeetingInputMute.Input(id: 7, uid: "usb")
    private var muted: Bool? = false
    private var writable = true
    private var delayed = false
    private var writes: [Bool] = []

    func testDictationSilencesExactlyTheMicFramesAndPreservesManualMute() throws {
        let tap = MicTap(url: FileManager.default.temporaryDirectory.appendingPathComponent("mic.caf"),
                         failure: MeetingWriteFailure {}, source: nil) { _ in }
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                                 channels: 1, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 321))
        let samples = try XCTUnwrap(buffer.int16ChannelData?[0])
        func record(_ count: Int, at time: Double?, expecting sample: Int16) {
            buffer.frameLength = AVAudioFrameCount(count)
            samples.update(repeating: -1234, count: 321)
            tap.applyMute(to: buffer, at: time)
            XCTAssertEqual(Int(buffer.frameLength), count)
            XCTAssertTrue(UnsafeBufferPointer(start: samples, count: count).allSatisfy { $0 == sample })
            XCTAssertEqual(samples[count], -1234)
        }
        record(160, at: 0, expecting: -1234)
        tap.excludeDictation(true, at: 1)
        tap.updateLocalMute(false)
        record(320, at: 1, expecting: 0)
        record(73, at: 1.5, expecting: 0)
        tap.excludeDictation(false, at: 2)
        record(160, at: 2, expecting: -1234)
        record(160, at: nil, expecting: 0)
        tap.finishDictationDrain()
        record(160, at: nil, expecting: -1234)
        record(160, at: 1.8, expecting: 0)

        tap.toggleMute(displayed: .live)
        record(160, at: 2.1, expecting: 0)
        tap.updateLocalMute(true)
        tap.excludeDictation(true, at: 3)
        tap.excludeDictation(false, at: 4)
        record(160, at: 4, expecting: 0)
        tap.updateLocalMute(false)
        record(160, at: 4.1, expecting: -1234)
    }

    func testDelayedMicBufferKeepsSpeechBetweenTwoDictationsBeforeConversion() throws {
        let tap = MicTap(url: FileManager.default.temporaryDirectory.appendingPathComponent("mic.caf"),
                         failure: MeetingWriteFailure {}, source: nil) { _ in }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        tap.excludeDictation(true, at: 7)
        input.frameLength = 0
        XCTAssertNil(tap.accept(input, at: nil))
        XCTAssertNil(tap.clock.snapshot.origin, "an empty callback must not start the meeting clock")

        input.frameLength = 480
        let channels = try XCTUnwrap(input.floatChannelData)
        for i in 0..<2 { channels[i].update(repeating: Float(i + 1) / 4, count: 480) }
        tap.excludeDictation(false, at: 8 + 93.25 / 48_000)
        tap.excludeDictation(true, at: 8 + 378.75 / 48_000)
        let accepted = try XCTUnwrap(tap.accept(input, at: 8))
        XCTAssertEqual(tap.clock.snapshot.origin, 8)
        XCTAssertEqual(accepted.audio.frameLength, 480)
        let masked = try XCTUnwrap(accepted.audio.floatChannelData)
        for channel in 0..<2 {
            let signal = Float(channel + 1) / 4
            for i in 0..<480 {
                XCTAssertEqual(masked[channel][i], (94..<378).contains(i) ? signal : 0)
                XCTAssertEqual(channels[channel][i], signal, "the device owns the original buffer")
            }
        }
    }

    private func start() -> MeetingInputMute {
        let hardware = MeetingInputMute.Hardware(read: { _ in self.muted }, write: { id, value in
            XCTAssertEqual(id, self.mic.id)
            self.writes.append(value)
            guard self.writable else { return false }
            if !self.delayed { self.muted = value }
            return true
        }, observe: { _, _ in {} })
        return MeetingInputMute(hardware: hardware, changed: {})
    }

    func testLateChangesUseReadbackWithoutReplayingWrites() {
        delayed = true
        let session = start()
        session.propertyChanged(mic)
        session.toggle(displayed: session.snapshot) { self.mic }
        XCTAssertEqual(session.state, .voiceIQOnly)
        let stale = session.snapshot
        muted = true
        session.toggle(displayed: stale) { self.mic }
        XCTAssertEqual(session.state, .externallyMuted)
        XCTAssertEqual(writes, [true])
        session.toggle(displayed: session.snapshot) { self.mic }
        XCTAssertTrue(session.state.isMuted)
        muted = false
        session.propertyChanged(mic)
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .live)
        XCTAssertFalse(session.local)
        XCTAssertEqual(writes, [true, false])
    }

    func testOnlyExplicitUnmuteClearsAConfirmedDeviceMute() {
        let session = start()
        session.mute(mic)
        XCTAssertEqual(session.state, .device)
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .device)
        XCTAssertEqual(writes, [true])
        session.unmute(mic, displayed: .device)
        XCTAssertEqual(writes, [true, false])
        XCTAssertEqual(session.state, .live)
    }

    func testFirstReadAndExternalChangesWhileRecording() {
        muted = true
        let session = start()
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .externallyMuted)
        muted = false
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .live)
        muted = true
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .externallyMuted)
        XCTAssertTrue(writes.isEmpty)
    }

    func testRapidUnmuteWithoutNotifications() {
        let session = start()
        session.mute(mic)
        session.unmute(mic, displayed: .device)
        XCTAssertEqual(writes, [true, false])
        XCTAssertEqual(muted, false)
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .live)
    }

    func testDuplicateNotificationsCannotStrandMute() {
        let session = start()
        session.mute(mic)
        session.propertyChanged(mic)
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .device)
        session.unmute(mic, displayed: .device)
        XCTAssertEqual(muted, false)
    }

    func testStaleLocalUnmuteCannotHideExternalMute() {
        let session = start()
        writable = false
        session.mute(mic)
        muted = true
        session.unmute(mic, displayed: .voiceIQOnly)
        XCTAssertEqual(session.state, .externallyMuted)
        XCTAssertEqual(muted, true)
    }

    func testSettledRouteClearsDifferentMicWithoutWriting() {
        let session = start()
        session.mute(nil)
        XCTAssertEqual(session.state, .differentInput)
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .voiceIQOnly)
        XCTAssertTrue(writes.isEmpty)
    }

    func testEndingAndStartingAnotherMeetingCannotUndoMute() {
        do {
            let session = start()
            session.mute(mic)
            session.propertyChanged(mic)
        }
        let next = start()
        next.propertyChanged(mic)
        XCTAssertEqual(next.state, .externallyMuted)
        XCTAssertEqual(writes, [true])
        XCTAssertEqual(muted, true)
        next.toggle(displayed: next.snapshot) { self.mic }
        XCTAssertEqual(writes, [true, false])
        XCTAssertEqual(next.state, .live)
    }

    func testExternalUnmuteAndRemuteRevokeOwnership() {
        let session = start()
        session.mute(mic)
        session.propertyChanged(mic)
        muted = false
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .voiceIQOnly)
        muted = true
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .externallyMuted)
        session.unmute(mic, displayed: .device)
        XCTAssertEqual(writes, [true])
    }

    func testMismatchedInputAndUnreadableMuteStayLocal() {
        let session = start()
        session.mute(nil)
        XCTAssertEqual(session.state, .differentInput)
        session.unmute(mic, displayed: .differentInput)
        muted = nil
        let unreadable = start()
        unreadable.mute(mic)
        XCTAssertEqual(unreadable.state, .voiceIQOnly)
        unreadable.unmute(mic, displayed: .voiceIQOnly)
        XCTAssertTrue(writes.isEmpty)
    }

    func testRejectedWriteCannotClaimASubsequentMute() {
        writable = false
        let session = start()
        session.mute(mic)
        XCTAssertEqual(session.state, .voiceIQOnly)
        muted = true
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .externallyMuted)
        session.unmute(mic, displayed: .voiceIQOnly)
        XCTAssertEqual(writes, [true])
    }

    func testReusedDeviceIDAndRouteRoundTripCannotRestoreOwnership() {
        let session = start()
        session.mute(mic)
        session.propertyChanged(mic)
        session.unmute(.init(id: mic.id, uid: "other"), displayed: .device)
        muted = false
        let moved = start()
        moved.mute(mic)
        moved.propertyChanged(mic)
        moved.propertyChanged(nil)
        XCTAssertEqual(moved.state, .differentInput)
        moved.unmute(mic, displayed: .differentInput)
        XCTAssertEqual(writes, [true, true])
    }

    func testUnmuteIsBoundToTheDisplayedInputAndRevision() {
        muted = true
        let session = start()
        session.propertyChanged(mic)
        let displayed = session.snapshot
        session.toggle(displayed: displayed) { .init(id: self.mic.id, uid: "replacement") }
        session.propertyChanged(mic)
        session.toggle(displayed: displayed) { self.mic }
        XCTAssertTrue(writes.isEmpty)
        XCTAssertEqual(session.state, .externallyMuted)
    }

    func testDifferentInputSettlesWithSameUIDWithoutChangingHardware() {
        let session = start()
        session.mute(.init(id: 7, uid: "usb", matches: false))
        XCTAssertEqual(session.state, .differentInput)
        session.propertyChanged(.init(id: 12, uid: "usb"))
        XCTAssertEqual(session.state, .voiceIQOnly)
        XCTAssertTrue(writes.isEmpty)
    }

    func testUnmuteShrinksPastStationaryPointerAndPanelExit() {
        let pointer = CGPoint(x: 445, y: 28)
        let muted = CGRect(x: 100, y: 10, width: 400, height: 36)
        let live = CGRect(x: 210, y: 10, width: 180, height: 36)
        XCTAssertTrue(MeetingPillHover.contains(pointer, in: muted))
        XCTAssertFalse(MeetingPillHover.contains(pointer, in: live))
        XCTAssertFalse(MeetingPillHover.contains(nil, in: muted))
        XCTAssertTrue(MeetingPillHover.contains(CGPoint(x: 300, y: 28), in: live))
    }

    func testMuteBeforeFirstReadResolvesTheRecordingInput() {
        let session = start()
        session.toggle(displayed: .live) { self.mic }
        XCTAssertEqual(session.state, .device)
        XCTAssertEqual(writes, [true])
    }

    func testWarningClearingDoesNotDropMuteOrAllowStaleUnmute() {
        let session = start()
        session.propertyChanged(mic)
        var warning = session.snapshot
        warning.missingBuffers = true
        XCTAssertTrue(session.snapshot.acceptsToggle(from: warning))
        session.toggle(displayed: warning) { self.mic }
        XCTAssertEqual(writes, [true])
        let muted = session.snapshot
        session.propertyChanged(.init(id: 12, uid: "replacement"))
        XCTAssertFalse(session.snapshot.acceptsToggle(from: muted))
    }

    func testInitialMuteCannotFollowAReplacement() {
        let session = start()
        session.propertyChanged(mic)
        session.toggle(displayed: .live) { .init(id: 12, uid: "replacement") }
        XCTAssertEqual(session.state, .voiceIQOnly)
        XCTAssertTrue(writes.isEmpty)
    }

    func testCallInputTakesPrecedenceOverSystemDefault() {
        let target = MeetingInputMute.Input.targetDevice(call: 7, defaultInput: 12)
        XCTAssertEqual(target, mic.id)
        XCTAssertEqual(MeetingInputMute.Input.targetDevice(call: nil, defaultInput: 12), 12)
        let session = start()
        session.mute(.init(id: mic.id, uid: mic.uid, matches: target == mic.id))
        XCTAssertEqual(writes, [true])
    }

    func testMetadataChangeCannotHideUnreadableExternalMute() {
        muted = true
        let session = start()
        session.propertyChanged(mic)
        muted = nil
        session.propertyChanged(.init(id: 7, uid: "usb", name: "Desk", matches: false))
        XCTAssertTrue(session.state.isMuted)
        XCTAssertEqual(session.snapshot.name, "Desk")
        session.propertyChanged(mic)
        XCTAssertTrue(session.state.isMuted)
        XCTAssertEqual(session.snapshot.name, "Desk")
        XCTAssertTrue(writes.isEmpty)
    }

    func testManualRecoveryAfterRejectedUnmute() {
        let session = start()
        session.mute(mic)
        writable = false
        session.toggle(displayed: session.snapshot) { self.mic }
        XCTAssertEqual(session.state, .unmuteFailed)
        muted = nil
        session.propertyChanged(.init(id: 7, uid: "usb", name: "Desk"))
        XCTAssertEqual(session.state, .unmuteFailed)
        XCTAssertTrue(session.local)
        muted = false
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .live)
        XCTAssertFalse(session.local)
        XCTAssertEqual(writes, [true, false])
    }

    func testChangedCallCannotUnmutePreviousMic() {
        muted = true
        let session = start()
        session.propertyChanged(mic)
        let different = MeetingInputMute.Input(id: 7, uid: "usb", matches: false)
        session.toggle(displayed: session.snapshot) { different }
        session.toggle(displayed: session.snapshot) { different }
        XCTAssertTrue(writes.isEmpty)
        XCTAssertTrue(session.state.isMuted)
    }

    func testFailedUnmuteStaysMutedUntilRetry() {
        let session = start()
        session.mute(mic)
        session.propertyChanged(mic)
        writable = false
        session.unmute(mic, displayed: .device)
        XCTAssertEqual(session.state, .unmuteFailed)
        writable = true
        session.unmute(mic, displayed: .unmuteFailed)
        XCTAssertEqual(session.state, .live)
        XCTAssertEqual(writes, [true, false, false])
    }
}
#endif
