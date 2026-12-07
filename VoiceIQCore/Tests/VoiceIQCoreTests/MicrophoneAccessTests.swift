#if os(macOS)
import AVFoundation
import XCTest
@testable import VoiceIQCore

final class MicrophoneAccessTests: XCTestCase {
    func testADeniedOrRestrictedMicRefusesThePress() {
        XCTAssertEqual(MicrophoneAccess.pressBlocker(micStatus: .denied), MicrophoneAccess.offNotice)
        XCTAssertEqual(MicrophoneAccess.pressBlocker(micStatus: .restricted), MicrophoneAccess.offNotice)
    }

    func testAGrantedOrUnaskedMicStartsTheDictation() {
        XCTAssertNil(MicrophoneAccess.pressBlocker(micStatus: .authorized))
        // The first capture is what shows the system prompt.
        XCTAssertNil(MicrophoneAccess.pressBlocker(micStatus: .notDetermined))
    }
}
#endif
