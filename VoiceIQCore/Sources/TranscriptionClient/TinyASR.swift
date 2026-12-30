import AVFoundation
import CTinyASR
import Foundation
import zlib

/// One decoder per recording. Its C objects never leave the calling worker.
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
    let language: String

    init(choice: TinyASRChoice, sample: [Float]) throws {
        guard choice.ready, let pack = choice.pack, tinyasr_version() == 10 else { throw Self.unavailable }
        let folder = pack.manifest.installDirectory
        func read(_ name: String, in directory: URL) throws -> [UInt8] {
            guard let file = gzopen(directory.appendingPathComponent(name).path, "rb") else { throw TinyASR.unavailable }
            defer { gzclose(file) }
            var data = [UInt8]()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                try Task.checkCancellation()
                let n = gzread(file, &buffer, 65536)
                guard n >= 0, data.count + Int(n) <= 64 << 20 else { throw TinyASR.unavailable }
                if n == 0 { return data }
                data.append(contentsOf: buffer.prefix(Int(n)))
            }
        }
        let vad = try read("silero_vad.onnx.gz", in: folder)
        var packs = [pack]
        if choice.language == TinyASRChoice.automatic {
            packs += TinyASRPack.packs.filter { $0.name != pack.name && LocalModelInstaller.isInstalled($0.manifest) }
        }
        if !choice.detectsLanguage {
            language = choice.language
        } else if packs.count == 1, pack.languages.count == 1 {
            language = pack.languages[0]
        } else {
            let bytes = try read("tinylid.bin.gz", in: folder)
            guard let lid = tinylid_load(bytes, bytes.count) else { throw Self.unavailable }
            defer { tinylid_free(lid) }
            guard tinylid_set_vad(lid, vad, vad.count) == 0 else { throw Self.unavailable }
            var code = [CChar](repeating: 0, count: 32)
            let candidates = packs.flatMap(\.languages).joined(separator: ",")
            guard tinylid_detect(lid, sample, sample.count, candidates, &code, 32, nil) == 1 else {
                throw TranscriptionError.emptyTranscript
            }
            language = code.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        }
        // Prefer the selected pack for overlapping languages. Load only one recognizer.
        let detected = language
        guard let recognizer = packs.first(where: { $0.languages.contains(detected) }) else { throw Self.unavailable }
        let para = try read("tinypar.tpar.gz", in: folder)
        let asr = try read(recognizer.name, in: recognizer.manifest.installDirectory)
        guard let loaded = tinyasr_load(asr, asr.count, vad, vad.count, nil, 0) else { throw Self.unavailable }
        guard tinyasr_set_para(loaded, para, para.count, nil, 0) == 1 else {
            tinyasr_free(loaded)
            throw Self.unavailable
        }
        tinyasr_set_threads(loaded, 2)
        models = loaded
    }

    deinit { tinyasr_free(models) }

    static func recording(_ url: URL, choice: TinyASRChoice, detectFrom start: Double = 0) throws -> (words: [Word], language: String) {
        let audio = try AVAudioFile(forReading: url)
        let format = audio.processingFormat
        guard format.sampleRate == 16_000, format.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000) else { throw unavailable }
        var sample = [Float]()
        if choice.detectsLanguage {
            audio.framePosition = AVAudioFramePosition(start * format.sampleRate)
            while sample.count < 30 * 16_000, audio.framePosition < audio.length {
                try audio.read(into: buffer)
                guard buffer.frameLength > 0, let channel = buffer.floatChannelData else { break }
                sample.append(contentsOf: UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
            }
            audio.framePosition = 0
        }
        let decoder = try TinyASR(choice: choice, sample: sample)
        defer { withExtendedLifetime(decoder) {} }
        guard let file = tinyasr_file_new(decoder.models, decoder.language, 4, nil, 0) else { throw unavailable }
        defer { tinyasr_file_free(file) }
        tinyasr_file_set_context(file, DictionaryStore().sanitizedVocabulary().joined(separator: ", "), nil, nil, 0)
        var words = [Word]()
        func drain() throws {
            while let json = tinyasr_file_next(file) {
                try Task.checkCancellation()
                words += try JSONDecoder().decode([Word].self, from: Data(String(cString: json).utf8))
            }
        }
        while audio.framePosition < audio.length {
            try Task.checkCancellation()
            try audio.read(into: buffer)
            guard buffer.frameLength > 0, let channel = buffer.floatChannelData else { throw unavailable }
            tinyasr_file_push(file, channel[0], Int(buffer.frameLength))
            try drain()
        }
        tinyasr_file_finish(file)
        try drain()
        return (words, decoder.language)
    }
}
