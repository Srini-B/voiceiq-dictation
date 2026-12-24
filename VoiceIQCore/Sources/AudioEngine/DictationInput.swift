import AVFoundation

/// One per capture graph, used only on the write queue.
final class DictationInput {
    private let converter: AVAudioConverter
    private let mixer: MicDownmix

    init?(from input: AVAudioFormat, to target: AVAudioFormat) {
        guard let mixer = MicDownmix(input),
              let converter = AVAudioConverter(from: mixer.outputFormat, to: target) else { return nil }
        self.mixer = mixer
        converter.channelMap = [0]
        self.converter = converter
    }

    func convert(_ input: AVAudioPCMBuffer, meter: (AVAudioPCMBuffer) -> Void) -> AVAudioPCMBuffer? {
        guard let buffer = mixer.downmix(input) else { return nil }
        meter(buffer)
        let target = converter.outputFormat
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }

        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        if let error {
            Log.audio.error("AudioCaptureEngine: convert failed: \(error)")
            return nil
        }
        return out.frameLength > 0 ? out : nil
    }

}

/// Each recorder owns its mix history for the lifetime of one device format.
final class MicDownmix {
    let outputFormat: AVAudioFormat
    private var levels: [Float]
    private var weights: [Float]
    private var fallbackChannel: Int?

    init?(_ input: AVAudioFormat) {
        let channels = Int(input.channelCount)
        let formats: [AVAudioCommonFormat] = [.pcmFormatFloat32, .pcmFormatInt16, .pcmFormatInt32]
        if channels > 2, formats.contains(input.commonFormat) {
            guard let mono = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: 1) else { return nil }
            outputFormat = mono
            levels = Array(repeating: 0, count: channels)
            weights = Array(repeating: 1 / Float(channels), count: channels)
        } else {
            outputFormat = input
            levels = []
            weights = []
        }
    }

    func downmix(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard input.frameLength > 0 else { return nil }
        guard !levels.isEmpty else { return input }
        guard Int(input.format.channelCount) == levels.count,
              let mono = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: input.frameLength),
              let output = mono.floatChannelData?[0] else { return nil }
        mono.frameLength = input.frameLength
        let frames = Int(input.frameLength)
        let stride = input.stride
        if let data = input.floatChannelData {
            mix(frames, into: output) {
                let value = data[$0][$1 * stride]
                return value.isFinite ? min(1, max(-1, value)) : 0
            }
        } else if let data = input.int16ChannelData {
            mix(frames, into: output) { Float(data[$0][$1 * stride]) / 32_768 }
        } else if let data = input.int32ChannelData {
            mix(frames, into: output) { Float(data[$0][$1 * stride]) / 2_147_483_648 }
        } else {
            return nil
        }
        return mono
    }

    /// Adapted from Hex 0eb6f16e (MIT). Hold a voice's share between words,
    /// then glide to each new mix over one buffer to avoid clicks.
    private func mix(_ frames: Int, into output: UnsafeMutablePointer<Float>, sample: (Int, Int) -> Float) {
        let decay = Float(exp(-Double(frames) / (outputFormat.sampleRate * 0.5)))
        var total: Float = 0
        for channel in levels.indices {
            var power: Float = 0
            for frame in 0..<frames {
                let value = sample(channel, frame)
                power += value * value
            }
            power /= Float(frames)
            levels[channel] = power + max(0, levels[channel] - power) * decay
            total += levels[channel]
        }
        output.update(repeating: 0, count: frames)
        var strongest = 0
        var strongestEnergy: Float = 0
        var fallbackEnergy: Float = 0
        for channel in weights.indices {
            let target = total > 1e-12 ? levels[channel] / total : 1 / Float(weights.count)
            let start = weights[channel]
            let step = (target - start) / Float(frames)
            var energy: Float = 0
            for frame in 0..<frames {
                let contribution = sample(channel, frame) * (start + Float(frame + 1) * step)
                output[frame] += contribution
                energy += contribution * contribution
            }
            if energy > strongestEnergy {
                strongest = channel
                strongestEnergy = energy
            }
            if channel == fallbackChannel { fallbackEnergy = energy }
            weights[channel] = target
        }
        // Inverted copies of one mic can cancel. Compare against a weighted
        // input so a normal fade between unrelated inputs cannot trigger this.
        guard total > 1e-12, strongestEnergy > 0 else { return }
        var mixedEnergy: Float = 0
        for frame in 0..<frames { mixedEnergy += output[frame] * output[frame] }
        // A 10 dB loss also catches inverted copies with slightly different gains.
        guard mixedEnergy < strongestEnergy * 0.1 else { return }
        // Near-equal inverted copies trade places with small gain changes.
        if let previous = fallbackChannel, strongestEnergy <= fallbackEnergy * 1.25 {
            strongest = previous
        }
        fallbackChannel = strongest
        // Restore the pair's share, not full gain for a quiet background mic.
        let gain = min(1, 2 * weights[strongest])
        for frame in 0..<frames { output[frame] = sample(strongest, frame) * gain }
    }
}
