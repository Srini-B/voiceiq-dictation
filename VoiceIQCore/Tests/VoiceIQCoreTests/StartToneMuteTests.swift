import XCTest
@testable import VoiceIQCore

final class StartToneMuteTests: XCTestCase {
    func testSoundsOffMutesAtRecording() {
        var mute = StartToneMute()
        mute.warming(pressedAt: 10, soundsOn: false)
        XCTAssertTrue(mute.recording(muteDue: true))
        XCTAssertNil(mute.firstAudio(), "no tone plays")
    }

    func testToneWaitingDefersTheMuteUntilItEnds() {
        var mute = StartToneMute()
        mute.warming(pressedAt: 10, soundsOn: true)
        XCTAssertFalse(mute.recording(muteDue: true), "a mute now would silence the tone")
        XCTAssertEqual(mute.firstAudio(), 10)
        XCTAssertTrue(mute.toneEnded(session: mute.session))
    }

    func testNoMuteDueNeverMutes() {
        var mute = StartToneMute()
        mute.warming(pressedAt: 10, soundsOn: true)
        XCTAssertFalse(mute.recording(muteDue: false))
        _ = mute.firstAudio()
        XCTAssertFalse(mute.toneEnded(session: mute.session))
    }

    func testLockRecordingDoesNotMuteOverAPendingDeferral() {
        var mute = StartToneMute()
        mute.warming(pressedAt: 10, soundsOn: true)
        XCTAssertFalse(mute.recording(muteDue: true))
        XCTAssertFalse(mute.recording(muteDue: true), "the lock comes before the first audio")
        _ = mute.firstAudio()
        XCTAssertFalse(mute.recording(muteDue: true), "the lock comes while the tone sounds")
        XCTAssertTrue(mute.toneEnded(session: mute.session))
        XCTAssertTrue(mute.recording(muteDue: true), "after the tone, as before")
    }

    func testLeavingRecordingClearsEverything() {
        var mute = StartToneMute()
        mute.warming(pressedAt: 10, soundsOn: true)
        _ = mute.recording(muteDue: true)
        _ = mute.firstAudio()
        mute.leftRecording()
        XCTAssertFalse(mute.toneEnded(session: mute.session), "a cancel during the tone never mutes later")
    }

    func testFirstAudioAfterLeavingDoesNothing() {
        var mute = StartToneMute()
        mute.warming(pressedAt: 10, soundsOn: true)
        _ = mute.recording(muteDue: true)
        mute.leftRecording()
        XCTAssertNil(mute.firstAudio())
        XCTAssertFalse(mute.toneEnded(session: mute.session))
    }

    func testAnEarlierSessionsToneEndingDoesNothing() {
        var mute = StartToneMute()
        mute.warming(pressedAt: 10, soundsOn: true)
        let first = mute.session
        _ = mute.firstAudio()
        mute.leftRecording()
        mute.warming(pressedAt: 20, soundsOn: true)
        _ = mute.recording(muteDue: true)
        _ = mute.firstAudio()
        XCTAssertFalse(mute.toneEnded(session: first))
        XCTAssertTrue(mute.toneEnded(session: mute.session))
    }
}
