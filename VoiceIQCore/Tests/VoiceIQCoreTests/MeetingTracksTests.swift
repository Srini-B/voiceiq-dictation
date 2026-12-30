import XCTest
import VoiceIQBridge
import VoiceIQSpeech
@testable import VoiceIQCore

/// Speaker ids on a call with two tracks: synthetic tones stand in for speech.
final class MeetingTracksTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MeetingTracksTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testQuietFirstSpeakerIsNotMistakenForRoomTone() throws {
        // With no long silence the quiet voice fills the bottom decile.
        enum Opening { case voice, broadband, fan, lightWind, hum, lowHum }
        for (opening, gap) in [(Opening.voice, 0), (.voice, 19_200), (.voice, 40_000), (.broadband, 0),
                               (.fan, 0), (.lightWind, 0), (.hum, 0), (.lowHum, 0)] {
            let url = root.appendingPathComponent("meeting.caf")
            var seed: UInt32 = 42
            var wind = [Double](repeating: 0, count: 12)
            try FarSideSpeakers.writeMix(duration: 10 + Double(gap) / 16_000, samples: { range in
                let first = Int(range.lowerBound * 16_000), last = Int(range.upperBound * 16_000)
                return (first..<last).map { i -> Int16 in
                    if i < 64_000 && opening != .voice {
                        // Match the quiet voice at about -32 dBFS.
                        seed = seed &* 1_664_525 &+ 1_013_904_223
                        let noise = Double(seed) / Double(UInt32.max) * 2 - 1
                        if opening == .broadband { return Int16(1_426 * noise) }
                        wind[i % wind.count] = noise
                        let hz = opening == .lowHum ? 100.0 : 120.0
                        let hum = 0.3 * sin(2 * .pi * hz * Double(i) / 16_000)
                        if opening == .hum || opening == .lowHum { return Int16(3_880 * hum) }
                        if opening == .lightWind { return Int16(3_610 * (wind.reduce(0, +) / 24 + hum)) }
                        return Int16(3_050 * (wind.reduce(0, +) / 12 + hum))
                    }
                    let amplitude = i < 64_000 ? 1_164.0 : (i < 64_000 + gap ? 73.0 : 4_634.0)
                    let frequency = i < 64_000 ? 220.0 : 300.0
                    return Int16(amplitude * sin(2 * .pi * frequency * Double(i) / 16_000))
                }
            }, to: url)
            XCTAssertTrue(try AudioMixer.speechStats(url: url).hasSpeech)
            let mic = try TrackAudio(url: url)
            if gap == 40_000 {
                XCTAssertEqual(mic.activeRegions(), [0...4.4, 6.1...12.5])
            } else {
                XCTAssertEqual(mic.activeRegions(), [(opening == .voice ? 0 : 3.6)...(10 + Double(gap) / 16_000)])
            }
            if gap == 0 {
                let system = try track("system.caf", duration: 10, loud: [4...10])
                let call = CallAudio(mic: mic, system: system, detectedCall: true)
                XCTAssertTrue(call.isOnline)
                XCTAssertEqual(call.sources(0...3.9).mic, opening == .voice ? 40 : 0)
                if opening == .voice {
                    // Play the same voice remotely with a 6 dB quieter echo on the mic.
                    let echo = root.appendingPathComponent("echo.caf")
                    try FarSideSpeakers.writeMix(duration: 10, samples: { range in
                        try mic.samples(range).map { $0 / 2 }
                    }, to: echo)
                    let mixed = CallAudio(mic: try TrackAudio(url: echo), system: mic, detectedCall: true)
                    XCTAssertTrue(mixed.isOnline)
                    XCTAssertEqual(mixed.sources(0...3.9).system, 40)
                    XCTAssertEqual(mixed.sources(0...3.9).mic, 0)
                }
            }
        }
    }

    // Freeze the v0.29.0 mixed decision independently of CallAudio. A new
    // model may fix a wrong window, but must preserve every correct one.
    private func checkMixed(_ call: CallAudio, _ windows: Range<Int>, remote: Bool?,
                            _ label: String = "", line: UInt = #line) {
        let mic = call.mic, system = call.system
        for i in windows {
            let micLevel = mic.levels.indices.contains(i) ? mic.levels[i] : -120
            let systemLevel = system.levels.indices.contains(i) ? system.levels[i] : -120
            let quietMic = mic.quietSpeech.indices.contains(i) && mic.quietSpeech[i]
            let quietSystem = system.quietSpeech.indices.contains(i) && system.quietSpeech[i]
            let near = micLevel > mic.floor + 10 || quietMic
            let dominates = systemLevel - system.speechLevel >= micLevel - mic.speechLevel
            let loud = systemLevel > max(system.floor + 10, system.speechLevel - 15, -70)
            let far = (loud && (micLevel <= mic.floor + 10 || dominates))
                || (quietSystem && (!near || quietMic || dominates))
            let time = (Double(i) + 0.5) / 10
            let result = call.sources(time...time)
            let wantSystem = remote == true, wantMic = remote == false
            if (far == wantSystem && result.system != (wantSystem ? 1 : 0))
                || ((near && !far) == wantMic && result.mic != (wantMic ? 1 : 0)) {
                XCTFail("\(label) window \(i) regressed from v0.29.0 (near \(near), far \(far)) to \(result)", line: line)
                return
            }
        }
    }

    func testQuietPlaybackAndMixedTrackLeaks() throws {
        func voice(_ name: String, quiet: Double, bias: Double = 0, openingPitch: Double = 220,
                   loud: Double = 4_634, harmonics: (Double, Double, Double)? = nil,
                   silentEnd: Bool = false, tail: Double? = nil) throws -> TrackAudio {
            let url = root.appendingPathComponent(name)
            try FarSideSpeakers.writeMix(duration: 10, samples: { range in
                let first = Int(range.lowerBound * 16_000), last = Int(range.upperBound * 16_000)
                return (first..<last).map { i -> Int16 in
                    if silentEnd && i >= 144_000 { return 0 }
                    if let (hz, second, third) = harmonics, i < 64_000 {
                        let phase = 2 * Double.pi * hz * Double(i) / 16_000
                        let wave = sin(phase) + second * sin(2 * phase) + third * sin(3 * phase)
                        return Int16(quiet * wave)
                    }
                    var amplitude = i < 64_000 ? quiet : loud
                    if let tail, (16_000..<20_800).contains(i) || (48_000..<52_800).contains(i) {
                        amplitude = tail
                    }
                    let pitch = i < 4_800 ? openingPitch : (i < 64_000 ? 220 : 300)
                    return Int16(bias + amplitude * sin(2 * .pi * pitch * Double(i) / 16_000))
                }
            }, to: url)
            return try TrackAudio(url: url)
        }
        let system = try voice("system.caf", quiet: 582)
        _ = try track("mic.caf", duration: 10, loud: [])
        let turn = TranscriptSegment(speaker: "s1", text: "Hi", chunkIndex: 0, start: 0, end: 4)
        XCTAssertEqual(PlaybackTracks(folder: root).tracks(for: [turn], in: root)["s1"], system.url)

        let micURL = root.appendingPathComponent("mic.caf")
        // Centered clicks raise the broadband estimate while leaving a
        // repeating room voice under the competing playback threshold.
        try FarSideSpeakers.writeMix(duration: 10, samples: { range in
            let first = Int(range.lowerBound * 16_000), last = Int(range.upperBound * 16_000)
            return (first..<last).map { i -> Int16 in
                let amplitude = i < 64_000 ? 582.0 : (i < 136_000 ? 4_634.0 : 0)
                let click = i % 1_600 == 800 ? (i < 136_000 ? 12_000.0 : 8_000.0) : 0
                return Int16(amplitude * sin(2 * .pi * 220 * Double(i) / 16_000) + click)
            }
        }, to: micURL)
        let room = CallAudio(mic: try TrackAudio(url: micURL), system: system)
        XCTAssertFalse(room.isOnline)
        XCTAssertEqual(Array(room.micSpeech.prefix(40)), Array(repeating: false, count: 40))
        XCTAssertEqual(Array(room.mic.quietSpeech.prefix(40)), Array(repeating: true, count: 40))
        XCTAssertEqual(PlaybackTracks(folder: root).tracks(for: [turn], in: root)["s1"], micURL)
        let owner = try voice("mic.caf", quiet: 1_164)
        // Without call evidence, a quiet system leak must not replace a room speaker.
        XCTAssertEqual(PlaybackTracks(folder: root).tracks(for: [turn], in: root)["s1"], owner.url)
        let echo = try voice("echo.caf", quiet: 582, loud: 1_644)
        let listening = CallAudio(mic: echo, system: owner, detectedCall: true)
        XCTAssertTrue(listening.isOnline)
        XCTAssertEqual(listening.sources(0...3.9).system, 40)
        XCTAssertEqual(listening.sources(0...3.9).mic, 0)
        let mixed = CallAudio(mic: owner, system: system, detectedCall: true)
        XCTAssertTrue(mixed.isOnline)
        checkMixed(mixed, 0..<40, remote: false)
        let remote = CallAudio(mic: system, system: owner, detectedCall: true)
        XCTAssertEqual(remote.sources(0...3.9).system, 40)
        XCTAssertEqual(remote.sources(0...3.9).mic, 0)
        let clean = CallAudio(mic: owner, system: system, micIsEchoFree: true)
        XCTAssertEqual(clean.sources(0...3.9).mic, 40)
        XCTAssertEqual(clean.sources(0...3.9).system, 40)
        // Only the system track has a loud reference. Moving it above or
        // below the mix target must not reverse which side carries the echo.
        let loudCall = CallAudio(mic: try voice("mic.caf", quiet: 1_455, loud: 4_110),
                                 system: try voice("system.caf", quiet: 2_910, loud: 11_640), detectedCall: true)
        XCTAssertTrue(loudCall.isOnline)
        XCTAssertEqual(loudCall.sources(0...3.9).system, 40)
        XCTAssertEqual(loudCall.sources(0...3.9).mic, 0)
        var meta = MeetingMeta(id: MeetingID(), startedAt: Date())
        meta.source = .app(bundleID: "example.call", name: "Call")
        try JSONEncoder().encode(meta).write(to: root.appendingPathComponent("meta.json"))
        XCTAssertEqual(PlaybackTracks(folder: root).tracks(for: [turn], in: root)["s1"], loudCall.system.url)
        // The mic now clears the loud threshold, but only during far-side speech.
        let strongEcho = CallAudio(mic: try voice("mic.caf", quiet: 1_455, loud: 4_634),
                                   system: loudCall.system, detectedCall: true)
        XCTAssertTrue(strongEcho.isOnline)
        XCTAssertEqual(strongEcho.sources(0...3.9).system, 40)
        XCTAssertEqual(strongEcho.sources(0...3.9).mic, 0)
        // Two 300 ms tails between quiet bursts are not six owner windows.
        let tails = CallAudio(mic: try voice("tails.caf", quiet: 600, loud: 2_000, tail: 1_950),
                              system: try voice("bursts.caf", quiet: 2_910, loud: 11_640, tail: 0),
                              detectedCall: true)
        XCTAssertTrue(tails.isOnline)
        XCTAssertEqual(tails.sources(0...0.9).system, 10)
        XCTAssertEqual(tails.sources(0...0.9).mic, 0)
        // With a mic-only final second the quiet mic voice is closer to its
        // own loud level than the louder system background is to its own.
        let independent = CallAudio(mic: strongEcho.mic,
                                    system: try voice("background.caf", quiet: 2_910, loud: 11_640, silentEnd: true),
                                    detectedCall: true)
        XCTAssertTrue(independent.isOnline)
        checkMixed(independent, 0..<40, remote: false)
        let softCall = CallAudio(mic: try voice("mic.caf", quiet: 820, loud: 2_317),
                                 system: try voice("system.caf", quiet: 410, loud: 1_644), detectedCall: true)
        XCTAssertTrue(softCall.isOnline)
        checkMixed(softCall, 0..<40, remote: false)
        for bias in [-750.0, 750.0] {
            let biased = try voice("biased.caf", quiet: 1_164, bias: bias)
            XCTAssertEqual(biased.activeRegions(), [0...10])
        }
        // A short 120 Hz vowel is not persistent hum.
        let short = try voice("short.caf", quiet: 1_164, openingPitch: 120)
        XCTAssertEqual(short.activeRegions(pad: 0), [0...10])
        for partials in [(120.0, 0.5, 0.25), (120, 0.30, 0.10), (116, 0.35, 0.20)] {
            let sustained = try voice("sustained.caf", quiet: 1_164, harmonics: partials)
            XCTAssertEqual(sustained.activeRegions(pad: 0), [0...10], "\(partials)")
            let vowel = CallAudio(mic: sustained, system: try track("silent.caf", duration: 10, loud: []))
            XCTAssertEqual(vowel.sources(0...3.9).mic, 40, "\(partials)")
        }
    }

    func testMixedAttributionNeverRegressesFrom0290() throws {
        func recording(_ name: String, levels: [Double], noise: Range<Int> = 0..<0,
                       addedNoise: Double? = nil, mute: Range<Int> = 0..<0, harmonics: [Double] = []) throws -> TrackAudio {
            let url = root.appendingPathComponent(name)
            let amplitudes = levels.map { 32_768 * sqrt(2.0) * pow(10, $0 / 20) }
            let openingFrames = levels.prefix(while: { $0 == levels[0] }).count * 1_600
            // Uniform noise has RMS equal to its peak divided by sqrt(3).
            let noisePeak = addedNoise.map { 32_768 * sqrt(3.0) * pow(10.0, $0 / 20) } ?? 0
            var seed: UInt32 = 42
            func sampleNoise() -> Double {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                return Double(seed) / Double(UInt32.max) * 2 - 1
            }
            try FarSideSpeakers.writeMix(duration: Double(levels.count) / 10, samples: { range in
                let first = Int(range.lowerBound * 16_000), last = Int(range.upperBound * 16_000)
                return (first..<last).map { i -> Int16 in
                    if noise.contains(i / 1_600) {
                        return Int16(amplitudes[i / 1_600] * sqrt(1.5) * sampleNoise())
                    }
                    let phase = 2 * Double.pi * Double(i) / 16_000
                    let wave: Double
                    if let harmonic = harmonics.first {
                        let extra = harmonics.count > 1 ? 0.3 * sin(harmonics[1] * phase) : 0
                        wave = (sin(200 * phase) + 0.5 * sin(harmonic * phase) + extra) / sqrt(harmonics.count > 1 ? 1.34 : 1.25)
                    } else {
                        wave = sin((i < openingFrames ? 220.0 : 300.0) * phase)
                    }
                    let value = amplitudes[i / 1_600] * wave + (noisePeak > 0 ? noisePeak * sampleNoise() : 0)
                    return mute.contains(i / 1_600) ? 0 : Int16(value)
                }
            }, to: url)
            return try TrackAudio(url: url)
        }
        func check(system: (Double, Double), mic: (Double, Double), owner: Double?,
                   noise: Double? = nil, tail: Double = -80, broadbandTail: Bool = false,
                   mute: Range<Int> = 0..<0, pause: Int = 0, harmonics: [Double] = [],
                   remote: Bool = true, line: UInt = #line) throws {
            let far = try recording("system.caf", levels: Array(repeating: system.0, count: 80)
                + Array(repeating: system.1, count: 102) + Array(repeating: -80, count: 18 + pause))
            let near = try recording("mic.caf", levels: Array(repeating: mic.0, count: 80)
                + Array(repeating: mic.1, count: 102) + Array(repeating: tail, count: 3)
                + Array(repeating: owner ?? -120, count: 15) + Array(repeating: -120, count: pause),
                noise: broadbandTail ? 182..<185 : 0..<0, addedNoise: noise, mute: mute, harmonics: harmonics)
            let call = CallAudio(mic: near, system: far, detectedCall: true)
            let label = "\(system)/\(mic) owner \(String(describing: owner)), noise \(String(describing: noise)), mute \(mute), pause \(pause), tones \(harmonics)"
            XCTAssertTrue(call.isOnline, label, line: line)
            checkMixed(call, 0..<80, remote: remote, label, line: line)
            checkMixed(call, 185..<200, remote: owner == nil ? nil : false, label, line: line)
        }
        // Gate 4: no solo reference, or only a half-second of solo speech.
        for noise in [nil, -71.0, -69, -50] {
            try check(system: (-34, -18), mic: (-28, -12), owner: nil, noise: noise, tail: -120)
            let source = try recording("system.caf", levels: Array(repeating: -28, count: 80)
                + Array(repeating: -12, count: 99) + Array(repeating: -80, count: 21))
            let mic = try recording("mic.caf", levels: Array(repeating: -29, count: 80)
                + Array(repeating: -18, count: 99) + Array(repeating: -120, count: 21), addedNoise: noise)
            checkMixed(CallAudio(mic: mic, system: source, detectedCall: true), 0..<80, remote: false, "owner \(String(describing: noise))")
        }
        let soloSystem = try recording("system.caf", levels: Array(repeating: -28, count: 80)
            + Array(repeating: -12, count: 102) + Array(repeating: -80, count: 43))
        let soloMic = try recording("mic.caf", levels: Array(repeating: -29, count: 80)
            + Array(repeating: -18, count: 102) + Array(repeating: -80, count: 38) + Array(repeating: -12, count: 5))
        let solo = CallAudio(mic: soloMic, system: soloSystem, detectedCall: true)
        XCTAssertEqual(solo.sources(0...7.9).mic, 80)
        XCTAssertEqual(solo.sources(22...22.4).mic, 5)
        func db(_ amplitude: Double) -> Double { 20 * log10(amplitude / (32_768 * sqrt(2))) }
        for (quiet, loud, pickup, echo) in [(-28.0, -12.0, -34.0, -18.5), (db(2910), db(11640), db(1455), db(4634))] {
            let source = try recording("system.caf", levels: Array(repeating: quiet, count: 40) + Array(repeating: loud, count: 60))
            let mic = try recording("mic.caf", levels: Array(repeating: pickup, count: 40) + Array(repeating: echo, count: 60), addedNoise: -50)
            XCTAssertEqual(CallAudio(mic: mic, system: source, detectedCall: true).sources(0...3.9).system, 40)
        }
        let lone = try recording("system.caf", levels: Array(repeating: -34, count: 40) + Array(repeating: -18, count: 60))
        _ = try recording("mic.caf", levels: Array(repeating: -120, count: 100), addedNoise: -36, mute: 80..<91)
        let turn = TranscriptSegment(speaker: "s1", text: "Hi", chunkIndex: 0, start: 0, end: 4)
        XCTAssertEqual(PlaybackTracks(folder: root).tracks(for: [turn], in: root)["s1"], lone.url)
        let hiss = try recording("mic.caf", levels: Array(repeating: -74, count: 40)
            + Array(repeating: -85, count: 60), noise: 0..<100)
        XCTAssertEqual(PlaybackTracks(folder: root).tracks(for: [turn], in: root)["s1"], lone.url)
        XCTAssertEqual(CallAudio(mic: hiss, system: lone, micIsEchoFree: true).sources(0...3.9).mic, 0)
        for owner in [-22.0, -18.0, -16.0, -14.0] {
            for noise in [nil, -50.0, -45, -42] {
                try check(system: (-28, -12), mic: (-34, -18), owner: owner, noise: noise)
            }
        }
        try check(system: (-28, -12), mic: (-34, -18), owner: -22, noise: -50, mute: 100..<101)
        try check(system: (-30, -12), mic: (-38, -20), owner: -20, noise: -42)
        for owner in [-12.0, -16.0] {
            try check(system: (-34, -18), mic: (-28, -12), owner: owner, noise: -50)
        }
        // A lower pitched tail isn't a noise bed. Broadband noise, however,
        // can exceed a small boost or coexist with a louder owner.
        try check(system: (-34, -18), mic: (-26.5, -12), owner: -12, tail: -30, remote: false)
        try check(system: (-34, -18), mic: (-26.5, -12), owner: -12, tail: -31, broadbandTail: true, remote: false)
        try check(system: (-41, -18), mic: (-34.5, -12), owner: -12, tail: -43, remote: false)
        for mute in [0..<0, 100..<101, 80..<101] {
            for pause in [0, 25, 75] {
                try check(system: (-28, -12), mic: (-28.5, -12.5), owner: -12.5, noise: -36, mute: mute, pause: pause)
                try check(system: (-34, -18), mic: (-28, -12), owner: -10.9, noise: -32, mute: mute, pause: pause)
                try check(system: (-28, -12), mic: (-34, -18), owner: nil, noise: -32, tail: -120, mute: mute, pause: pause)
            }
        }
        for noise in [-29.0, -28, -27] {
            for mute in [0..<0, 80..<101] {
                try check(system: (-28, -12), mic: (-34, -18), owner: nil, noise: noise, tail: -120, mute: mute)
            }
        }
        // A long noise-only pause should not set the lift for the opening.
        let distant = try recording("system.caf", levels: Array(repeating: -40, count: 50)
            + Array(repeating: -18, count: 100) + Array(repeating: -48, count: 150))
        let pickup = try recording("mic.caf", levels: Array(repeating: -34, count: 50)
            + Array(repeating: -12, count: 175) + Array(repeating: -120, count: 75), addedNoise: -40)
        let paused = CallAudio(mic: pickup, system: distant, detectedCall: true)
        checkMixed(paused, 0..<50, remote: true)
        checkMixed(paused, 150..<225, remote: false)

        // Noise alone after a mute isn't an owner, even without quiet words.
        let loudOnly = try recording("system.caf", levels: Array(repeating: -12, count: 179)
            + Array(repeating: -80, count: 21))
        let muted = try recording("mic.caf", levels: Array(repeating: -18, count: 179)
            + Array(repeating: -120, count: 21), addedNoise: -32, mute: 80..<101)
        let listening = CallAudio(mic: muted, system: loudOnly, detectedCall: true)
        XCTAssertTrue(listening.isOnline)
        checkMixed(listening, 179..<200, remote: nil)

        // The same noisy mic opening is echo under remote speech, but
        // owner evidence when the other track is silent or echo-free.
        let faint = try recording("mic.caf", levels: Array(repeating: -34, count: 80)
            + Array(repeating: -11, count: 99) + Array(repeating: -120, count: 21),
            addedNoise: -32, mute: 80..<101)
        for opening in [-31.0, -80] {
            let source = try recording("system.caf", levels: Array(repeating: opening, count: 80)
                + Array(repeating: -8, count: 99) + Array(repeating: -80, count: 21))
            let mixed = CallAudio(mic: faint, system: source, detectedCall: true)
            checkMixed(mixed, 0..<80, remote: opening == -31)
            let clean = CallAudio(mic: faint, system: source, micIsEchoFree: true, detectedCall: true)
            XCTAssertEqual(clean.sources(0...7.9).mic, 80)
        }
        // Move the remote word through the call detector's 15 dB cutoff.
        // The weaker echo must not win on either side of it.
        for loud in [-12.0, -13, -14, -16] {
            let source = try recording("system.caf", levels: Array(repeating: -28, count: 80)
                + Array(repeating: loud, count: 99) + Array(repeating: -80, count: 21))
            for noise in [-45.0, -36, -32] {
                for mute in [0..<0, 80..<101] {
                    let echo = try recording("mic.caf", levels: Array(repeating: -34, count: 80)
                        + Array(repeating: loud - 6, count: 99) + Array(repeating: -120, count: 21),
                        addedNoise: noise, mute: mute)
                    let call = CallAudio(mic: echo, system: source, detectedCall: true)
                    let label = "\(loud), noise \(noise), mute \(mute)"
                    XCTAssertTrue(call.isOnline, label)
                    checkMixed(call, 0..<80, remote: true, label)
                    if !mute.isEmpty {
                        let clean = CallAudio(mic: echo, system: source, micIsEchoFree: true, detectedCall: true)
                        XCTAssertEqual(clean.sources(0...7.9).system, 80, label)
                        XCTAssertEqual(clean.sources(0...7.9).mic, 80, label)
                    }
                }
            }
            for pause in [3, 25] {
                try check(system: (-28, loud), mic: (-28.5, loud - 0.5), owner: loud - 0.5,
                          noise: -36, mute: 80..<101, pause: pause)
                try check(system: (-28, loud), mic: (-25, loud - 0.5), owner: loud - 0.5,
                          noise: -36, mute: 80..<101, pause: pause, remote: false)
            }
            for noise in [-36.0, -35] {
                for pause in [0, 3] {
                    try check(system: (-28, loud), mic: (-34, loud - 6), owner: loud - 6,
                              noise: noise, mute: 80..<101, pause: pause)
                }
            }
            // Listen-only calls have no solo mic reference for gain.
            for gain in [-0.5, 2.0] {
                for mute in [0..<0, 80..<101] {
                    let echo = try recording("mic.caf", levels: Array(repeating: -28 + gain, count: 80)
                        + Array(repeating: loud + gain, count: 99) + Array(repeating: -120, count: 21),
                        addedNoise: -36, mute: mute)
                    let call = CallAudio(mic: echo, system: source, detectedCall: true)
                    let label = "listen-only \(loud), gain \(gain), mute \(mute)"
                    checkMixed(call, 0..<80, remote: true, label)
                }
            }
        }
        // Without a pause, the quiet echo can set the mic floor so high
        // that even the loud passage supplies no usable speech reference.
        for (opening, pickup, loud, noise) in [(-22.2, -28.2, -18.0, -39.0), (-24.04, -30.06, -21.04, -60.0)] {
            let source = try recording("system.caf", levels: Array(repeating: opening, count: 40)
                + Array(repeating: -12, count: 60))
            let echo = try recording("mic.caf", levels: Array(repeating: pickup, count: 40)
                + Array(repeating: loud, count: 60), addedNoise: noise)
            let call = CallAudio(mic: echo, system: source, detectedCall: true)
            XCTAssertEqual(call.sources(0...3.9).system, 40, "opening \(opening)")
            XCTAssertEqual(call.sources(0...3.9).mic, 0, "opening \(opening)")
        }
        // No separate owner sample: the opening mic voice is 5 dB above
        // the expected echo even though the system track is louder.
        let other = try recording("system.caf", levels: Array(repeating: -28, count: 80)
            + Array(repeating: -14, count: 99) + Array(repeating: -80, count: 21))
        let stronger = try recording("mic.caf", levels: Array(repeating: -29, count: 80)
            + Array(repeating: -20, count: 99) + Array(repeating: -120, count: 21),
            addedNoise: -36, mute: 80..<101)
        let lead = CallAudio(mic: stronger, system: other, detectedCall: true)
        XCTAssertEqual(lead.sources(0...7.9).mic, 80)
        XCTAssertEqual(lead.sources(0...7.9).system, 0)
        for noise in [-71.0, -65] {
            try check(system: (-28, -14), mic: (-33.2, -20), owner: -20,
                      noise: noise, pause: 25, remote: false)
        }
        let soft = try recording("mic.caf", levels: Array(repeating: -34, count: 50)
            + Array(repeating: -18, count: 150), addedNoise: -32, mute: 50..<75)
        let silent = try recording("system.caf", levels: Array(repeating: -120, count: 50)
            + Array(repeating: -12, count: 150))
        XCTAssertEqual(CallAudio(mic: soft, system: silent, detectedCall: true).sources(0...4.9).mic, 50)

        // Echo-free overlap keeps both speakers across the pitch gap.
        let quiet = try recording("system.caf", levels: Array(repeating: -34, count: 50)
            + Array(repeating: -18, count: 100) + Array(repeating: -80, count: 50))
        for overlap in [false, true] {
            let local = try recording("mic.caf", levels: Array(repeating: overlap ? -24 : -120, count: 50)
                + Array(repeating: -120, count: 150))
            let clean = CallAudio(mic: local, system: quiet, micIsEchoFree: true, detectedCall: true)
            XCTAssertTrue(clean.isOnline)
            XCTAssertEqual(clean.sources(0...4.9).system, 50)
            XCTAssertEqual(clean.sources(0...4.9).mic, overlap ? 50 : 0)
        }

        // The louder owner should win after the first 25 quiet echo windows.
        let background = try recording("system.caf", levels: Array(repeating: -34, count: 80)
            + Array(repeating: -18, count: 102) + Array(repeating: -80, count: 18))
        let changing = try recording("mic.caf", levels: Array(repeating: -35, count: 25)
            + Array(repeating: -26.5, count: 55) + Array(repeating: -12, count: 102)
            + Array(repeating: -120, count: 3) + Array(repeating: -12, count: 15), addedNoise: -39)
        let switched = CallAudio(mic: changing, system: background, detectedCall: true)
        checkMixed(switched, 0..<25, remote: true)
        checkMixed(switched, 25..<80, remote: false)
        checkMixed(switched, 185..<200, remote: false)
        for tones in [[2_800.0], [6_000.0], [3_400.0, 4_600.0]] {
            try check(system: (-34, -18), mic: (-27.75, -12), owner: -12, tail: -31,
                      broadbandTail: true, harmonics: tones, remote: false)
            try check(system: (-28, -12), mic: (-28.5, -12.5), owner: -12.5, noise: -36, harmonics: tones)
            try check(system: (-34, -18), mic: (-28, -12), owner: -10.9, noise: -32, harmonics: tones)
        }
        // Straddle the decision point: +0.5 dB becomes zero; −6 dB stays −6.
        for delta in [-0.25, 0.25] {
            try check(system: (-28, -12), mic: (-28 + delta, -12.5), owner: -12.5, remote: delta < 0)
            try check(system: (-34, -18), mic: (-28 + delta, -12), owner: -12, remote: delta < 0)
        }

        // Unvoiced system noise can miss the speech gate and still echo.
        let noisySystem = try recording("noise.caf", levels: Array(repeating: -34, count: 35)
            + Array(repeating: -10, count: 60) + Array(repeating: -25, count: 10), noise: 95..<105)
        let echo = try recording("echo.caf", levels: Array(repeating: -40, count: 35)
            + Array(repeating: -18, count: 60) + Array(repeating: -31, count: 10)
            + Array(repeating: -60, count: 15), noise: 95..<105)
        let noisy = CallAudio(mic: echo, system: noisySystem, detectedCall: true)
        XCTAssertTrue(noisy.isOnline)
        checkMixed(noisy, 0..<35, remote: true)
        checkMixed(noisy, 105..<120, remote: nil)
        let longer = try recording("longer.caf", levels: Array(repeating: -18, count: 105)
            + Array(repeating: -34, count: 15))
        let overhang = CallAudio(mic: noisySystem, system: longer, detectedCall: true)
        checkMixed(overhang, 105..<120, remote: true)
        XCTAssertEqual(overhang.sources(10.5...11.9).system, 15)

        // The opposite: room tone below the mic must not hide owner speech.
        let room = try recording("room.caf", levels: Array(repeating: -28, count: 40)
            + Array(repeating: -10, count: 50) + Array(repeating: -36, count: 30), noise: 90..<120)
        let owner = try recording("owner.caf", levels: Array(repeating: -31, count: 40)
            + Array(repeating: -24, count: 65) + Array(repeating: -60, count: 15))
        let mixed = CallAudio(mic: owner, system: room, detectedCall: true)
        XCTAssertTrue(mixed.isOnline)
        checkMixed(mixed, 0..<40, remote: false)
    }

    private var splitModes: [Bool] {
        #if os(macOS)
        [false, true]
        #else
        [false]
        #endif
    }

    // Keep the two-request fixture short without changing production window sizes.
    private actor ShortWindows: CloudSpeechClient {
        nonisolated let provider = CloudProvider.assemblyAI
        nonisolated let meetingWindowSpeech = 9.0
        nonisolated let speakersPerRequest: Int? = nil
        func transcribeSpeakers(audio: Data, seconds: Double, speakerLabels: Bool, deadline: TimeInterval) throws -> [DiarizedWord] {
            throw TranscriptionError.approvalRequired
        }
        func validateKey() -> KeyCheck { .rejected(nil) }
        func write(prompt: String, model: String, deadline: TimeInterval) throws -> (text: String, start: LineStart) { throw MeetingFailure.noKey }
        func chat(system: String, turns: [(user: String, model: String)], question: String,
                  model: String, deadline: TimeInterval, stage: UsageStage) throws -> String { throw MeetingFailure.noKey }
        func notesJSON(prompt: String, model: String, deadline: TimeInterval) throws -> String { throw MeetingFailure.noKey }
    }

    func testChangedFirstWindowInvalidatesDependentSpeakerIDs() async throws {
        for split in splitModes {
            let folder = root.appendingPathComponent(UUID().uuidString)
            let old = folder.appendingPathComponent("transcribe-v10-assemblyai-9")
            let current = folder.appendingPathComponent("transcribe-v11-assemblyai-9")
            for directory in [old, current] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            var meta = MeetingMeta(id: MeetingID(), startedAt: Date())
            if split { meta.source = .app(bundleID: "example.call", name: "Call") }
            try JSONEncoder().encode(meta).write(to: folder.appendingPathComponent("meta.json"))
            let silent = try track(split ? "mic.caf" : "system.caf", duration: 17, loud: [])
            try FileManager.default.copyItem(at: silent.url, to: folder.appendingPathComponent(silent.url.lastPathComponent))
            if split { try FileManager.default.copyItem(at: silent.url, to: folder.appendingPathComponent("mic-aec.caf")) }
            try FarSideSpeakers.writeMix(duration: 17, samples: { range in
                let first = Int(range.lowerBound * 16_000), last = Int(range.upperBound * 16_000)
                return (first..<last).map { i -> Int16 in
                    let t = Double(i) / 16_000
                    if t >= 8 && t < 11 { return 823 }
                    if t < 4 { return Int16(1_164 * sin(2 * .pi * 120 * t)) }
                    return Int16(9_000 * sin(2 * .pi * 300 * t))
                }
            }, to: folder.appendingPathComponent(split ? "system.caf" : "mic.caf"))
            let prefix = split ? "far-" : ""
            let worker = MeetingTranscriber(client: ShortWindows())
            let audio = try MeetingTranscriber.callAudio(folder: folder)
            XCTAssertEqual(audio.isOnline && audio.micIsEchoFree, split)
            let cuts = worker.windows(audio.activeRegions())
            XCTAssertEqual(cuts.count, 2)
            XCTAssertEqual(cuts.last, [10.6...17.0])
            for index in 0...1 {
                let saved = word("old", "s1", index == 0 ? 6 : 12)
                try JSONEncoder().encode([saved]).write(to: old.appendingPathComponent("\(prefix)\(index).json"))
            }
            try JSONEncoder().encode([word("first", "s1", 6)]).write(to: current.appendingPathComponent("\(prefix)0.json"))
            do {
                _ = try await worker.transcribe(folder: folder)
                XCTFail("Second window still linked to the old first speaker")
            } catch { XCTAssertEqual(error as? MeetingFailure, .incompatibleWindows) }
            try JSONEncoder().encode([word("second", "s2", 12)]).write(to: current.appendingPathComponent("\(prefix)1.json"))
            let result = try await worker.transcribe(folder: folder)
            XCTAssertEqual(result.map(\.text), ["first", "second"])
            XCTAssertEqual(Set(result.map(\.speaker)).count, 2)
        }
    }

    @MainActor func testShippedRoomAndSplitWindowsRequireApprovalOnlyForChangedCuts() async throws {
        for split in splitModes {
            for (hz, bias) in [(220.0, 0.0), (120.0, 0.0), (220.0, 1_000.0)] {
                let changedCuts = hz == 120 || bias != 0
                let store = MeetingStore(root: root.appendingPathComponent(UUID().uuidString))
                var meta = MeetingMeta(id: MeetingID(), startedAt: Date())
                if split { meta.source = .app(bundleID: "example.call", name: "Call") }
                let folder = try store.create(meta: meta)
                let other = try track(split ? "mic.caf" : "system.caf", duration: 12, loud: split ? [0...2] : [])
                try FileManager.default.copyItem(at: other.url, to: folder.appendingPathComponent(other.url.lastPathComponent))
                if split { try FileManager.default.copyItem(at: other.url, to: folder.appendingPathComponent("mic-aec.caf")) }
                // 0.29.0 kept the voice and hum, but missed the DC-biased voice.
                try FarSideSpeakers.writeMix(duration: 12, samples: { range in
                    let first = Int(range.lowerBound * 16_000), last = Int(range.upperBound * 16_000)
                    return (first..<last).map { i -> Int16 in
                        let frequency = i < 64_000 ? hz : 300.0
                        let amplitude = i < 64_000 ? 1_164.0 : 9_000.0
                        let offset = i < 64_000 ? bias : 0
                        return Int16(offset + amplitude * sin(2 * .pi * frequency * Double(i) / 16_000))
                    }
                }, to: folder.appendingPathComponent(split ? "system.caf" : "mic.caf"))
                let audio = try MeetingTranscriber.callAudio(folder: folder)
                XCTAssertEqual(audio.isOnline && audio.micIsEchoFree, split)
                let clients: [any CloudSpeechClient] = [CloudClients.keyless.assemblyAI, CloudClients.keyless.gemini]
                for client in clients {
                    let suffix = "\(client.provider.rawValue)-\(Int(client.meetingWindowSpeech))"
                    let version = bias == 0 ? "v10" : (client.provider == .gemini ? "v9" : "v8")
                    let old = folder.appendingPathComponent("transcribe-\(version)-\(suffix)")
                    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
                    for prefix in split ? ["mic-", "far-"] : [""] {
                        let owner = prefix == "mic-"
                        let saved = word(owner ? "owner" : "saved", owner ? MeetingSpeaker.you : "s1", owner ? 1 : 6)
                        try JSONEncoder().encode([saved]).write(to: old.appendingPathComponent("\(prefix)0.json"))
                    }
                    var worker = MeetingTranscriber(client: client)
                    if split && client.provider == .assemblyAI {
                        // Before the first upload, inspect even the other track.
                        let missing = old.appendingPathComponent(changedCuts ? "mic-0.json" : "far-0.json")
                        let data = try Data(contentsOf: missing)
                        try FileManager.default.removeItem(at: missing)
                        do {
                            _ = try await worker.transcribe(folder: folder)
                            XCTFail("A track is missing")
                        } catch {
                            if changedCuts { XCTAssertEqual(error as? MeetingFailure, .incompatibleWindows) }
                            else { XCTAssertEqual(error as? TranscriptionError, .approvalRequired) }
                        }
                        try data.write(to: missing)
                    }
                    do {
                        let result = try await worker.transcribe(folder: folder)
                        XCTAssertFalse(changedCuts)
                        XCTAssertEqual(result.map(\.text), split ? ["owner", "saved"] : ["saved"])
                    } catch {
                        XCTAssertTrue(changedCuts)
                        XCTAssertEqual(error as? MeetingFailure, .incompatibleWindows)
                        guard error as? MeetingFailure == .incompatibleWindows else { continue }
                    }
                    if !changedCuts {
                        let compatible = folder.appendingPathComponent("transcribe-v11-\(suffix)")
                        try FileManager.default.moveItem(at: old, to: compatible)
                        do {
                            let result = try await worker.transcribe(folder: folder)
                            XCTAssertEqual(result.map(\.text), split ? ["owner", "saved"] : ["saved"])
                        } catch { XCTFail("Lost compatible v11 words: \(error)") }
                        try FileManager.default.moveItem(at: compatible, to: old)
                        continue
                    }
                    worker.allowReplacingOldWindows = true
                    do {
                        _ = try await worker.transcribe(folder: folder)
                        XCTFail("Provider approval still required")
                    } catch { XCTAssertEqual(error as? TranscriptionError, .approvalRequired) }
                    worker.allowReplacingOldWindows = false
                    do {
                        _ = try await worker.transcribe(folder: folder)
                        XCTFail("Still waiting for the provider key")
                    } catch { XCTAssertEqual(error as? TranscriptionError, .approvalRequired) }
                    let changed = folder.appendingPathComponent("transcribe-v11-\(suffix)")
                    let file = changed.appendingPathComponent(split ? "far-0.json" : "0.json")
                    try JSONEncoder().encode([word("new", "s1", 6)]).write(to: file)
                    let result = try await worker.transcribe(folder: folder)
                    XCTAssertEqual(result.map(\.text), split ? ["owner", "new"] : ["new"])
                    try FileManager.default.removeItem(at: file)
                    do {
                        _ = try await worker.transcribe(folder: folder)
                        XCTFail("Completed replacement approval was reused")
                    } catch { XCTAssertEqual(error as? MeetingFailure, .incompatibleWindows) }
                }
                let engine = MeetingEngine(clients: .keyless, store: store, hasKey: { true })
                let warning = MeetingFailure.replacementWarning(CloudClients.keyless.active.provider)
                for queued in [true, false] {
                    meta.status = queued ? .failed("Offline") : .done
                    meta.waitsForService = queued ? .transcript : nil
                    meta.speakersUnsplit = true
                    try store.save(meta: meta)
                    let outcome = expectation(description: queued ? "Recovery" : "Split speakers again")
                    engine.onNotice = { text in XCTAssertEqual(text, warning); outcome.fulfill() }
                    engine.onNotesReady = { outcome.fulfill() }
                    if queued { engine.transcribeWaiting() } else { engine.retry(id: meta.id) }
                    let result = await XCTWaiter.fulfillment(of: [outcome], timeout: 15)
                    XCTAssertEqual(result, .completed)
                    let saved = try XCTUnwrap(store.list().first)
                    XCTAssertEqual(saved.status, changedCuts ? .failed(warning) : .done)
                    XCTAssertNil(saved.waitsForService)
                    if !changedCuts {
                        XCTAssertEqual(try store.loadTranscript(id: meta.id).map(\.text), split ? ["owner", "saved"] : ["saved"])
                    }
                }
            }
        }
    }

    func testRetryOfLocalMeetingWithMissingPackDoesNotAskCloudForAudio() async throws {
        _ = try track("mic.caf", duration: 12, loud: [1...9])
        _ = try track("system.caf", duration: 12, loud: [])
        var meta = MeetingMeta(id: MeetingID(), startedAt: Date())
        meta.tinyASR = TinyASRChoice(packName: "missing", language: "en", live: false, meetings: true)
        let saved = try JSONEncoder().encode(meta)
        var worker = MeetingTranscriber(client: CloudClients.keyless.gemini)
        worker.tinyASR = try JSONDecoder().decode(MeetingMeta.self, from: saved).tinyASR
        do {
            _ = try await worker.transcribe(folder: root)
            XCTFail("Missing model should block a local meeting")
        } catch { XCTAssertEqual(error as? TranscriptionError, TinyASR.unavailable) }
    }

    func testMixedRetriesIgnoreEarlierSpeakerLabelsButRoomRetriesReuseWords() async throws {
        _ = try track("system.caf", duration: 12, loud: [4...11])
        _ = try track("mic.caf", duration: 12, loud: [4...11])
        _ = try track("mic-aec.caf", duration: 12, loud: [4...11])
        let metaURL = root.appendingPathComponent("meta.json")
        var meta = MeetingMeta(id: MeetingID(), startedAt: Date())
        meta.source = .app(bundleID: "example.call", name: "Call")
        let clients: [any CloudSpeechClient] = [CloudClients.keyless.assemblyAI, CloudClients.keyless.gemini]
        try JSONEncoder().encode(meta).write(to: metaURL)
        var workers: [(MeetingTranscriber, URL)] = []
        for client in clients {
            let transcriber = MeetingTranscriber(client: client)
            for version in ["v8", "v9", "v10", "v11", "v12"] {
                let cache = root.appendingPathComponent("transcribe-\(version)-\(client.provider.rawValue)-\(Int(client.meetingWindowSpeech))")
                try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
                try JSONEncoder().encode([word(version, "s1", 6)]).write(to: cache.appendingPathComponent("0.json"))
            }
            let mixed = try await transcriber.transcribe(folder: root)
            XCTAssertEqual(mixed.map(\.text), ["v12"])
            let current = root.appendingPathComponent("transcribe-v12-\(client.provider.rawValue)-\(Int(client.meetingWindowSpeech))/0.json")
            workers.append((transcriber, current))
        }
        for (_, current) in workers { try FileManager.default.removeItem(at: current) }
        func expectKeyGate(_ worker: MeetingTranscriber, line: UInt = #line) async {
            do {
                _ = try await worker.transcribe(folder: root)
                XCTFail("Retry still requires provider approval", line: line)
            } catch {
                XCTAssertEqual(error as? TranscriptionError, .approvalRequired, line: line)
            }
        }
        // Leave AssemblyAI's opt-in live when Gemini first misses its cache.
        for (transcriber, _) in workers {
            do {
                _ = try await transcriber.transcribe(folder: root)
                XCTFail("An incompatible cache cannot repair a speaker split")
            } catch {
                XCTAssertFalse(MeetingFailure.waitsForService(error))
                XCTAssertEqual(error as? MeetingFailure, .incompatibleWindows)
            }
            var confirmed = transcriber
            confirmed.allowReplacingOldWindows = true
            await expectKeyGate(confirmed)
            await expectKeyGate(transcriber)
        }
        for (transcriber, current) in workers {
            // Neither opting in nor finishing on the other provider may
            // clear this provider's permission to resume a missing window.
            await expectKeyGate(transcriber)
            // Simulate a completed response and a later cache loss. The
            // previous opt-in must no longer authorize another upload.
            try JSONEncoder().encode([word("finished", "s1", 6)]).write(to: current)
            let finished = try await transcriber.transcribe(folder: root)
            XCTAssertEqual(finished.map(\.text), ["finished"])
            try FileManager.default.removeItem(at: current)
            do {
                _ = try await transcriber.transcribe(folder: root)
                XCTFail("Completed replacement approval was reused")
            } catch {
                XCTAssertEqual(error as? MeetingFailure, .incompatibleWindows)
            }
        }
        try FileManager.default.removeItem(at: metaURL)
        for client in clients {
            let room = try await MeetingTranscriber(client: client).transcribe(folder: root)
            XCTAssertEqual(room.map(\.text), [client.provider == .gemini ? "v9" : "v8"])
        }
    }

    @MainActor func testMixedReplacementRequiresManualRetryForTheNamedProvider() async throws {
        let store = MeetingStore(root: root)
        let engine = MeetingEngine(clients: .keyless, store: store, hasKey: { true })
        var meta = MeetingMeta(id: MeetingID(), startedAt: Date(), status: .done)
        meta.source = .app(bundleID: "example.call", name: "Call")
        meta.speakersUnsplit = true
        let folder = try store.create(meta: meta)
        for name in ["system.caf", "mic.caf", "mic-aec.caf"] {
            let audio = try track(name, duration: 12, loud: [4...11])
            try FileManager.default.moveItem(at: audio.url, to: folder.appendingPathComponent(name))
        }
        let client = CloudClients.keyless.active
        let old = folder.appendingPathComponent("transcribe-v11-\(client.provider.rawValue)-\(Int(client.meetingWindowSpeech))")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try JSONEncoder().encode([word("old", "s1", 6)]).write(to: old.appendingPathComponent("0.json"))
        let warning = MeetingFailure.replacementWarning(client.provider)
        let other = MeetingFailure.replacementWarning(client.provider == .gemini ? .assemblyAI : .gemini)
        for (status, queued) in [(MeetingStatus.done, false), (.failed("Offline"), true),
                                 (.failed(other), false), (.failed(warning), true), (.failed(warning), false)] {
            let manual = !queued && status == .failed(warning)
            meta.status = status
            meta.waitsForService = queued ? .transcript : nil
            try store.save(meta: meta)
            let notice = expectation(description: "Retry outcome")
            engine.onNotice = { text in
                if manual {
                    XCTAssertTrue(text.contains("add or approve"))
                    XCTAssertTrue(text.contains(client.provider.displayName))
                } else { XCTAssertEqual(text, warning) }
                notice.fulfill()
            }
            if meta.waitsForService != nil { engine.transcribeWaiting() }
            else { engine.retry(id: meta.id) }
            let result = await XCTWaiter.fulfillment(of: [notice], timeout: 15)
            XCTAssertEqual(result, .completed)
            let saved = try XCTUnwrap(store.list().first)
            if manual {
                let reason = MeetingFailure.reason(for: MeetingFailure.noKey, step: .transcript, provider: client.provider)
                XCTAssertEqual(saved.status, .failed(reason))
                XCTAssertEqual(saved.waitsForService, .transcript) // still keyless
            } else {
                XCTAssertEqual(saved.status, .failed(warning))
                XCTAssertNil(saved.waitsForService)
            }
        }
    }

    /// A 16 kHz track: a 300 Hz tone where `loud`, faint noise elsewhere.
    private func track(_ name: String, duration: Double, loud: [ClosedRange<Double>], amplitude: Double = 9_000) throws -> TrackAudio {
        let url = root.appendingPathComponent(name)
        try FarSideSpeakers.writeMix(duration: duration, samples: { range in
            let first = Int(range.lowerBound * TrackAudio.sampleRate), last = Int(range.upperBound * TrackAudio.sampleRate)
            return (first..<last).map { index in
                let time = Double(index) / TrackAudio.sampleRate
                guard loud.contains(where: { $0.contains(time) }) else { return Int16(index % 7 - 3) }
                return Int16(amplitude * sin(2 * .pi * 300 * time))
            }
        }, to: url)
        return try TrackAudio(url: url)
    }

    private func call(mic: [ClosedRange<Double>], system: [ClosedRange<Double>]) throws -> CallAudio {
        CallAudio(mic: try track("mic.caf", duration: 12, loud: mic), system: try track("system.caf", duration: 12, loud: system),
                  micIsEchoFree: true, detectedCall: true)
    }

    /// A room recording whose system track only hissed (nothing played on
    /// the Mac) is not a call; one whose far side talked 20 s is.
    func testASilentSystemTrackIsNoFarSide() throws {
        let mic = try track("mic.caf", duration: 40, loud: [0...30])
        let silent = CallAudio(mic: mic, system: try track("system.caf", duration: 40, loud: []))
        XCTAssertFalse(silent.isOnline)
        // One faint click (about -72 dBFS over -84 hiss) is still nothing played.
        // Echo-free, so the mic's level can't hide the hiss windows: only the threshold does.
        let click = CallAudio(mic: mic, system: try track("system.caf", duration: 40, loud: [5...5.2], amplitude: 12),
                              micIsEchoFree: true)
        XCTAssertFalse(click.isOnline)
        let talking = CallAudio(mic: mic, system: try track("system.caf", duration: 40, loud: [10...35]), micIsEchoFree: true)
        XCTAssertTrue(talking.isOnline)
    }

    /// A short call heard on headphones: the mic stays at its room tone while
    /// the far side talks 8 s, its loudness changing from word to word as
    /// speech does. All 8 s are the far side, so it is a call, not a room
    /// (F3); only its loudest third used to count, under a detected call's 5 s.
    func testAShortCallHeardOnHeadphonesIsACall() throws {
        let levels: [Double] = [9_000, 4_000, 2_000]
        let url = root.appendingPathComponent("system.caf")
        try FarSideSpeakers.writeMix(duration: 20, samples: { range in
            let first = Int(range.lowerBound * TrackAudio.sampleRate), last = Int(range.upperBound * TrackAudio.sampleRate)
            return (first..<last).map { index in
                let time = Double(index) / TrackAudio.sampleRate
                guard (2.0..<10.0).contains(time) else { return Int16(index % 7 - 3) }
                return Int16(levels[(index / 1_600) % levels.count] * sin(2 * .pi * 300 * time))
            }
        }, to: url)
        let call = CallAudio(mic: try track("mic.caf", duration: 20, loud: []), system: try TrackAudio(url: url), detectedCall: true)
        XCTAssertEqual(Double(call.sources(0...20).system), 80, accuracy: 2)
        XCTAssertTrue(call.isOnline)
    }

    /// Assign speakers plays a far-side speaker from the system track on a
    /// call even when the owner never spoke (a listen-only call), with or
    /// without the far side's echo in the mic, and everyone from the mic in
    /// a room.
    func testLinesPlayFromTheTrackTheyWereHeardOn() throws {
        let listening = [TranscriptSegment(speaker: "s1", text: "Welcome, everyone.", chunkIndex: 0, start: 5, end: 20),
                         TranscriptSegment(speaker: "s2", text: "Thanks, here are the numbers.", chunkIndex: 0, start: 20, end: 35)]
        let mic = root.appendingPathComponent("mic.caf"), system = root.appendingPathComponent("system.caf")
        func tracks() -> [String: URL] { PlaybackTracks(folder: root).tracks(for: listening, in: root) }

        // Headphones: the mic heard only the room; the voices are on the system track.
        _ = try track("mic.caf", duration: 40, loud: [])
        _ = try track("system.caf", duration: 40, loud: [5...35])
        XCTAssertEqual(tracks(), ["s1": system, "s2": system])

        // Speakers: the mic has the far side's echo.
        _ = try track("mic.caf", duration: 40, loud: [5...35], amplitude: 2_000)
        XCTAssertEqual(tracks(), ["s1": system, "s2": system])

        // The owner always plays from the mic.
        let owner = listening + [TranscriptSegment(speaker: MeetingSpeaker.you, text: "Thanks.", chunkIndex: 0, start: 36, end: 37)]
        XCTAssertEqual(PlaybackTracks(folder: root).tracks(for: owner, in: root)[MeetingSpeaker.you], mic)

        // A room: nothing played on the Mac.
        _ = try track("mic.caf", duration: 40, loud: [5...35])
        _ = try track("system.caf", duration: 40, loud: [])
        XCTAssertEqual(tracks(), ["s1": mic, "s2": mic])
    }

    /// A turn timed before the recording started (a negative start, as a
    /// clock skew or an imported transcript can give) counts from 0 and
    /// plays from the track it was heard on; it used to trap.
    func testATurnStartingBeforeTheRecordingPlaysFromItsTrack() throws {
        _ = try track("mic.caf", duration: 20, loud: [])
        _ = try track("system.caf", duration: 20, loud: [0...15])
        let early = [TranscriptSegment(speaker: "s1", text: "Can you hear me?", chunkIndex: 0, start: -0.8, end: 6)]
        XCTAssertEqual(PlaybackTracks(folder: root).tracks(for: early, in: root), ["s1": root.appendingPathComponent("system.caf")])
    }

    @MainActor
    func testCancelledPlaybackReadCannotReplaceTheCurrentMeeting() async throws {
        _ = try track("mic.caf", duration: 2, loud: [0...1])
        var playback: PlaybackTracks?
        await PlaybackTracks.load(folder: root) { playback = $0 }
        let previous = root.appendingPathComponent("previous")
        let late = Task { await PlaybackTracks.load(folder: previous) { playback = $0 } }
        late.cancel()
        await late.value

        let turn = TranscriptSegment(speaker: "s1", text: "Hello", chunkIndex: 0, start: 0, end: 1)
        XCTAssertEqual(playback?.tracks(for: [turn], in: root)["s1"], root.appendingPathComponent("mic.caf"))
    }

    func testShortTurnInsideOneWindowPlaysFromTheSystemTrack() throws {
        _ = try call(mic: [], system: [1...1.09])
        let turns = [TranscriptSegment(speaker: "brief", text: "Hi", chunkIndex: 0, start: 1.02, end: 1.08),
                     TranscriptSegment(speaker: "before", text: "Hey", chunkIndex: 0, start: 0.91, end: 1),
                     TranscriptSegment(speaker: "empty", text: "", chunkIndex: 0, start: 1.05, end: 1.05)]
        let mic = root.appendingPathComponent("mic.caf")
        XCTAssertEqual(PlaybackTracks(folder: root).tracks(for: turns, in: root),
                       ["brief": root.appendingPathComponent("system.caf"), "before": mic, "empty": mic])
    }

    /// Assign speakers reads the tracks once and works out each speaker's
    /// track from the transcript shown now: a redo that renumbers the
    /// speakers gets tracks for the new ids, and tracks read from another
    /// meeting give none, rather than that meeting's files.
    func testTracksFollowTheTranscriptAndMeetingShownNow() throws {
        let mic = root.appendingPathComponent("mic.caf"), system = root.appendingPathComponent("system.caf")
        _ = try track("mic.caf", duration: 40, loud: [20...35])
        _ = try track("system.caf", duration: 40, loud: [5...20])
        let playback = PlaybackTracks(folder: root)
        let first = [TranscriptSegment(speaker: "s1", text: "Welcome.", chunkIndex: 0, start: 5, end: 20)]
        XCTAssertEqual(playback.tracks(for: first, in: root), ["s1": system])

        // The redo: the far-side voice is s2 now, and someone in the room spoke as s1.
        let redone = [TranscriptSegment(speaker: "s2", text: "Welcome.", chunkIndex: 0, start: 5, end: 20),
                      TranscriptSegment(speaker: "s1", text: "Thanks.", chunkIndex: 0, start: 21, end: 35)]
        XCTAssertEqual(playback.tracks(for: redone, in: root), ["s2": system, "s1": mic])

        let other = root.appendingPathComponent("other-meeting")
        XCTAssertEqual(playback.tracks(for: redone, in: other), [:])
    }

    private func word(_ text: String, _ speaker: String, _ at: Double) -> TimedWord {
        TimedWord(text: text, speaker: speaker, start: at, end: at + 0.5)
    }

    func testANewFarSideVoiceIsNotFoldedIntoTheOnlyKnownOneWhenTheCallShowedTwoOtherPeople() throws {
        let audio = try call(mic: [], system: [0...10])
        var request = AssembledAudio()
        try request.appendBody([0...10]) { range in [Int16](repeating: 0, count: Int((range.upperBound - range.lowerBound) * TrackAudio.sampleRate)) }
        let raw = (1...8).map { DiarizedWord(text: "word\($0)", speaker: "B", start: Double($0), end: Double($0) + 0.5) }
        let known = [TimedWord(text: "earlier", speaker: "s1", start: 0.2, end: 0.6)]

        let alone = MeetingTranscriber.place(raw, audio: request, call: audio, known: known, mapping: [:], remote: 1)
        let twoOthers = MeetingTranscriber.place(raw, audio: request, call: audio, known: known, mapping: [:], remote: 2)

        XCTAssertEqual(Set(alone.map(\.speaker)), ["s1"])
        XCTAssertEqual(Set(twoOthers.map(\.speaker)), ["s2"])
    }

    /// The owner's voice leaking into the far track comes back as a far-side
    /// speaker repeating the owner; that run goes. A far-side "yeah, okay"
    /// over the owner and a far-side sentence of its own stay, even when one
    /// of its words is also the owner's, and so does a reply the same far
    /// voice starts right after the leak.
    func testTheOwnersVoiceOnTheFarTrackIsDropped() {
        let you = MeetingSpeaker.you
        let owner = ["hello", "everybody", "I'm", "Sarah", "the", "project", "manager"].enumerated()
            .map { word($0.element, you, 10 + Double($0.offset) * 0.6) }
        // The leak, slightly late and one word misheard ("Sara").
        let leak = ["Hello", "everybody.", "I'm", "Sara,", "the", "project", "manager."].enumerated()
            .map { word($0.element, "spk:2", 10.2 + Double($0.offset) * 0.6) }
        let backchannel = [word("Yeah,", "spk:1", 11.0), word("okay.", "spk:1", 11.4)]
        let own = ["the", "budget", "is", "twelve", "euros"].enumerated()
            .map { word($0.element, "spk:1", 20 + Double($0.offset) * 0.6) }
        // Under the leak's label, less than a second after it.
        let reply = ["I'll", "send", "the", "deck", "Friday."].enumerated()
            .map { word($0.element, "spk:2", 14.5 + Double($0.offset) * 0.6) }
        let kept = MeetingTranscriber.droppingOwnerEcho(leak + reply + backchannel + own, owner: owner)
        XCTAssertEqual(kept.map(\.text), ["Yeah,", "okay.", "I'll", "send", "the", "deck", "Friday.",
                                          "the", "budget", "is", "twelve", "euros"])

        // Crosstalk: two of the owner's words land on the same words of a far
        // sentence. Two stray matches are not an echo; the sentence stays whole.
        let crosstalk = [word("the", you, 31.2), word("to", you, 32.4)]
        let sentence = ["we", "should", "not", "cut", "the", "budget", "to", "zero"].enumerated()
            .map { word($0.element, "spk:1", 29 + Double($0.offset) * 0.6) }
        XCTAssertEqual(MeetingTranscriber.droppingOwnerEcho(sentence, owner: crosstalk).map(\.text),
                       sentence.map(\.text))
    }

    func testWordsGoToTheTrackTheyWereHeardOn() throws {
        let audio = try call(mic: [0...4], system: [4.2...11])
        let words = [word("hello", "s1", 1), word("me", "you", 2), word("yes", "you", 6), word("budget", "s2", 8)]

        let out = MeetingTranscriber.byTrack(words, audio: audio).map(\.speaker)

        // "hello" was only on the mic; "yes" only on the far side, nearest "budget".
        XCTAssertEqual(out, ["you", "you", "s2", "s2"])
    }

    func testAWordMovedToTheOwnerLendsNoIdToFarSideWords() throws {
        let audio = try call(mic: [0...1], system: [1.2...11])
        let words = [word("ok", "s1", 0.2), word("so", "you", 2), word("then", "s2", 8)]

        XCTAssertEqual(MeetingTranscriber.byTrack(words, audio: audio).map(\.speaker), ["you", "s2", "s2"])
    }

    func testFarSideWordsWithNoFarSpeakerNearbyStayOnePerson() throws {
        let audio = try call(mic: [0...1], system: [5...11])
        let words = [word("hi", "you", 0.2), word("so", "you", 6), word("the", "you", 7), word("plan", "you", 8)]

        XCTAssertEqual(MeetingTranscriber.byTrack(words, audio: audio).map(\.speaker), ["you", "s1", "s1", "s1"])
    }

    func testTheFarSideIsSplitByTheVoicesOnTheSystemTrack() {
        let words = [word("hi", "you", 0.2), word("we", "s1", 1), word("shipped", "s1", 2), word("then", "s1", 6), word("Hafeez", "s1", 7)]
        let segments = [LocalMeetingResult.Segment(speaker: 0, start: 0.5, end: 3), LocalMeetingResult.Segment(speaker: 1, start: 5, end: 8)]

        XCTAssertEqual(MeetingTranscriber.split(words, segments: segments).map(\.speaker), ["you", "s1", "s1", "s2", "s2"])
    }

    func testALongTurnBreaksAtASentenceEndIntoParagraphs() {
        let words = (0..<30).map { index in
            TimedWord(text: index % 10 == 9 ? "end." : "word", speaker: "s1", start: Double(index), end: Double(index) + 0.8)
        }
        let turns = SpeakerLinker.overlappingTurns(words, paragraph: 15)
        XCTAssertEqual(turns.map(\.start), [0, 20])
        XCTAssertEqual(SpeakerLinker.overlappingTurns(words).count, 1)
    }

    func testAVoiceHeardUnderOnePercentOfTheMeetingGivesItsWordsToTheNearestOtherVoice() {
        // 1000 s meeting: "far a" talks at the start, "far b" at the end;
        // "far c" says "yeah" near b for 0.5 s, "far d" talks 12 s and stays.
        var words = (0..<200).map { TimedWord(text: "a", speaker: "far a", start: Double($0), end: Double($0) + 0.9) }
        words += (0..<200).map { TimedWord(text: "b", speaker: "far b", start: 800 + Double($0), end: 800.9 + Double($0)) }
        words += [TimedWord(text: "yeah", speaker: "far c", start: 850.2, end: 850.7)]
        words += (0..<15).map { TimedWord(text: "d", speaker: "far d", start: 400 + Double($0), end: 400.8 + Double($0)) }
        words += [TimedWord(text: "me", speaker: MeetingSpeaker.you, start: 851, end: 851.1)]
        let out = MeetingTranscriber.foldingStrayVoices(words)
        XCTAssertEqual(out.count, words.count)
        XCTAssertEqual(out.first { $0.text == "yeah" }?.speaker, "far b")
        XCTAssertEqual(Set(out.map(\.speaker)), ["far a", "far b", "far d", MeetingSpeaker.you])

        // An hour-long call: 30 s of speech is under 1% but a participant.
        var hour = (0..<3600).map { TimedWord(text: "a", speaker: "far a", start: Double($0), end: Double($0) + 0.9) }
        hour += (0..<30).map { TimedWord(text: "e", speaker: "far e", start: 1800 + Double($0), end: 1801 + Double($0)) }
        XCTAssertTrue(MeetingTranscriber.foldingStrayVoices(hour).contains { $0.speaker == "far e" })
    }

    /// Core ML's failed prediction is tried again, the last time on the CPU;
    /// any other error is not. A model that still fails marks the meeting and
    /// keeps AssemblyAI's voices.
    func testAFailedSpeakerModelPredictionIsRetriedThenMarked() async throws {
        let audio = try call(mic: [0...0.5], system: [0.5...8])
        let words = [word("hi", "you", 0.2), word("we", "s1", 1), word("shipped", "s1", 2), word("then", "s1", 6), word("Hafeez", "s1", 7)]
        let segments = [LocalMeetingResult.Segment(speaker: 0, start: 0.5, end: 3), LocalMeetingResult.Segment(speaker: 1, start: 5, end: 8)]
        let prediction = NSError(domain: "com.apple.CoreML", code: 0, userInfo: [
            NSLocalizedDescriptionKey: "Unable to compute the asynchronous prediction using ML Program."])
        final class Calls: @unchecked Sendable { var cpuOnly: [Bool] = [] }

        func transcriber(failures: Int, error: Error, calls: Calls) -> MeetingTranscriber {
            MeetingTranscriber(client: AssemblyAIClient(apiKey: { "test" }), diarizeFarSide: { _ in
                try await FarSideSpeakers.retrying(delays: [0, 0], sleep: { _ in }) { cpuOnly in
                    calls.cpuOnly.append(cpuOnly)
                    if calls.cpuOnly.count <= failures { throw error }
                    return LocalMeetingResult(words: [], segments: segments)
                }
            })
        }

        let recovered = Calls()
        let split = try await transcriber(failures: 2, error: prediction, calls: recovered).splitFarSide(words, audio: audio, folder: root)
        XCTAssertEqual(recovered.cpuOnly, [false, false, true])
        XCTAssertEqual(split.map(\.speaker), ["you", "s1", "s1", "s2", "s2"])
        XCTAssertFalse(MeetingTranscriber.farSideFailed(folder: root))

        try FileManager.default.removeItem(at: root.appendingPathComponent(MeetingTranscriber.farSpeakersCacheName))
        let failing = Calls()
        let kept = try await transcriber(failures: 3, error: prediction, calls: failing).splitFarSide(words, audio: audio, folder: root)
        XCTAssertEqual(failing.cpuOnly.count, 3)
        XCTAssertEqual(kept.map(\.speaker), words.map(\.speaker))
        XCTAssertTrue(MeetingTranscriber.farSideFailed(folder: root))

        #if os(macOS)
        // On the Mac the helper reports the failure as text, whatever wraps Core ML's error.
        XCTAssertTrue(FarSideSpeakers.failedPrediction(LocalMeetingHelper.Failure.helper("processingFailed(\"segmentation\")")))
        XCTAssertFalse(FarSideSpeakers.failedPrediction(LocalMeetingHelper.Failure.timedOut))
        #endif
        let other = Calls()
        _ = try await transcriber(failures: 1, error: CocoaError(.fileReadCorruptFile), calls: other).splitFarSide(words, audio: audio, folder: root)
        XCTAssertEqual(other.cpuOnly, [false])
        XCTAssertTrue(MeetingTranscriber.farSideFailed(folder: root))
    }
}
