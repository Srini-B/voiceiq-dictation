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

    /// With the mic denied, a meeting recorded only the far side and silence
    /// for "You", and said nothing. Now no meeting starts or is saved, and
    /// the caller gets the dictation's notice.
    @MainActor func testADeniedMicStartsNoMeeting() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MicrophoneAccessTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MeetingStore(root: root)
        let meetings = MeetingEngine(client: AssemblyAIClient(apiKey: { nil }), store: store, config: { AssemblyAIConfig() }, hasKey: { true })
        var notices: [String] = []
        meetings.onMicrophoneOff = { notices.append($0) }
        for status in [AVAuthorizationStatus.denied, .restricted] {
            meetings.microphoneStatus = { status }
            meetings.startRecording(source: .app(bundleID: "us.zoom.xos", name: "Zoom"))
            XCTAssertEqual(meetings.phase, .idle)
        }
        XCTAssertEqual(notices, [MicrophoneAccess.offNotice, MicrophoneAccess.offNotice])
        XCTAssertTrue(store.list().isEmpty)
    }
}
#endif
