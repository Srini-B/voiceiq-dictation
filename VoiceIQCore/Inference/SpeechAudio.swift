import AVFoundation
import Foundation

enum SpeechAudio {
    /// Recordings are decoded five minutes (19.2 MB of samples) at a time,
    /// so a long dictation never holds the whole recording in memory.
    static let pieceFrames: Int64 = 5 * 60 * 16_000

    /// Delivers the raw 16 kHz mono recording in order, at most `pieceFrames`
    /// frames at a time, rejecting any length or format mismatch.
    static func forEachPiece(_ url: URL, frames: Int64, _ body: ([Float]) async throws -> Void) async throws {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard frames >= 0, file.length == frames, file.fileFormat.sampleRate == 16_000, file.fileFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(min(frames, pieceFrames))) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var delivered: Int64 = 0
        while delivered < frames {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: AVAudioFrameCount(min(pieceFrames, frames - delivered)))
            guard buffer.frameLength > 0, let data = buffer.floatChannelData?[0] else { throw CocoaError(.fileReadCorruptFile) }
            delivered += Int64(buffer.frameLength)
            try await body(Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))))
        }
    }
}
