import Foundation
import XCTest
@testable import VoiceIQCore

final class CallEndWatchTests: XCTestCase {
    private let zero = Date(timeIntervalSinceReferenceDate: 0)
    private let live = CallEndWatch.Signal.live(appRunning: true)

    #if os(macOS)
    func testOnlyWholeAppExitQualifies() {
        let browser = CallSource.browser(bundleID: "com.google.Chrome", host: "meet.google.com")
        let app = CallSource.app(bundleID: "us.zoom.xos", name: "Zoom")
        var call = CallProcesses(objects: [], inputDevice: nil)
        XCTAssertEqual(call.endSignal(for: app, locked: false), .exited)
        XCTAssertEqual(call.endSignal(for: browser, locked: false), .exited)
        XCTAssertEqual(call.endSignal(for: CallApps.callDaemonSource, locked: false), .inactive)
        call.appRunning = true
        XCTAssertEqual(call.endSignal(for: browser, locked: false), .ioStopped)
        call.objects = [42]
        XCTAssertEqual(call.endSignal(for: app, locked: false), .ioStopped)
        call.isRunningAudio = true
        XCTAssertEqual(call.endSignal(for: browser, locked: false), live)
        XCTAssertEqual(call.endSignal(for: browser, locked: true), .inactive)
        XCTAssertEqual(call.endSignal(for: app, locked: true), live)
        call.appRunning = false
        call.isRunningAudio = false
        XCTAssertEqual(call.endSignal(for: app, locked: false), .inactive)
    }

    func testLiveAudioAcrossTabsMuteAndHelperReplacementNeverAsks() {
        var watch = CallEndWatch()
        for second in stride(from: 0, through: 180, by: 5) {
            let source = CallSource.browser(bundleID: "com.google.Chrome", host: "meet.google.com")
            // The selected tab isn't an input. Another tab can keep the
            // browser playing after the mic closes, even on a new helper.
            let call = CallProcesses(objects: second < 90 ? [12, 13] : [14], inputDevice: nil,
                                     isRunningAudio: true, isRunningInput: second < 30, appRunning: true)
            XCTAssertFalse(watch.update(call.endSignal(for: source, locked: false),
                                        now: zero.addingTimeInterval(Double(second)), lastSound: zero))
            XCTAssertFalse(watch.asksToStop)
            XCTAssertNil(watch.deadline)
        }
    }
    #endif

    func testStopFromFirstMissingPoll() {
        for (signal, lastSound, countdown, stop) in [
            (CallEndWatch.Signal.exited, 0, 5, 15),
            (.ioStopped, 0, 45, 75),
            (.ioStopped, -60, 20, 50),
            (.inactive, 0, 45, 75),
            (.inactive, -60, 20, 50)
        ] {
            var watch = CallEndWatch()
            let heard = zero.addingTimeInterval(Double(lastSound))
            XCTAssertFalse(watch.update(live, now: zero.addingTimeInterval(-5), lastSound: heard))
            for second in 0...stop where second % 5 == 0 || watch.asksToStop || watch.deadline != nil {
                let now = zero.addingTimeInterval(Double(second))
                XCTAssertEqual(watch.update(signal, now: now, lastSound: heard), second == stop)
                XCTAssertEqual(watch.asksToStop, signal == .ioStopped && (5..<15).contains(second))
                XCTAssertEqual(watch.deadline, second < countdown ? nil : zero.addingTimeInterval(Double(stop)))
            }
        }
    }

    func testQuestionWaitsForQuietAndDoesNotRepeatAfterSound() {
        var watch = CallEndWatch()
        XCTAssertFalse(watch.update(live, now: zero, lastSound: zero))
        for second in [5, 10, 15, 20, 21, 26, 31] {
            let heard = second >= 21 ? 21 : min(second, 11)
            XCTAssertFalse(watch.update(.ioStopped, now: zero.addingTimeInterval(Double(second)),
                                        lastSound: zero.addingTimeInterval(Double(heard))))
            XCTAssertEqual(watch.asksToStop, second == 20)
        }
    }

