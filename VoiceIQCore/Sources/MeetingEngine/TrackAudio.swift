import AVFoundation
import Accelerate
import Foundation

/// One recorded track (mic or system) of a meeting, read for transcription.
///
/// Only the stretches with sound are sent, so a 30-minute call where the far
/// side talks for 8 minutes costs 8 minutes of audio tokens. MEASURED
/// 2026-09-27 on a 30.6-minute Meet call: the system track was louder than its
/// room tone in 27% of 100 ms windows and the mic in 10%.
public struct TrackAudio: Sendable {
    public static let sampleRate = 16_000.0
    static let window = 1_600 // 100 ms

    public let url: URL
    public let frames: Int64
    /// dBFS per 100 ms window.
    public let levels: [Double]
    /// The quietest tenth of the track: its room tone.
    public let floor: Double
    fileprivate let broadbandFloor: Double
    /// The level of loud speech: the 90th percentile of windows above room tone.
    public let speechLevel: Double
    let quietSpeech: [Bool]
    fileprivate let quietForAttribution: [Bool]
    fileprivate let voiceStrength: [Double]
    let hasQuietSpeech: Bool

    public init(url: URL) throws {
        try self.init(url: url, detectQuietSpeech: true)
    }

    init(url: URL, detectQuietSpeech: Bool) throws {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        self.url = url
        self.frames = file.length
        var levels: [Double] = []
        var noisePowers: [Double] = []
        let size = 1_024
        let transform = detectQuietSpeech ? vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(size), .FORWARD) : nil
        defer { if let transform { vDSP_DFT_DestroySetup(transform) } }
        let taper = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        let scale = Double(vDSP.sumOfSquares(taper)) * 32_768 * 32_768 * log(2.0)
        let zeros = [Float](repeating: 0, count: size)
        var input = zeros, real = zeros, imaginary = zeros
        var bins = [Float](repeating: 0, count: size / 2 - 1)
        var pitch: [(strength: Double, hum: Int)] = []
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(Self.window * 40))!
        var carry: [Int16] = []
        while file.framePosition < file.length {
            // A cancelled waveform read stops here instead of reading the rest of a long track.
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let channel = buffer.int16ChannelData?[0] else { break }
            carry.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            var start = 0
            while carry.count - start >= Self.window {
                let samples = carry[start..<(start + Self.window)]
                let level = Self.dBFS(samples)
                levels.append(level)
                if let transform, level > -120 {
                    // A few strong harmonics must neither supply nor hide the
                    // noise bed. For white noise, median bin power is ln(2)
                    // times mean power. Omit DC, Nyquist and the mirrored half.
                    let center = start + (Self.window - size) / 2
                    for i in input.indices { input[i] = Float(samples[center + i]) * taper[i] }
                    vDSP_DFT_Execute(transform, input, zeros, &real, &imaginary)
                    for i in 1..<(size / 2) {
                        bins[i - 1] = real[i] * real[i] + imaginary[i] * imaginary[i]
                    }
                    bins.sort()
                    noisePowers.append(Double(bins[bins.count / 2]) / scale)
                }
                pitch.append(detectQuietSpeech && level > -42 ? Self.pitchEvidence(samples) : (0, 0))
                start += Self.window
            }
            carry.removeFirst(start)
        }
        self.levels = levels
        // Ignore digital mutes and tolerate brief dips.
        noisePowers.sort()
        let noisePower = noisePowers.isEmpty ? 0 : noisePowers[noisePowers.count / 20]
        broadbandFloor = 10 * log10(max(1e-12, noisePower))
        let sorted = levels.sorted()
        let floor = sorted.isEmpty ? -120 : sorted[sorted.count / 10]
        let active = sorted.filter { $0 > floor + 10 }
        self.floor = floor
        self.speechLevel = active.isEmpty ? floor : active[active.count * 9 / 10]
        // A strong tonal fan reached 0.81 near the floor. Require clearer
        // repetition there, but allow noisier vowels rising 3 dB above it.
        let contrast = !sorted.isEmpty && sorted[sorted.count * 9 / 10] - floor >= 6
        // After a long pause, a pitched word can clear the room floor but
        // still be too quiet for the call detector's speech-relative gate.
        let attributionLimit = max(floor + 10, speechLevel - 15)
        var strength = pitch.map { contrast ? $0.strength : 0 }
        // A vowel can briefly have the same pitch as mains hum. Only veto
        // the quiet exception after half a second dominated by the same tone.
        var start = 0
        while start < pitch.count {
            let hum = pitch[start].hum
            var end = start + 1
            while end < pitch.count && pitch[end].hum == hum { end += 1 }
            if hum != 0 && end - start >= 5 {
                for i in start..<end { strength[i] = 0 }
            }
            start = end
        }
        voiceStrength = strength
        let voiced = levels.indices.map { i in
            levels[i] <= attributionLimit && strength[i] > (levels[i] > floor + 3 ? 0.65 : 0.85)
        }
        quietForAttribution = voiced
        quietSpeech = levels.indices.map { voiced[$0] && levels[$0] <= floor + 10 }
        hasQuietSpeech = quietSpeech.contains(true)
    }

    public var duration: Double { Double(frames) / Self.sampleRate }

    /// Look for a repeating waveform in the middle of a 100 ms window.
    /// At 4 kHz, 10...50 samples span voice pitches of 400...80 Hz. Require
    /// a dip before the peak so slow rumble isn't mistaken for a repetition.
    private static func pitchEvidence(_ samples: ArraySlice<Int16>) -> (strength: Double, hum: Int) {
        var signal = stride(from: samples.startIndex, to: samples.endIndex, by: 4).map { i in
            Double(samples[i]) + Double(samples[i + 1]) + Double(samples[i + 2]) + Double(samples[i + 3])
        }
        let mean = signal.reduce(0, +) / Double(signal.count)
        for i in signal.indices { signal[i] -= mean }
        // Use all 100 ms for Goertzel power to separate 116 Hz from 120 Hz.
        // Mains hum fits exactly ten or twelve cycles, independent of phase.
        let energy = signal.reduce(0.0) { $0 + $1 * $1 }
        guard energy > 0 else { return (0, 0) }
        func fraction(at hz: Int) -> Double {
            let coefficient = 2 * cos(2 * .pi * Double(hz) / 4_000)
            var p = 0.0, q = 0.0
            for sample in signal { (p, q) = (sample + coefficient * p - q, p) }
            let power = p * p + q * q - coefficient * p * q
            return 2 * power / (Double(signal.count) * energy)
        }
        // A low voice can sustain the same fundamental but carry strong overtones.
        var hum = 0
        for hz in [100, 120] where fraction(at: hz) > 0.7 {
            if fraction(at: 2 * hz) + fraction(at: 3 * hz) < 0.05 { hum = hz }
        }
        // Keep pitch evidence local to the same middle 50 ms as before.
        let middleMean = signal[100..<300].reduce(0, +) / 200
        for i in 100..<300 { signal[i] -= middleMean }
        var dipped = false
        var peak = 0.0
        for lag in 5...50 {
            var product = 0.0, energy = 0.0
            for i in 100..<250 {
                let a = signal[i], b = signal[i + lag]
                product += 2 * a * b
                energy += a * a + b * b
            }
            if product < -0.15 * energy { dipped = true }
            if dipped && lag >= 10 && energy > 0 {
                peak = max(peak, product / energy)
                if peak > 0.85 { break }
            }
        }
        return (peak, hum)
    }

    func hasSound(at index: Int, margin: Double = 10) -> Bool {
        levels[index] > max(floor + margin, -70) || quietSpeech[index]
    }

    /// Stretches with sound, padded and merged across short pauses, split so
    /// none is longer than `maxLength`. Seconds from the start of the track.
    public func activeRegions(margin: Double = 10, pad: Double = 0.4, bridge: Double = 1.0,
                              maxLength: Double = 60) -> [ClosedRange<Double>] {
        var regions: [ClosedRange<Double>] = []
        for index in levels.indices where hasSound(at: index, margin: margin) {
            let start = max(0, Double(index) / 10 - pad), end = min(duration, Double(index + 1) / 10 + pad)
            if let last = regions.last, start <= last.upperBound + bridge {
                regions[regions.count - 1] = last.lowerBound...max(last.upperBound, end)
            } else {
                regions.append(start...end)
            }
        }
        return regions.flatMap { region -> [ClosedRange<Double>] in
            stride(from: region.lowerBound, to: region.upperBound, by: maxLength).map {
                $0...min(region.upperBound, $0 + maxLength)
            }
        }
    }

    /// Brings speech up to about -20 dBFS. MEASURED 2026-09-27: a Meet call's
    /// system track peaked near -60 dBFS for most speech, and the transcriber
    /// returned 9 words for a five-minute stretch that had a conversation in it.
    public var gain: Double {
        speechLevel > floor ? min(pow(10, (-20 - speechLevel) / 20), 40) : 1
    }

    public func samples(_ range: ClosedRange<Double>) throws -> [Int16] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        let start = AVAudioFramePosition(max(0, range.lowerBound) * Self.sampleRate)
        let end = min(file.length, AVAudioFramePosition(range.upperBound * Self.sampleRate))
        guard end > start else { return [] }
        file.framePosition = start
        let count = AVAudioFrameCount(end - start)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count)!
        try file.read(into: buffer, frameCount: count)
        guard let channel = buffer.int16ChannelData?[0] else { return [] }
        let gain = self.gain
        return UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)).map {
            Int16(clamping: Int((Double($0) * gain).rounded()))
        }
    }

    static func dBFS(_ samples: ArraySlice<Int16>) -> Double {
        var sum = 0.0
        for sample in samples { let value = Double(sample) / 32_768; sum += value * value }
        return 20 * log10(max((sum / Double(max(1, samples.count))).squareRoot(), 1e-6))
    }
}

