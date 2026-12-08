import AVFoundation
import Foundation

enum SpeechAudio {
    /// The raw 16 kHz mono recording, rejecting any length mismatch. A
    /// minute is 3.8 MB of samples.
    static func read(_ url: URL, frames: Int64) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard frames >= 0, file.length == frames, file.fileFormat.sampleRate == 16_000, file.fileFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if frames > 0 { try file.read(into: buffer, frameCount: AVAudioFrameCount(frames)) }
        guard Int64(buffer.frameLength) == frames else { throw CocoaError(.fileReadCorruptFile) }
        guard let data = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }
}
