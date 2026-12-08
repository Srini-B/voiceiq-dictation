import AVFoundation
import CTranscribe
import CoreML
import Darwin
import FluidAudio
import Foundation

// Transcribes every clip with one on-device model folder the way the app's
// session loads it, and records load time, per-clip time and the process's
// peak memory footprint (what iOS's memory limit counts).
//
// Usage: OnDeviceEval <model> <model dir> <clips dir> <ids file> <out.json> [cpu|ane] [en|auto] [verbatim|clean]
//   model: parakeet (the retired Fluid Speech Mini or Pro folders, loaded as
//          .v3 with no language hint, without the English tools' rescoring),
//          nano or full (Cohere Transcribe 2 Nano or 2 Core ML folders, told
//          English, as the app is by default), or gguf (a Cohere Transcribe 2
//          GGUF file as <model dir>, run through transcribe.cpp the way the
//          Mac's `TranscribeSession` runs it: Metal, English, verbatim).
//   cpu (default) runs the encoder on the CPU, as dictation does
//   (`DictationCompute`); ane puts it on the Neural Engine.
//   en (default) tells Cohere English; auto lets it detect the language.
//   verbatim (default) or clean is Cohere's transcript mode.
//   A window that fills the decoder's 256 slots is decoded again in
//   pause-aligned chunks of at most 20 s, as the app does; the output
//   counts those clips under "capped".
let args = CommandLine.arguments
let kind = args[1]
let modelDir = URL(fileURLWithPath: args[2]), clips = URL(fileURLWithPath: args[3])
let ids = try String(contentsOfFile: args[4], encoding: .utf8).split(separator: "\n").map(String.init)
let units: MLComputeUnits = args.count > 6 && args[6] == "ane" ? .cpuAndNeuralEngine : .cpuOnly
let language: CohereAsrConfig.Language? = args.count > 7 && args[7] == "auto" ? nil : .english
let mode: CohereAsrConfig.TranscriptMode = args.count > 8 && args[8] == "clean" ? .clean : .verbatim

/// The process's peak memory footprint so far, kept by the kernel, the
/// number iOS's per-app limit checks.
func footprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? UInt64(info.ledger_phys_footprint_peak) : 0
}

/// Peak resident set, which counts the memory-mapped GGUF pages the
/// footprint leaves out.
func peakResident() -> UInt64 {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return UInt64(usage.ru_maxrss)
}

func samples(_ url: URL) throws -> [Float] {
    try AudioConverter().resampleAudioFile(url)
}

var peak = footprint()
var transcribe: (URL) async throws -> (text: String, capped: Bool)
// Frees a GGUF model before exit: ggml's Metal teardown aborts while a
// model's buffers are alive, as the app's helper would.
var release: () -> Void = {}
let started = Date()
switch kind {
case "parakeet":
    let models = try AsrModels.loadLocal(from: modelDir, version: .v3, encoderComputeUnits: units)
    let manager = AsrManager(config: .default, models: models)
    transcribe = { url in
        var decoder = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        return (try await manager.transcribe(samples(url), decoderState: &decoder).text, false)
    }
case "nano", "full":
    let models = try await CoherePipeline.loadModels(
        encoderDir: modelDir, decoderDir: modelDir, vocabDir: modelDir,
        model: kind == "full" ? .transcribe2 : .transcribe2Nano, encoderComputeUnits: units)
    let pipeline = CoherePipeline()
    transcribe = { url in
        let audio = try samples(url)
        let result = try await pipeline.transcribeLong(audio: audio, models: models, language: language, transcriptMode: mode)
        guard result.cappedWindows > 0 else { return (result.text, false) }
        return (try await pipeline.transcribeLong(
            audio: audio, models: models, language: language, transcriptMode: mode,
            chunking: .pauseAligned(maxSeconds: 20)).text, true)
    }
case "gguf":
    // The Mac's runner is verbatim only, as `TranscribeSession` runs it.
    guard mode == .verbatim else { fatalError("gguf runs verbatim only") }
    var model: OpaquePointer?
    var session: OpaquePointer?
    guard transcribe_model_load_file(modelDir.path, nil, &model) == TRANSCRIBE_OK, let model,
          transcribe_session_init(model, nil, &session) == TRANSCRIBE_OK, let session else {
        fatalError("could not load \(modelDir.path)")
    }
    print("backend \(String(cString: transcribe_model_backend(model)))")
    transcribe = { url in
        var params = transcribe_run_params()
        transcribe_run_params_init(&params)
        params.timestamps = TRANSCRIBE_TIMESTAMPS_NONE
        params.transcript_style = TRANSCRIBE_TRANSCRIPT_STYLE_VERBATIM
        let pcm = try samples(url)
        // English, or none for auto (the model detects it), as the app sends it.
        let run = { (code: UnsafePointer<CChar>?) in
            params.language = code
            return transcribe_run(session, pcm, Int32(pcm.count), &params)
        }
        let status = language.map { $0.rawValue.withCString { run($0) } } ?? run(nil)
        guard status == TRANSCRIBE_OK else {
            print("\(url.lastPathComponent): \(String(cString: transcribe_status_string(Int32(status.rawValue))))")
            return ("", false)
        }
        // transcribe.cpp has no decoder-slot cap, so nothing is redone.
        return (String(cString: transcribe_full_text(session)), false)
    }
    release = {
        transcribe_session_free(session)
        transcribe_model_free(model)
    }
default:
    fatalError("model must be parakeet, nano, full or gguf")
}
let loadSeconds = Date().timeIntervalSince(started)
peak = max(peak, footprint())
print("loaded in \(loadSeconds) s, footprint \(peak >> 20) MB")
var timing: [String: [String: Double]] = [:]
var texts: [String: String] = [:]
var capped: [String] = []
for id in ids {
    let url = clips.appendingPathComponent("\(id).flac")
    let audioSeconds = try Double(AVAudioFileLength(url))
    let t = Date()
    let result = try await transcribe(url)
    texts[id] = result.text
    if result.capped { capped.append(id) }
    timing[id] = ["seconds": Date().timeIntervalSince(t), "audio": audioSeconds]
    peak = max(peak, footprint())
}
let json: [String: Any] = [
    "texts": texts, "timing": timing,
    "model": kind, "encoder": units == .cpuOnly ? "cpu" : "ane",
    "language": language?.rawValue ?? "auto", "mode": mode == .clean ? "clean" : "verbatim", "capped": capped,
    "load_seconds": loadSeconds, "peak_footprint_mb": Double(peak) / 1_048_576,
    "peak_resident_mb": Double(peakResident()) / 1_048_576,
]
try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
    .write(to: URL(fileURLWithPath: args[5]))
print("wrote \(ids.count), peak footprint \(peak >> 20) MB, peak resident \(peakResident() >> 20) MB")

release()

func AVAudioFileLength(_ url: URL) throws -> Double {
    let file = try AVAudioFile(forReading: url)
    return Double(file.length) / file.fileFormat.sampleRate
}