/// Both tracks of a call as one timeline.
///
/// The mix is not an average: each track is brought to speech level first.
/// When the mic still carries the far side's echo, it is ducked while the far
/// side talks so the echo does not double it; that also ducks the owner
/// talking over the far side. A mic that went through `EchoCanceller` is
/// mixed at full level instead. MEASURED 2026-09-27 on the first four
/// minutes of a Meet call: the averaged mix gave 110 words under one label;
/// the levelled, ducked mix gave 155 words under two labels.
public struct CallAudio: Sendable {
    public let mic: TrackAudio
    public let system: TrackAudio
    /// The far side's speech per 100 ms window.
    let systemSpeech: [Bool]
    /// Windows where the mic is turned down: the far side's speech, held 300
    /// ms after it stops for the echo tail. Empty when the mic is echo-free.
    let duck: [Bool]
    let micSpeech: [Bool]
    /// Attribution includes quiet speech without changing call detection.
    private let attributedSystem: [Bool]
    /// The mic carries no echo worth ducking; speech on it is the owner's
    /// even while the far side talks.
    public let micIsEchoFree: Bool
    /// The recording started on a call `CallDetector` found (`MeetingMeta.source`).
    public let detectedCall: Bool

    /// A window belongs to the far side when the system track is near its own
    /// speech level and, relative to each track's speech level, louder than
    /// the mic. MEASURED 2026-09-27 on a Meet call: the system track's room
    /// tone was -87 dBFS and its speech -32, so "above room tone" also caught
    /// keyboard clicks and hiss, and the owner's id counted 758 far-side
    /// windows to 229 mic-only ones. With this test it counted 119 to 422.
    public init(mic: TrackAudio, system: TrackAudio, micIsEchoFree: Bool = false, detectedCall: Bool = false) {
        self.mic = mic; self.system = system; self.micIsEchoFree = micIsEchoFree; self.detectedCall = detectedCall
        let micSpeech = mic.speechLevel, systemSpeech = system.speechLevel
        let count = max(mic.levels.count, system.levels.count)
        // Keep the stricter room-tone test for call detection:
        // its room tone, digital silence, or one stray click above it is no
        // far side (nothing played on the Mac), however quiet its "speech".
        let systemThreshold = max(systemSpeech - 15, system.floor + 10, -70)
        let micThreshold = mic.floor + 10
        let far = (0..<count).map { index -> Bool in
            guard index < system.levels.count else { return false }
            let level = system.levels[index]
            let micLevel = index < mic.levels.count ? mic.levels[index] : -120
            // An echo-free mic's level says nothing about the far side, and
            // nor does a mic at its room tone (headphones): comparing room
            // tone with its own "speech level" kept only the far side's
            // loudest windows, so a short call heard on headphones read as a
            // room (0.13.0 release check: 3.0 s of 25.5 s of far-side sound).
            return level > systemThreshold
                && (micIsEchoFree || micLevel <= micThreshold || level - systemSpeech >= micLevel - micSpeech)
        }
        func withEchoTail(_ active: [Bool]) -> [Bool] {
            var held = [Bool](repeating: false, count: count)
            for index in active.indices where active[index] {
                for next in max(0, index - 1)..<min(count, index + 4) { held[next] = true }
            }
            return held
        }
        self.systemSpeech = far
        self.duck = micIsEchoFree ? [] : withEchoTail(far)
        // Use the same system evidence on either side of the loudness
        // cutoff. Only labels change, not call detection or ducking.
        func remoteEvidence(_ i: Int) -> Bool {
            i < system.levels.count && (system.levels[i] > systemThreshold || system.quietForAttribution[i])
        }
        let noise = mic.broadbandFloor
        // A digital mute can put the bottom decile below the actual room
        // noise. Keep pitched words even when they are close to that noise.
        let nearThreshold = max(micThreshold, noise + 3)
        let near = mic.levels.indices.map { i in
            if mic.levels[i] > nearThreshold { return true }
            // A weak pitch under a remote word may itself be echo. Without
            // competing playback, keep that same evidence for the owner.
            let competing = !micIsEchoFree && remoteEvidence(i)
            let floor = competing ? max(mic.floor, noise) : mic.floor
            return mic.voiceStrength[i] > (mic.levels[i] > floor + 3 ? 0.65 : 0.85)
        }
        self.micSpeech = near
        // With no active mic windows, speechLevel is just the floor.
        let noisyPickup = !micIsEchoFree && micSpeech > mic.floor && noise > -70 && mic.levels.indices.contains {
            far[$0] && mic.levels[$0] >= micSpeech - 2
        }
        var ownerOffset: Double?
        // The far side's echo can supply the entire loud end of the mic.
        // Estimate owner level only outside system sound and its echo tail.
        if !micIsEchoFree, systemSpeech > system.floor, system.quietForAttribution.contains(true) {
            let ownerThreshold = max(micSpeech - 15, micThreshold, noise + 10, -70)
            let excluded = withEchoTail(system.levels.indices.map { system.hasSound(at: $0) })
            let owner = mic.levels.indices.compactMap { i -> Double? in
                guard !excluded[i], mic.levels[i] > ownerThreshold else { return nil }
                // Unvoiced playback can still echo, but quieter room tone
                // can't explain a louder mic window. Allow the same echo lag.
                let nearby = (i - 3..<i + 2).clamped(to: system.levels.indices)
                guard !nearby.contains(where: { system.levels[$0] >= mic.levels[i] }) else { return nil }
                return mic.levels[i]
            }.sorted()
            // A softer owner passage must not boost echo above its source.
            if owner.count >= 5 {
                ownerOffset = systemSpeech - max(micSpeech, owner[owner.count * 9 / 10])
            }
        }
        var attributed = far
        for i in system.levels.indices where !far[i] && remoteEvidence(i) {
            guard !micIsEchoFree, i < near.count, near[i] else {
                attributed[i] = true
                continue
            }
            // Above the cutoff the strict comparison may already have
            // rejected a true remote word because of noise on its echo.
            // Reconsider it only with loud pickup during far-side speech.
            let quiet = system.quietForAttribution[i]
            guard quiet || noisyPickup else { continue }
            // A pause elsewhere says nothing about the noise fraction of
            // this word. Cap the estimate at half power before taking logs.
            var lift = 0.0
            if noisyPickup {
                // Allow for the signal/noise cross-term (three standard
                // deviations for uncorrelated noise in 100 ms).
                let fraction = min(0.5, pow(10, (noise - mic.levels[i]) / 10))
                let uncertainty = 6 * sqrt(fraction / Double(TrackAudio.window))
                lift = -10 * log10(1 - fraction - uncertainty)
            }
            if quiet, let offset = ownerOffset {
                // Only independent owner speech justifies a fixed margin.
                let correction = min(max(0, offset - 1), offset - lift)
                attributed[i] = system.levels[i] >= mic.levels[i] + correction
            } else if noisyPickup {
                // Even on listen-only calls, the loud echo gives a relative
                // reference. Noise must explain the entire remaining lead.
                attributed[i] = system.levels[i] - systemSpeech + lift >= mic.levels[i] - micSpeech
            } else {
                attributed[i] = system.levels[i] >= mic.levels[i]
            }
        }
        attributedSystem = attributed
    }

