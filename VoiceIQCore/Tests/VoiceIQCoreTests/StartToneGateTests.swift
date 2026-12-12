import AVFoundation
import XCTest
@testable import VoiceIQCore

final class StartToneGateTests: XCTestCase {
    private func rms(_ amplitude: Float) throws -> Float {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64))
        buffer.frameLength = 64
        buffer.floatChannelData![0].update(repeating: amplitude, count: 64)
        return try XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: buffer))
    }

    func testBluetoothWaitsForSignalOnce() throws {
        var gate = StartToneGate(transport: "bluetooth")
        XCTAssertFalse(gate.receive(rms: try rms(0)))
        XCTAssertFalse(gate.receive(rms: try rms(0.0003)))
        XCTAssertTrue(gate.receive(rms: try rms(0.00032)))
        XCTAssertFalse(gate.receive(rms: try rms(0.1)))
        XCTAssertFalse(gate.timeout())
    }

    func testSilentBluetoothTimesOutButAStalledMicDoesNotSignal() throws {
        XCTAssertEqual(StartToneGate.cap, 2.5)
        var gate = StartToneGate(transport: "bluetooth-le")
        XCTAssertFalse(gate.receive(rms: try rms(0)))
        XCTAssertTrue(gate.timeout())
        XCTAssertFalse(gate.receive(rms: try rms(1)))
        var stalled = StartToneGate(transport: "bluetooth")
        XCTAssertFalse(stalled.timeout())
        XCTAssertTrue(stalled.receive(rms: try rms(0)))
    }

    func testGraphReplacementOnlyRearmsAPendingTone() throws {
        var gate = StartToneGate(transport: "built-in")
        gate.replaceInput(transport: "bluetooth")
        XCTAssertFalse(gate.receive(rms: try rms(0)))
        gate.replaceInput(transport: "usb")
        XCTAssertTrue(gate.receive(rms: try rms(0)))
        gate.replaceInput(transport: "bluetooth")
        XCTAssertFalse(gate.receive(rms: try rms(1)))
    }

    func testOtherInputsDoNotWaitForSignal() throws {
        for input in ["built-in", "usb"] {
            var gate = StartToneGate(transport: input)
            XCTAssertTrue(gate.receive(rms: try rms(0)))
            XCTAssertFalse(gate.receive(rms: try rms(1)))
        }
    }
}
