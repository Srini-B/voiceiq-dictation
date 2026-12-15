#if os(macOS)
import XCTest
@testable import VoiceIQCore

final class InputMuteWarningTests: XCTestCase {
    func testReadbackRequiresACompleteSuccessfulMuteValue() {
        XCTAssertEqual(InputMuteWarning.readback(status: 0, size: 4, value: 1), true)
        XCTAssertEqual(InputMuteWarning.readback(status: 0, size: 4, value: 0), false)
        XCTAssertNil(InputMuteWarning.readback(status: -1, size: 4, value: 0))
        XCTAssertNil(InputMuteWarning.readback(status: 0, size: 2, value: 1))
    }

    func testAlreadyMutedAtRecordingStart() {
        var warning = InputMuteWarning()
        XCTAssertEqual(warning.update(device: 7, name: "Desk mic", muted: true), "Desk mic is muted")
    }

    func testExternalChangesAndTemporaryReadFailure() {
        var warning = InputMuteWarning()
        XCTAssertNil(warning.update(device: 9, name: "USB", muted: false))
        XCTAssertEqual(warning.update(device: 9, name: "USB", muted: true), "USB is muted")
        XCTAssertEqual(warning.update(device: 9, name: "Headset", muted: nil), "Headset is muted")
        XCTAssertNil(warning.update(device: 9, name: "Headset", muted: false))
    }

    func testUnsupportedReplacementDoesNotInheritWarning() {
        var warning = InputMuteWarning()
        XCTAssertNil(warning.update(device: 3, name: "Virtual", muted: nil))
        XCTAssertEqual(warning.update(device: 4, name: nil, muted: true), "Microphone is muted")
        XCTAssertNil(warning.update(device: 3, name: "Virtual", muted: nil))
    }
}
#endif
