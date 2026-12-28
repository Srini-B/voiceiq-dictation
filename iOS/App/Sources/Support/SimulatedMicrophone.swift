#if DEBUG
import AVFoundation
import VoiceIQCore

/// Debug builds only: plays a recorded file as the microphone, so the whole
/// keyboard → app → model → keyboard path can run in a Simulator on a Mac with
/// no microphone. Set `VOICEIQ_SIMULATED_MIC` to an audio file path at launch
/// (`SIMCTL_CHILD_VOICEIQ_SIMULATED_MIC=… xcrun simctl launch …`).
///
/// Sendable by hand: its state is touched only on the main thread (the
/// coordinator, the main run loop's timer, and `stop`, which hops there).
final class SimulatedMicrophone: AudioCapturing, @unchecked Sendable {
    var onRMS: (@Sendable (Float) -> Void)?
    var onFirstAudio: (@Sendable () -> Void)?
    var onToneReady: (@Sendable () -> Void)?
    var onDeviceChange: (@Sendable (String) -> Void)?
    var onWriteFailure: (@Sendable () -> Void)?
    var onEngineDied: (@Sendable (String) -> Void)?
    /// The whole file at once, at `stop`, when it is written.
    var onSamples: (@Sendable ([Int16]) -> Void)?

    private let source: URL
    private var target: URL?
    private var timer: Timer?
    private var levelIndex = 0

    static func make() -> AudioCapturing? {
        guard let path = ProcessInfo.processInfo.environment["VOICEIQ_SIMULATED_MIC"],
              FileManager.default.fileExists(atPath: path) else { return nil }
        return SimulatedMicrophone(source: URL(fileURLWithPath: path))
    }

    private init(source: URL) {
        self.source = source
    }

    func start(writingTo url: URL) throws {
        // The coordinator calls start off the main actor while it awaits; the
        // state stays main-thread only.
        if Thread.isMainThread {
            begin(writingTo: url)
        } else {
            DispatchQueue.main.sync { begin(writingTo: url) }
        }
    }

    private func begin(writingTo url: URL) {
        target = url
        // The file's own loudness, 100 ms at a time as the microphone meters
        // it, looping, so the keyboard's waveform follows real speech.
        let buffer = (try? Self.converted(source)).flatMap { $0 }
        let levels = buffer.map(Self.windowRMS) ?? [0.02]
        levelIndex = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            if levelIndex == 0 {
                onFirstAudio?()
                onToneReady?()
            }
            onRMS?(levels[levelIndex % levels.count])
            levelIndex += 1
        }
    }

    private static func windowRMS(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let samples = buffer.int16ChannelData?[0] else { return [0.02] }
        let chunk = 1_600, count = Int(buffer.frameLength)
        return stride(from: 0, to: count, by: chunk).map { start in
            let end = min(start + chunk, count)
            let sum = (start..<end).reduce(Float(0)) { $0 + pow(Float(samples[$1]) / 32_768, 2) }
            return sqrt(sum / Float(end - start))
        }
    }

    // This simulator supplies a fixed file, never live input.
    func endInput(at time: UInt64) {}

    func stop() async -> AudioCaptureResult {
        let target = await MainActor.run { () -> URL? in
            timer?.invalidate()
            timer = nil
            return self.target
        }
        guard let target, let frames = try? convert(source, to: target) else {
            return AudioCaptureResult(framesWritten: 0, durationSeconds: 0)
        }
        return AudioCaptureResult(framesWritten: frames, durationSeconds: Double(frames) / 16_000,
                                  peakLevel: 0.5, writtenPeakLevel: 0.5)
    }

    private func convert(_ input: URL, to output: URL) throws -> Int64 {
        guard let buffer = try Self.converted(input) else { return 0 }
        try? FileManager.default.removeItem(at: output)
        let out = try AVAudioFile(forWriting: output, settings: buffer.format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        try out.write(from: buffer)
        if let samples = buffer.int16ChannelData?[0] {
            onSamples?(Array(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength))))
        }
        return Int64(buffer.frameLength)
    }

    /// The file as 16 kHz mono Int16, the format the capture engine writes.
    private static func converted(_ input: URL) throws -> AVAudioPCMBuffer? {
        let file = try AVAudioFile(forReading: input)
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let inBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            return nil
        }
        try file.read(into: inBuffer)
        let capacity = AVAudioFrameCount(Double(inBuffer.frameLength) * 16_000 / file.processingFormat.sampleRate) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        converter.convert(to: outBuffer, error: nil) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return inBuffer
        }
        return outBuffer
    }
}
#endif