    func testLiveHelperCanOutlastTheCallingApp() {
        var watch = CallEndWatch()
        XCTAssertFalse(watch.update(live, now: zero, lastSound: zero))
        XCTAssertFalse(watch.update(.live(appRunning: false), now: zero.addingTimeInterval(5), lastSound: zero))
        for second in 10...25 {
            XCTAssertEqual(watch.update(.exited, now: zero.addingTimeInterval(Double(second)), lastSound: zero), second == 25)
        }
    }

    func testEarlyQuestionCancelsOnReturnAndKeepSuppressesFallback() {
        var watch = CallEndWatch()
        XCTAssertFalse(watch.update(live, now: zero, lastSound: zero))
        XCTAssertFalse(watch.update(.ioStopped, now: zero.addingTimeInterval(5), lastSound: zero))
        XCTAssertFalse(watch.asksToStop)
        XCTAssertFalse(watch.update(.ioStopped, now: zero.addingTimeInterval(10), lastSound: zero))
        XCTAssertTrue(watch.asksToStop)
        for signal in [live, .unknown, .ioStopped] {
            var copy = watch
            let now = zero.addingTimeInterval(11)
            XCTAssertFalse(copy.update(signal, now: now, lastSound: signal == .ioStopped ? now : zero))
            XCTAssertFalse(copy.asksToStop)
            XCTAssertNil(copy.deadline)
        }
        watch.keepRecording()
        for second in stride(from: 15, through: 120, by: 5) {
            XCTAssertFalse(watch.update(.ioStopped, now: zero.addingTimeInterval(Double(second)), lastSound: zero))
            XCTAssertFalse(watch.asksToStop)
            XCTAssertNil(watch.deadline)
        }
    }

    func testLateJoinSilentCallAndDeviceGap() {
        var watch = CallEndWatch()
        for second in stride(from: 0, through: 600, by: 5) {
            let now = zero.addingTimeInterval(Double(second))
            let signal: CallEndWatch.Signal = second < 180 ? .exited : (300..<345).contains(second) ? .inactive : live
            XCTAssertFalse(watch.update(signal, now: now, lastSound: zero))
        }
        XCTAssertNil(watch.deadline)
    }

    func testFinalTickRechecksExitSoundAndPause() {
        var watch = CallEndWatch()
        XCTAssertFalse(watch.update(live, now: zero, lastSound: zero))
        for second in 5..<20 {
            XCTAssertFalse(watch.update(.exited, now: zero.addingTimeInterval(Double(second)), lastSound: zero))
        }
        let end = zero.addingTimeInterval(20)
        XCTAssertEqual(watch.deadline, end)
        for signal in [live, .unknown, .inactive, .exited] {
            var copy = watch
            XCTAssertFalse(copy.update(signal, now: end, lastSound: signal == .exited ? end : zero))
            XCTAssertNil(copy.deadline)
        }
        var slept = watch
        XCTAssertFalse(slept.update(.exited, now: end.addingTimeInterval(60), lastSound: zero))
        watch.resetCountdown()
        XCTAssertFalse(watch.update(.exited, now: end, lastSound: zero))
        XCTAssertNil(watch.deadline)
    }

    func testKeepNeedsLiveReturnBeforeRearming() {
        var watch = CallEndWatch()
        for second in stride(from: 0, through: 150, by: 5) {
            let now = zero.addingTimeInterval(Double(second))
            let signal: CallEndWatch.Signal = second == 0 || second == 130 ? live : .exited
            XCTAssertEqual(watch.update(signal, now: now, lastSound: zero), second == 150)
            if second == 10 {
                XCTAssertNotNil(watch.deadline)
                watch.keepRecording()
            }
            if (10...130).contains(second) { XCTAssertNil(watch.deadline) }
        }
    }
}