    /// How far the mic sits above its own room tone while only the far side
    /// talks, in dB: the echo left in it. MEASURED 2026-09-27 on a Meet call
    /// through laptop speakers: 23.5 dB before `EchoCanceller`, 0.5 dB after;
    /// on a synthetic call 15.5 and 0.7.
    public var residualEcho: Double {
        let levels = systemSpeech.indices.filter { systemSpeech[$0] && $0 < mic.levels.count }.map { mic.levels[$0] }.sorted()
        guard !levels.isEmpty else { return 0 }
        return levels[levels.count / 2] - mic.floor
    }

    public var duration: Double { max(mic.duration, system.duration) }
    /// The far side talked: this is a call, and the mic is the note owner.
    /// A recording of a detected call needs only a few seconds of the far
    /// side. MEASURED 2026-10-27: a 2.5-minute Meet call in Safari had 15.9 s,
    /// so the owner was never told apart and got a participant's name.
    public var isOnline: Bool { Double(systemSpeech.filter { $0 }.count) / 10 >= (detectedCall ? 5 : 20) }

    /// Speech on either track, padded and merged across short pauses.
    public func activeRegions(maxLength: Double = 60) -> [ClosedRange<Double>] {
        let merged = (mic.activeRegions(maxLength: .infinity) + system.activeRegions(maxLength: .infinity))
            .sorted { $0.lowerBound < $1.lowerBound }
            .reduce(into: [ClosedRange<Double>]()) { out, region in
                if let last = out.last, region.lowerBound <= last.upperBound + 1 {
                    out[out.count - 1] = last.lowerBound...max(last.upperBound, region.upperBound)
                } else { out.append(region) }
            }
        return merged.flatMap { region in
            stride(from: region.lowerBound, to: region.upperBound, by: maxLength).map { $0...min(region.upperBound, $0 + maxLength) }
        }
    }

