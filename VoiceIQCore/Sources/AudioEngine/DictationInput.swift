import AVFoundation

final class DictationInput {
    private let converter: AVAudioConverter

    init?(from input: AVAudioFormat, to target: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: input, to: target) else { return nil }
        converter.channelMap = [0]
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer, meter: (AVAudioPCMBuffer) -> Void) -> AVAudioPCMBuffer? {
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
