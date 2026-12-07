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
            XCTAssertFalse(meetings.startRecording(source: .app(bundleID: "us.zoom.xos", name: "Zoom")))
            XCTAssertEqual(meetings.phase, .idle)
        }
        XCTAssertEqual(notices, [MicrophoneAccess.offNotice, MicrophoneAccess.offNotice])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    /// Record on a call offer with the mic denied: the offer closes, so the
    /// pill doesn't keep a Record button that can no longer start anything.
    @MainActor func testADeniedMicClosesTheCallOffer() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MicrophoneAccessTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let meetings = MeetingEngine(client: AssemblyAIClient(apiKey: { nil }), store: MeetingStore(root: root), config: { AssemblyAIConfig() }, hasKey: { true })
        var notices = 0, ended = 0
        meetings.onMicrophoneOff = { _ in notices += 1 }
        meetings.onCallEnded = { ended += 1 }
        meetings.microphoneStatus = { .denied }
        meetings.detected(.app(bundleID: "us.zoom.xos", name: "Zoom"))
        guard case .callDetected = meetings.phase else { return XCTFail("no offer: \(meetings.phase)") }
        meetings.acceptDetectedCall()
        XCTAssertEqual(meetings.phase, .idle)
        XCTAssertEqual(notices, 1)
        XCTAssertEqual(ended, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
}
#endif
