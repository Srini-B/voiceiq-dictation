#if os(macOS)
import XCTest
@testable import VoiceIQCore

final class MediaPauseTests: XCTestCase {
    @MainActor
    func testQuitWaitsForPendingPauseAndPlaysOnlyWhatItPaused() async {
        let played = DispatchSemaphore(value: 0)
        let media = MediaPause(runningPlayers: { [.music, .spotify] }) { script in
            if script.contains("player state") { return "Music\n" }
            XCTAssertTrue(script.contains("\"Music\" to play"))
            XCTAssertFalse(script.contains("Spotify"))
            played.signal()
            return nil
        }
        media.pause()
        media.resumeForTermination()
        XCTAssertEqual(played.wait(timeout: .now()), .success)
        media.resumeForTermination()
        XCTAssertEqual(played.wait(timeout: .now()), .timedOut)
    }

    @MainActor
    func testQuitDoesNotHangOnUnresponsivePlayer() async {
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let media = MediaPause(runningPlayers: { [.spotify] }) { script in
            if script.contains("player state") { return "Spotify" }
            started.signal()
            _ = release.wait(timeout: .now() + 3)
            return nil
        }
        media.pause()
        media.resume()
        let start = ContinuousClock.now
        media.resumeForTermination()
        XCTAssertLessThan(start.duration(to: .now), .seconds(2))
        XCTAssertEqual(started.wait(timeout: .now()), .success)
    }
}
#endif
