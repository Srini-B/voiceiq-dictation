import AVFoundation
import CTinyASR
import Foundation
import zlib

/// One active decoder. Its C objects never leave the calling worker.
final class TinyASR {
    struct Word: Decodable {
        let text: String
        let start: Double
        let end: Double
        let join: Bool?
    }

    static func text(_ words: [Word]) -> String {
        var result = ""
        for word in words {
            if !result.isEmpty, word.join != true, result.last?.isWhitespace != true { result += " " }
            result += word.text
        }
        return result
    }

    static let unavailable = TranscriptionError.modelUnavailable(model: "TinyASR", detail: "Download the TinyASR language pack again in Dictation settings.")
    let models: OpaquePointer
    let packName: String
    var language: String

    private static func read(_ name: String, in directory: URL) throws -> [UInt8] {
        guard let file = gzopen(directory.appendingPathComponent(name).path, "rb") else { throw unavailable }
        defer { gzclose(file) }
        var data = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            try Task.checkCancellation()
            let n = gzread(file, &buffer, 65536)
            guard n >= 0, data.count + Int(n) <= 64 << 20 else { throw unavailable }
            if n == 0 { return data }
            data.append(contentsOf: buffer.prefix(Int(n)))
        }
    }

    init(pack: TinyASRPack, language: String) throws {
        packName = pack.name
        self.language = language
        let folder = pack.manifest.installDirectory
        let vad = try Self.read("silero_vad.onnx.gz", in: folder)
        let para = try Self.read("tinypar.tpar.gz", in: folder)
        let asr = try Self.read(pack.name, in: folder)
        guard let loaded = tinyasr_load(asr, asr.count, vad, vad.count, nil, 0) else { throw Self.unavailable }
        guard tinyasr_set_para(loaded, para, para.count, nil, 0) == 1 else {
            tinyasr_free(loaded)
            throw Self.unavailable
        }
        tinyasr_set_threads(loaded, 2)
        models = loaded
    }

    deinit { tinyasr_free(models) }

    /// File and live recognition use the same boundaries. A pause only rearms
    /// detection: keep the native session (including paragraph history) until
    /// the next phrase actually changes language.
    final class Router {
        private let choices: [String: String]
        private let candidates: String
        private let switching: Bool
        private let limit: Int
        private var lid: OpaquePointer?
        private var pending = [Float]()
        private var frame = [Float]()
        private var peakPower: Float = 0
        private var recentPower = [Float]()
        private var quiet = 0
        private var detecting: Bool
        private var current: String?
        private(set) var language: String?
        private var position = 0

        init(choice: TinyASRChoice, live: Bool) throws {
            guard choice.ready, let pack = choice.pack, tinyasr_version() == 10 else { throw unavailable }
            let selected = choice.selectedLanguages
            choices = selected
            // TinyLID returns the first matching script. Keep catalog order.
            var seen = Set<String>()
            candidates = TinyASRPack.packs.flatMap(\.languages).filter {
                selected[$0] != nil && seen.insert($0).inserted
            }.joined(separator: ",")
            detecting = selected.count > 1
            switching = choice.switches && selected.count > 1
            limit = (live ? 4 : 30) * 16_000
            if !detecting { current = selected.keys.first; return }
            let folder = pack.manifest.installDirectory
            let bytes = try TinyASR.read("tinylid.bin.gz", in: folder)
            let vad = try TinyASR.read("silero_vad.onnx.gz", in: folder)
            guard let model = tinylid_load(bytes, bytes.count) else { throw unavailable }
            guard tinylid_set_vad(model, vad, vad.count) == 0 else { tinylid_free(model); throw unavailable }
            lid = model
        }

        deinit { if let lid { tinylid_free(lid) } }

        typealias Output = (TinyASRPack, String, [Float], Int) throws -> Void

        func append(_ samples: [Float], finish: Bool = false, output: Output) throws {
            if !switching {
                pending.append(contentsOf: samples)
                if finish || !detecting || pending.count >= limit { try emit(output, finish: finish) }
                return
            }
            // Compare 20 ms frames with the recent speech level. A single
            // noisy sample shouldn't reset an otherwise quiet 800 ms gap.
            let pause = 12_800
            for sample in samples {
                frame.append(sample)
                guard frame.count == 320 else { continue }
                let power = frame.reduce(Float.zero) { $0 + $1 * $1 } / 320
                peakPower = max(power, peakPower * 0.99)
                // A pause can still contain steady room noise. Compare with
                // both the quietest frame in the last second and the peak.
                recentPower.append(power)
                if recentPower.count > 50 { recentPower.removeFirst() }
                let floor = min(0.001, (recentPower.min() ?? 0) * 2.5)
                if power > max(floor, 0.0000004, min(0.0001, peakPower * 0.003)) {
                    if quiet >= pause {
                        try emit(output)
                        detecting = true
                    }
                    quiet = 0
                } else { quiet += frame.count }
                pending.append(contentsOf: frame)
                frame.removeAll(keepingCapacity: true)
                if detecting && (pending.count >= limit || quiet == pause) { try emit(output) }
            }
            if finish { pending.append(contentsOf: frame); frame.removeAll() }
            if finish || !detecting { try emit(output, finish: finish) }
        }

        private func emit(_ output: Output, finish: Bool = false) throws {
            guard !pending.isEmpty else { return }
            if detecting, let lid {
                var code = [CChar](repeating: 0, count: 32)
                var confidence: Float = 0
                let status = tinylid_detect(lid, pending, pending.count, candidates, &code, 32, &confidence)
                guard status >= 0 else { throw unavailable }
                if status == 1, current == nil || (confidence >= 0.35 && pending.count - quiet >= 16_000) {
                    current = code.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
                }
                // An opening click or short word isn't a language decision.
                // Keep it with the next phrase until we reach the window limit.
                if current == nil && !finish && pending.count < limit { return }
                detecting = current == nil
            }
            guard let code = current ?? candidates.split(separator: ",").first.map(String.init),
                  let name = choices[code],
                  let pack = TinyASRPack.packs.first(where: { $0.name == name }) else { throw unavailable }
            if detecting && !finish {
                // Give the recognizer even sub-250 ms speech, keeping only the
                // last half second for an onset crossing the detection boundary.
                // This provisional decoder doesn't count as a detected language.
                let count = pending.count - 8_000
                try output(pack, code, Array(pending.prefix(count)), position)
                position += count
                pending.removeFirst(count)
            } else {
                if language == nil { language = code } else if language != code { language = "mul" }
                try output(pack, code, pending, position)
                position += pending.count
                pending.removeAll(keepingCapacity: true)
            }
        }
    }

    static func recording(_ url: URL, choice: TinyASRChoice, gain: Float = 1) throws -> (words: [Word], language: String) {
        let audio = try AVAudioFile(forReading: url)
        let format = audio.processingFormat
        guard format.sampleRate == 16_000, format.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000) else { throw unavailable }
        let router = try Router(choice: choice, live: false)
        let vocabulary = DictionaryStore().sanitizedVocabulary().joined(separator: ", ")
        var decoder: TinyASR?
        var file: OpaquePointer?
        var offset = 0.0
        defer { withExtendedLifetime(decoder) { tinyasr_file_free(file) } }
        var words = [Word]()
        func drain() throws {
            while let json = tinyasr_file_next(file) {
                try Task.checkCancellation()
                let chunk = try JSONDecoder().decode([Word].self, from: Data(String(cString: json).utf8))
                words += chunk.map { Word(text: $0.text, start: $0.start + offset, end: $0.end + offset, join: $0.join) }
            }
        }
        func push(_ pack: TinyASRPack, _ code: String, _ samples: [Float], _ position: Int) throws {
            if decoder?.language != code {
                if let previous = file {
                    tinyasr_file_finish(previous)
                    try drain()
                    tinyasr_file_free(previous)
                    file = nil
                }
                if decoder?.packName != pack.name {
                    decoder = nil
                    decoder = try TinyASR(pack: pack, language: code)
                }
                guard let next = decoder else { throw unavailable }
                next.language = code
                offset = Double(position) / format.sampleRate
                file = tinyasr_file_new(next.models, code, 4, nil, 0)
                guard file != nil else { throw unavailable }
                tinyasr_file_set_context(file, vocabulary, nil, nil, 0)
            }
            tinyasr_file_push(file, samples, samples.count)
            try drain()
        }
        while audio.framePosition < audio.length {
            try Task.checkCancellation()
            try audio.read(into: buffer)
            guard buffer.frameLength > 0, let channel = buffer.floatChannelData else { throw unavailable }
            let samples = UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength))
            try router.append(gain == 1 ? Array(samples) : samples.map { min(1, max(-1, $0 * gain)) }, output: push)
        }
        try router.append([], finish: true, output: push)
        guard let file, let language = router.language else { throw TranscriptionError.emptyTranscript }
        tinyasr_file_finish(file)
        try drain()
        return (words, language)
    }
}
