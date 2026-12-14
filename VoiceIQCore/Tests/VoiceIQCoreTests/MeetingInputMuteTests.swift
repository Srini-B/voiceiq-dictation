#if os(macOS)
import XCTest
@testable import VoiceIQCore

final class MeetingInputMuteTests: XCTestCase {
    private let mic = MeetingInputMute.Input(id: 7, uid: "usb")
    private var muted: Bool? = false
    private var writable = true
    private var writes: [Bool] = []

    private func start() -> MeetingInputMute {
        let hardware = MeetingInputMute.Hardware(read: { _ in self.muted }, write: { id, value in
            XCTAssertEqual(id, self.mic.id)
            self.writes.append(value)
            guard self.writable else { return false }
            self.muted = value
            return true
        }, observe: { _, _ in {} })
        return MeetingInputMute(hardware: hardware, changed: {})
    }

    func testOnlyExplicitUnmuteClearsAConfirmedDeviceMute() {
        let session = start()
        session.mute(mic)
        XCTAssertEqual(session.state, .voiceIQOnly)
        session.propertyChanged(mic)
        XCTAssertEqual(session.state, .device)
        XCTAssertEqual(writes, [true])
        session.unmute(mic, displayed: .device)
        XCTAssertEqual(writes, [true, false])
        XCTAssertEqual(session.state, .live)
    }

    func testEndingAndStartingAnotherMeetingCannotUndoMute() {
        do {
            let session = start()
            session.mute(mic)
            session.propertyChanged(mic)
        }
        let next = start()
        next.mute(mic)
        XCTAssertEqual(next.state, .externallyMuted)
        next.unmute(mic, displayed: .externallyMuted)
        XCTAssertEqual(writes, [true])
        XCTAssertEqual(muted, true)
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
        session.unmute(mic, displayed: session.state)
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
        moved.routeChanged()
        XCTAssertEqual(moved.state, .differentInput)
        moved.unmute(mic, displayed: .differentInput)
        XCTAssertEqual(writes, [true, true])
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
