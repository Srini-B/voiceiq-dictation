import AVFoundation
import VoiceIQSpeech
import FluidAudio
import Foundation
@testable import VoiceIQInference

// Usage: swift build -c release -Xswiftc -enable-testing --product DiarizeProbe
//        DiarizeProbe MODEL_DIR OUT_DIR AUDIO …
//
// Runs the app's far-side speaker model (`LocalMeetingJob.clustered`, the
// count it chooses included) on each audio file and writes OUT_DIR/<name>.json:
// the chosen segments and every chunk embedding with its speaker, so the
// voices' sizes and distances can be read offline. Each file's speech is
// brought to about -20 dBFS first, as the app levels a track
// (`TrackAudio.gain`, copied here: this target doesn't link VoiceIQCore).
// Probe runs before 2026-12-08's #340 levelled by whole-file RMS instead.
// MODEL_DIR is the installed Speaker Separation folder.

let args = CommandLine.arguments
guard args.count >= 4 else {
    FileHandle.standardError.write(Data("usage: DiarizeProbe MODEL_DIR OUT_DIR AUDIO …\n".utf8))
    exit(2)
}
let models = URL(fileURLWithPath: args[1])
let out = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func levelled(_ url: URL) throws -> URL {
    var samples = try AudioConverter().resampleAudioFile(url)
    // dBFS per 100 ms; room tone is the quietest tenth, speech the 90th
    // percentile of windows 10 dB above it.
    let levels = stride(from: 0, to: samples.count - 1_599, by: 1_600).map { start -> Double in
        let rms = (samples[start..<(start + 1_600)].reduce(0) { $0 + $1 * $1 } / 1_600).squareRoot()
        return rms > 0 ? 20 * log10(Double(rms)) : -120
    }.sorted()
    let floor = levels.isEmpty ? -120 : levels[levels.count / 10]
    let active = levels.filter { $0 > floor + 10 }
    let speech = active.isEmpty ? floor : active[active.count * 9 / 10]
    if speech > floor {
        let gain = Float(min(pow(10, (-20 - speech) / 20), 40))
        for index in samples.indices { samples[index] = max(-1, min(1, samples[index] * gain)) }
    }
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    let target = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString).caf")
    let file = try AVAudioFile(forWriting: target, settings: format.settings)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
    buffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    try file.write(from: buffer)
    return target
}

for path in args[3...] {
    let source = URL(fileURLWithPath: path)
    let audio = try levelled(source)
    defer { try? FileManager.default.removeItem(at: audio) }
    let result = try await LocalMeetingJob.clustered(audio, models: models, cpuOnly: false)
    let segments = (result?.segments ?? []).map {
        ["speaker": $0.speakerId, "start": Double($0.startTimeSeconds), "end": Double($0.endTimeSeconds)] as [String: Any]
    }
    let chunks = (result?.chunkEmbeddings ?? []).map {
        ["speaker": $0.speakerId, "start": $0.startTimeSeconds, "end": $0.endTimeSeconds, "embedding": $0.embedding256] as [String: Any]
    }
    let name = source.deletingPathExtension().lastPathComponent
    try JSONSerialization.data(withJSONObject: ["file": path, "segments": segments, "chunks": chunks])
        .write(to: out.appendingPathComponent("\(name).json"))
    // What the app gets: the same clustering after split-off pieces joined their speaker.
    let app = try await LocalMeetingJob.run(LocalMeetingRequest(speechDirectory: nil, diarizerDirectory: models, audio: audio))
    print("\(name): \(Set(segments.compactMap { $0["speaker"] as? String }).count) speakers clustered, \(Set(app.segments.map(\.speaker)).count) in the app, \(segments.count) segments, \(chunks.count) chunks")
}
