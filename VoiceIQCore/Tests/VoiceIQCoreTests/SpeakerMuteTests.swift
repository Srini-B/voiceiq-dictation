#if os(macOS)
import CoreAudio
import XCTest
@testable import VoiceIQCore

final class SpeakerMuteTests: XCTestCase {
    func testSpeakerRoutesAndHeadphoneOverrides() {
        func speaker(_ transport: UInt32?, source: UInt32? = nil, terminal: UInt32? = nil, uid: String = "device") -> Bool {
            AudioOutputMute.isSpeaker(transport: transport, source: source, terminal: terminal, uid: uid)
        }
        XCTAssertTrue(speaker(kAudioDeviceTransportTypeBuiltIn))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeBuiltIn, source: 0x6864_706E))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeBuiltIn, uid: "BuiltInHeadphoneOutputDevice"))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeBluetooth))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeBluetoothLE))
        XCTAssertTrue(speaker(kAudioDeviceTransportTypeHDMI))
        XCTAssertTrue(speaker(kAudioDeviceTransportTypeUSB, terminal: kAudioStreamTerminalTypeSpeaker))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeUSB, terminal: kAudioStreamTerminalTypeHeadphones))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeUSB, terminal: kAudioStreamTerminalTypeSpeaker, uid: "USB Headset"))
        XCTAssertFalse(speaker(nil))
    }
}
#endif
