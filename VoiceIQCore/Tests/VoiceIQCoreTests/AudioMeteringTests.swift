import AVFoundation
import XCTest
@testable import VoiceIQCore

/// The metering read `floatChannelData?[0]` and SILENTLY RETURNED for anything
/// else. Because that same measurement fed the discard gate, a format change —
/// voice processing above all — would have left every peak at 0 and destroyed
/// every recording as "silence", with no error anywhere. These are the first
/// tests `AudioCaptureEngine` has ever had, and this is why they exist.
final class AudioMeteringTests: XCTestCase {

    private func buffer(
        format: AVAudioCommonFormat,
        sampleRate: Double = 16_000,
        channels: AVAudioChannelCount = 1,
        interleaved: Bool = false,
        fill: (AVAudioPCMBuffer) -> Void
    ) -> AVAudioPCMBuffer {
        // Above 2 channels the convenience initializer returns nil — it has no
        // layout to infer. Voice processing produces exactly such a buffer, so
        // the test has to build the layout explicitly.
        let fmt: AVAudioFormat
        if channels > 2 {
            let layout = AVAudioChannelLayout(
                layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)
            )!
            fmt = AVAudioFormat(
                commonFormat: format, sampleRate: sampleRate,
                interleaved: interleaved, channelLayout: layout
            )
        } else {
            fmt = AVAudioFormat(
                commonFormat: format, sampleRate: sampleRate,
                channels: channels, interleaved: interleaved
            )!
        }
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 512)!
        buf.frameLength = 512
        fill(buf)
        return buf
    }

    /// Full-scale square wave: RMS is 1.0 in float and 1.0 in Int16 — the two
    /// paths must agree, or the written peak and the tap peak would disagree and
    /// the migration comparison would be meaningless.
    func testFloatAndInt16AgreeOnTheSameSignal() {
        let floats = buffer(format: .pcmFormatFloat32) { buf in
            for index in 0..<Int(buf.frameLength) {
                buf.floatChannelData![0][index] = index % 2 == 0 ? 0.5 : -0.5
            }
        }
        let ints = buffer(format: .pcmFormatInt16, interleaved: true) { buf in
            for index in 0..<Int(buf.frameLength) {
                buf.int16ChannelData![0][index] = index % 2 == 0 ? 16_384 : -16_384
            }
        }
        let floatRMS = try! XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: floats))
        let intRMS = try! XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: ints))
        XCTAssertEqual(floatRMS, 0.5, accuracy: 0.01)
        XCTAssertEqual(intRMS, floatRMS, accuracy: 0.01,
                       "the tap peak and the written peak must measure the same thing")
    }

    /// The exact case that used to blind the meter: an Int16 tap buffer.
    /// It must produce a real level, not a silent zero.
    func testInt16BufferIsMeasuredNotSkipped() {
        let ints = buffer(format: .pcmFormatInt16, interleaved: true) { buf in
            for index in 0..<Int(buf.frameLength) {
                buf.int16ChannelData![0][index] = 8_000
            }
        }
        let rms = try! XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: ints))
        XCTAssertGreaterThan(AudioLevelCurve.level(fromRMS: rms), DictationCoordinator.silencePeakThreshold,
                             "this used to read as silence and discard the recording")
    }

    /// Digital silence really is silence — the safety fix must not invent energy.
    func testTrueSilenceMeasuresZero() {
        let quiet = buffer(format: .pcmFormatFloat32) { _ in }
        XCTAssertEqual(try! XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: quiet)), 0, accuracy: 0.0001)
    }

    private func dictationInput(_ mic: AVAudioPCMBuffer) throws -> DictationInput {
        let target = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                                channels: 1, interleaved: true))
        return try XCTUnwrap(DictationInput(from: mic.format, to: target))
    }

    #if os(macOS)
    func testMeetingMicRecordsLaterInterfaceInputs() throws {
        let target = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                                channels: 1, interleaved: true))
        for (channel, interleaved) in [(1, true), (7, false)] {
            let mic = buffer(format: .pcmFormatFloat32, channels: 8, interleaved: interleaved) { buf in
                for frame in 0..<512 {
                    buf.floatChannelData![channel][frame * buf.stride] = frame % 32 < 16 ? 0.25 : -0.25
                }
            }
            let input = try XCTUnwrap(MicTap.Input(from: mic.format, to: target))
            let first = try XCTUnwrap(input.convert(mic))
            XCTAssertGreaterThan(try XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: first)), 0.12)
            let steady = try XCTUnwrap(input.convert(mic))
            XCTAssertEqual(steady.frameLength, 512)
            XCTAssertEqual(try XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: steady)), 0.25, accuracy: 0.001)
        }
    }

    func testMeetingMicKeepsDefaultMonoAndStereoConversion() throws {
        let target = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                                channels: 1, interleaved: true))
        for channels: AVAudioChannelCount in [1, 2] {
            let mic = buffer(format: .pcmFormatFloat32, channels: channels) { buf in
                buf.floatChannelData![0].update(repeating: 0.125, count: 512)
                if channels == 2 { buf.floatChannelData![1].update(repeating: -0.5, count: 512) }
            }
            let baseline = try XCTUnwrap(AVAudioConverter(from: mic.format, to: target))
            let expected = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 512))
            try baseline.convert(to: expected, from: mic)
            let input = try XCTUnwrap(MicTap.Input(from: mic.format, to: target))
            let recorded = try XCTUnwrap(input.convert(mic))
            XCTAssertEqual(recorded.frameLength, expected.frameLength)
            XCTAssertEqual(Array(UnsafeBufferPointer(start: recorded.int16ChannelData![0], count: 512)),
                           Array(UnsafeBufferPointer(start: expected.int16ChannelData![0], count: 512)))
        }
    }
    #endif

    func testSecondInterfaceInputReachesMeterAndRecording() throws {
        let mic = buffer(format: .pcmFormatFloat32, channels: 6) { buf in
            for frame in 0..<512 {
                buf.floatChannelData![1][frame] = frame % 32 < 16 ? 0.25 : -0.25
            }
        }
        let input = try dictationInput(mic)
        var rms: Float?
        let recorded = try XCTUnwrap(input.convert(mic) { rms = AudioCaptureEngine.meanSquareRoot(of: $0) })
        XCTAssertGreaterThan(try XCTUnwrap(rms), 0.12)
        XCTAssertGreaterThan(try XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: recorded)), 0.12)
        let steady = try XCTUnwrap(input.convert(mic) { rms = AudioCaptureEngine.meanSquareRoot(of: $0) })
        XCTAssertEqual(try XCTUnwrap(rms), 0.25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: steady)), 0.25, accuracy: 0.001)
        XCTAssertGreaterThan(AudioLevelCurve.level(fromRMS: try XCTUnwrap(rms)), DictationCoordinator.silencePeakThreshold)
    }

    func testMonoAndStereoStillRecordTheFirstChannel() throws {
        for channels: AVAudioChannelCount in [1, 2] {
            let mic = buffer(format: .pcmFormatFloat32, channels: channels) { buf in
                buf.floatChannelData![0].update(repeating: 0.125, count: 512)
                if channels == 2 { buf.floatChannelData![1].update(repeating: 0.75, count: 512) }
            }
            let input = try dictationInput(mic)
            let recorded = try XCTUnwrap(input.convert(mic) { XCTAssertTrue($0 === mic) })
            XCTAssertEqual(try XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: recorded)), 0.125, accuracy: 0.001)
        }
    }

    func testEightChannelInterleavedInputPreservesOneLiveMic() throws {
        for live in [0, 7] {
            let mic = buffer(format: .pcmFormatInt16, channels: 8, interleaved: true) { buf in
                for frame in 0..<512 { buf.int16ChannelData![0][8 * frame + live] = 8_192 }
            }
            let input = try dictationInput(mic)
            _ = input.convert(mic) { _ in }
            let recorded = try XCTUnwrap(input.convert(mic) { _ in })
            XCTAssertEqual(try XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: recorded)), 0.25, accuracy: 0.001)
        }
    }

    func testOppositePolarityCopiesDoNotCancelSpeech() throws {
        for gain: Float in [1, 0.99] {
            let mic = buffer(format: .pcmFormatFloat32, channels: 3) { buf in
                for frame in 0..<512 {
                    let sample: Float = frame % 32 < 16 ? 0.25 : -0.25
                    buf.floatChannelData![0][frame] = sample
                    buf.floatChannelData![1][frame] = -gain * sample
                }
            }
            let input = try dictationInput(mic)
            for _ in 0..<2 {
                var rms: Float?
                let recorded = try XCTUnwrap(input.convert(mic) { rms = AudioCaptureEngine.meanSquareRoot(of: $0) })
                XCTAssertEqual(try XCTUnwrap(rms), 0.25, accuracy: 0.001)
                XCTAssertEqual(try XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: recorded)), 0.25, accuracy: 0.001)
            }
        }
    }

    func testCancellationKeepsBackgroundQuietDuringSpeechPause() throws {
        let mic = buffer(format: .pcmFormatFloat32, channels: 3) { buf in
            buf.floatChannelData![0].update(repeating: 0.5, count: 512)
            buf.floatChannelData![1].update(repeating: 0.05, count: 512)
            buf.floatChannelData![2].update(repeating: -0.05, count: 512)
        }
        let input = try dictationInput(mic)
        _ = input.convert(mic) { _ in }
        mic.floatChannelData![0].update(repeating: 0, count: 512)
        var rms: Float?
        let recorded = try XCTUnwrap(input.convert(mic) { rms = AudioCaptureEngine.meanSquareRoot(of: $0) })
        // The pair still accounts for only about 2% of recent input power.
        XCTAssertEqual(try XCTUnwrap(rms), 0.00104, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: recorded)), 0.00104, accuracy: 0.0001)
    }

    func testCancellationKeepsPolarityAcrossSmallGainChanges() throws {
        let mic = buffer(format: .pcmFormatFloat32, channels: 3) { buf in
            buf.floatChannelData![0].update(repeating: 0.25, count: 512)
        }
        let input = try dictationInput(mic)
        for gain: Float in [0.99, 1.01, 0.99, 1.01] {
            mic.floatChannelData![1].update(repeating: -0.25 * gain, count: 512)
            let recorded = try XCTUnwrap(input.convert(mic) { mix in
                XCTAssertGreaterThan(mix.floatChannelData![0][0], 0.24)
            })
            XCTAssertGreaterThan(recorded.int16ChannelData![0][511], 7_800)
        }
        // A 12% amplitude lead clears the energy margin even before reweighting.
        mic.floatChannelData![1].update(repeating: -0.28, count: 512)
        let louder = try XCTUnwrap(input.convert(mic) { mix in
            XCTAssertLessThan(mix.floatChannelData![0][0], -0.27)
        })
        XCTAssertLessThan(louder.int16ChannelData![0][511], -8_800)
    }

    func testBadFloatSamplesDoNotPoisonLaterSpeech() throws {
        let mic = buffer(format: .pcmFormatFloat32, channels: 3) { buf in
            buf.floatChannelData![1][0] = .greatestFiniteMagnitude
            buf.floatChannelData![2][1] = .nan
        }
        let input = try dictationInput(mic)
        _ = input.convert(mic) { _ in }
        mic.floatChannelData![1].update(repeating: 0.25, count: 512)
        var rms: Float?
        _ = input.convert(mic) { rms = AudioCaptureEngine.meanSquareRoot(of: $0) }
        XCTAssertEqual(try XCTUnwrap(rms), 0.25, accuracy: 0.001)
    }

    func testReplacedInterfaceCannotFeedItsOldMixer() throws {
        let mic = buffer(format: .pcmFormatFloat32, channels: 6) { _ in }
        let replacement = buffer(format: .pcmFormatFloat32, channels: 3) { _ in }
        let input = try dictationInput(mic)
        XCTAssertNil(input.convert(replacement) { _ in XCTFail("Mismatched input reached the meter") })
    }

    func testPowerWeightsGlideAndReleaseBetweenBuffers() throws {
        let mic = buffer(format: .pcmFormatFloat32, channels: 3) { buf in
            buf.floatChannelData![0].update(repeating: 0.5, count: 512)
            buf.floatChannelData![2].update(repeating: 0.25, count: 512)
        }
        let input = try dictationInput(mic)
        _ = input.convert(mic) { mix in
            // Power ratio 4:1. The equal mix at the start is 0.25.
            XCTAssertEqual(mix.floatChannelData![0][0], 0.25, accuracy: 0.001)
            XCTAssertEqual(mix.floatChannelData![0][511], 0.45, accuracy: 0.001)
        }
        mic.floatChannelData![0].update(repeating: 0, count: 512)
        _ = input.convert(mic) { mix in
            XCTAssertEqual(mix.floatChannelData![0][0], 0.05, accuracy: 0.001)
            // After 32 ms at a 500 ms time constant: 0.25 / (1 + 4 exp(-0.064)).
            XCTAssertEqual(mix.floatChannelData![0][511], 0.05261, accuracy: 0.0001)
        }
    }

    func testSilentInputsKeepEqualWeightsBelowNoiseFloor() throws {
        let mic = buffer(format: .pcmFormatFloat32, channels: 4) { buf in
            buf.floatChannelData![2].update(repeating: 4e-7, count: 512)
        }
        let input = try dictationInput(mic)
        let recorded = try XCTUnwrap(input.convert(mic) { mix in
            XCTAssertEqual(mix.floatChannelData![0][511], 1e-7, accuracy: 1e-9)
        })
        XCTAssertLessThan(try XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: recorded)), 0.0001)
    }

    func testMultiChannelBufferMeasuresChannelZero() {
        let multi = buffer(format: .pcmFormatFloat32, channels: 3) { buf in
            for index in 0..<Int(buf.frameLength) {
                buf.floatChannelData![0][index] = 0.25
                buf.floatChannelData![1][index] = 0
                buf.floatChannelData![2][index] = 0
            }
        }
        XCTAssertEqual(try! XCTUnwrap(AudioCaptureEngine.meanSquareRoot(of: multi)), 0.25, accuracy: 0.01)
    }

    /// Ten ~10 ms sink buffers must read as the one 100 ms tap buffer they
    /// replace: the discard gate and the noise floor were tuned on 100 ms RMS.
    /// A loud 10 ms click followed by quiet must not read as a loud window.
    func testSmallBuffersAddUpToOneHundredMillisecondWindow() {
        var window = RMSWindow()
        var levels: [Float] = []
        for index in 0..<10 {
            let rms: Float = index == 0 ? 0.5 : 0.05
            if let level = window.add(rms: rms, frames: 480, windowFrames: 4_800) { levels.append(level) }
        }
        let expected = ((0.5 * 0.5 + 9 * 0.05 * 0.05) / 10 as Float).squareRoot()
        XCTAssertEqual(levels.count, 1)
        XCTAssertEqual(levels[0], expected, accuracy: 0.0001)
        XCTAssertNil(window.flush(), "the window empties once it reports")
    }

    /// A partial window of at least half a window still reports at the end,
    /// so a short word counts; a 10 ms click on its own does not.
    func testPartialWindowFlushesOnlyWhenLongEnough() {
        var window = RMSWindow()
        for _ in 0..<5 { XCTAssertNil(window.add(rms: 0.4, frames: 480, windowFrames: 4_800)) }
        XCTAssertEqual(try XCTUnwrap(window.flush(minimumFrames: 2_400)), 0.4, accuracy: 0.0001)
        XCTAssertNil(window.add(rms: 0.9, frames: 480, windowFrames: 4_800))
        XCTAssertNil(window.flush(minimumFrames: 2_400))
    }

    func testKeyUpKeepsOnlyTheBufferedAudioFromBeforeStop() {
        let stop: UInt64 = 5_000_000_000
        func kept(_ start: UInt64?, received: UInt64) -> AVAudioFrameCount {
            AudioCaptureEngine.framesBeforeStop(480, sampleRate: 48_000, capturedAt: start,
                                                receivedAt: received, cutoff: stop)
        }
        // The write queue can see all three buffers long after the key came up.
        let late = stop + 500_000_000
        XCTAssertEqual(kept(stop - 10_000_000, received: late), 480)
        XCTAssertEqual(kept(stop - 3_000_000, received: late), 144)
        XCTAssertEqual(kept(stop - 2_999_999, received: late), 143)
        XCTAssertEqual(kept(stop, received: late), 0)
        XCTAssertEqual(kept(stop + 1, received: late), 0)
        // Without a hardware clock only buffers already delivered are safe.
        XCTAssertEqual(kept(nil, received: stop - 1), 480)
        XCTAssertEqual(kept(nil, received: stop), 0)
        XCTAssertEqual(kept(nil, received: late), 0)
    }

    func testStopBeforeStartDoesNotBlockTheFollowingRecording() async {
        let mic = AudioCaptureEngine()
        _ = await mic.stop()
        // The next press ends before its deferred start even runs.
        mic.endInput(at: DispatchTime.now().uptimeNanoseconds)
        XCTAssertFalse(mic.canStartGraph)
        let skipped = await mic.stop()
        XCTAssertEqual(skipped.framesWritten, 0)
        XCTAssertTrue(mic.canStartGraph)
    }

    /// Include the 285 ms gap when Bluetooth restarts in call mode.
    func testOnlyShortDropoutsArePadded() {
        let ms: UInt64 = 1_000_000
        let base: UInt64 = 5_000_000_000
        XCTAssertEqual(AudioCaptureEngine.paddingFrames(expected: base, actual: base + 49 * ms, sampleRate: 16_000), 0)
        XCTAssertEqual(AudioCaptureEngine.paddingFrames(expected: base, actual: base + 140 * ms, sampleRate: 16_000), 2_240)
        XCTAssertEqual(AudioCaptureEngine.paddingFrames(expected: base, actual: base + 250 * ms, sampleRate: 16_000), 4_000)
        XCTAssertEqual(AudioCaptureEngine.paddingFrames(expected: base, actual: base + 285 * ms, sampleRate: 16_000), 4_560)
        XCTAssertEqual(AudioCaptureEngine.paddingFrames(expected: base, actual: base + 500 * ms, sampleRate: 16_000), 8_000)
        XCTAssertEqual(AudioCaptureEngine.paddingFrames(expected: base, actual: base + 501 * ms, sampleRate: 16_000), 0)
        XCTAssertEqual(AudioCaptureEngine.paddingFrames(expected: base + 10 * ms, actual: base, sampleRate: 16_000), 0)
    }
}