    public func samples(_ range: ClosedRange<Double>) throws -> [Int16] {
        let near = try mic.samples(range), far = try system.samples(range)
        let first = Int(range.lowerBound * TrackAudio.sampleRate)
        return (0..<max(near.count, far.count)).map { index in
            let window = (first + index) / TrackAudio.window
            let gain = window < duck.count && duck[window] ? 0.2 : 1.0
            let value = Double(index < far.count ? far[index] : 0) + gain * Double(index < near.count ? near[index] : 0)
            return Int16(clamping: Int(value.rounded()))
        }
    }

    /// Which track a stretch of speech came from, in 100 ms windows. With an
    /// echo-free mic, a window where both talk counts for both; otherwise mic
    /// speech under the far side may be echo and counts for the far side.
    public func sources(_ range: ClosedRange<Double>) -> (mic: Int, system: Int) {
        let first = max(0, Int(range.lowerBound * 10)), last = Int(range.upperBound * 10)
        guard first <= last else { return (0, 0) }
        var result = (mic: 0, system: 0)
        for index in first...last {
            let near = index < micSpeech.count && micSpeech[index]
            let far = index < attributedSystem.count && attributedSystem[index]
            if far { result.system += 1 }
            if near && (!far || micIsEchoFree) { result.mic += 1 }
        }
        return result
    }
}

