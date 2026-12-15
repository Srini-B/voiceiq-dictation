#if os(macOS)
import CoreAudio
import XCTest
@testable import VoiceIQCore

final class SpeakerMuteTests: XCTestCase {
    func testSpeakerRoutesAndHeadphoneOverrides() {
        func speaker(_ transport: UInt32?, source: UInt32? = nil, terminal: UInt32? = nil, uid: String = "device") -> Bool {
            AudioOutputMute.isSpeaker(transport: transport, source: source, terminals: [terminal], uid: uid)
        }
        XCTAssertTrue(speaker(kAudioDeviceTransportTypeBuiltIn))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeBuiltIn, source: 0x6864_706E))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeBuiltIn, uid: "BuiltInHeadphoneOutputDevice"))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeBluetooth))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeBluetoothLE))
        XCTAssertTrue(speaker(kAudioDeviceTransportTypeHDMI))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeHDMI, terminal: kAudioStreamTerminalTypeHeadphones))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeVirtual, terminal: kAudioStreamTerminalTypeSpeaker))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeUSB))
        XCTAssertTrue(speaker(kAudioDeviceTransportTypeBluetooth, terminal: kAudioStreamTerminalTypeSpeaker))
        XCTAssertTrue(speaker(kAudioDeviceTransportTypeUSB, terminal: kAudioStreamTerminalTypeSpeaker))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeUSB, terminal: kAudioStreamTerminalTypeHeadphones))
        XCTAssertFalse(speaker(kAudioDeviceTransportTypeUSB, terminal: kAudioStreamTerminalTypeSpeaker, uid: "USB Headset"))
        XCTAssertFalse(speaker(nil))
    }

    func testDeviceWideMuteSkipsMixedOutputs() {
        let speaker = kAudioStreamTerminalTypeSpeaker
        let headphones = kAudioStreamTerminalTypeHeadphones
        for terminals: [UInt32?] in [[speaker, headphones], [headphones, speaker], [speaker, nil], []] {
            XCTAssertFalse(AudioOutputMute.isSpeaker(transport: kAudioDeviceTransportTypeUSB, source: nil,
                                                     terminals: terminals, uid: "USB"))
        }
        XCTAssertTrue(AudioOutputMute.isSpeaker(transport: kAudioDeviceTransportTypeUSB, source: nil,
                                                terminals: [speaker, speaker], uid: "USB"))
    }
}
#endif
