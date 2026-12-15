#if os(macOS)
import XCTest
@testable import VoiceIQCore

final class MeetingInputMuteTests: XCTestCase {
    private let mic = MeetingInputMute.Input(id: 7, uid: "usb")
    private var muted: Bool? = false
    private var writable = true
    private var delayed = false
    private var writes: [Bool] = []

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