/// Audio assembled for one request: reference clips of speakers already known,
/// then the stretches of this window, with the map back to meeting time.
public struct AssembledAudio: Sendable {
    public var samples: [Int16] = []
    /// Where each known speaker's reference clips sit in `samples`, in seconds.
    public var anchors: [String: ClosedRange<Double>] = [:]
    /// Where the window's own audio starts in `samples`.
    public var bodyStart: Double = 0
    /// (seconds into `samples`, seconds into the meeting, length).
    var pieces: [(at: Double, track: Double, length: Double)] = []

    static let gap = 0.3
    static let anchorGap = 1.0

    public var duration: Double { Double(samples.count) / TrackAudio.sampleRate }

    mutating func appendSilence(_ seconds: Double) {
        samples.append(contentsOf: repeatElement(0, count: Int(seconds * TrackAudio.sampleRate)))
    }

    mutating func appendAnchor(id: String, clips: [ClosedRange<Double>], source: (ClosedRange<Double>) throws -> [Int16]) throws {
        let start = duration
        for clip in clips { samples.append(contentsOf: try source(clip)); appendSilence(Self.gap) }
        anchors[id] = start...duration
        appendSilence(Self.anchorGap)
    }

    mutating func appendBody(_ regions: [ClosedRange<Double>], source: (ClosedRange<Double>) throws -> [Int16]) throws {
        bodyStart = duration
        for region in regions {
            let at = duration
            let piece = try source(region)
            samples.append(contentsOf: piece)
            pieces.append((at, region.lowerBound, Double(piece.count) / TrackAudio.sampleRate))
            appendSilence(Self.gap)
        }
    }

    /// Meeting time for a span inside the body, kept inside the one stretch
    /// it overlaps most: a segment the model stamps across the silence
    /// between two stretches would otherwise swallow everything between them,
    /// and one stamped slightly early would land in the stretch before.
    public func trackSpan(_ start: Double, _ end: Double) -> ClosedRange<Double>? {
        guard start >= bodyStart - 0.2, start <= duration + 1, !pieces.isEmpty else { return nil }
        let finish = max(start, end)
        let piece = pieces.max { a, b in
            func overlap(_ p: (at: Double, track: Double, length: Double)) -> Double {
                min(finish, p.at + p.length) - max(start, p.at) - (start == finish ? abs(start - p.at) : 0)
            }
            return overlap(a) < overlap(b)
        }!
        let begin = piece.track + min(max(0, start - piece.at), piece.length)
        return begin...max(begin, piece.track + min(max(0, finish - piece.at), piece.length))
    }
}
