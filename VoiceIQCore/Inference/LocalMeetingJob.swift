import CoreML
import FluidAudio
import Foundation
import VoiceIQSpeech

/// Transcribes and diarizes one saved meeting mix with the two on-device
/// models, one after the other so only one model is in memory at a time.
enum LocalMeetingJob {
    enum Failure: LocalizedError {
        case noTimings
        var errorDescription: String? {
            switch self {
            case .noTimings: return "The speech model returned no word timings."
            }
        }
    }

    static func run(_ request: LocalMeetingRequest) async throws -> LocalMeetingResult {
        let started = Date()
        var words: [LocalMeetingResult.Word] = []
        if let speech = request.speechDirectory { words = try await transcribe(request.audio, models: speech) }
        try Task.checkCancellation()
        let spoken = Date()
        guard let diarizerDirectory = request.diarizerDirectory else {
            Log.transcription.notice("Local meeting: \(words.count) words in \(spoken.timeIntervalSince(started), format: .fixed(precision: 1))s, no diarizer")
            return LocalMeetingResult(words: words, segments: [])
        }
        let heard = try await clustered(request.audio, models: diarizerDirectory, cpuOnly: request.cpuOnly == true)
        let (segments, voices) = heard.map(slots) ?? ([], [])
        Log.transcription.notice("Local meeting: \(words.count) words in \(spoken.timeIntervalSince(started), format: .fixed(precision: 1))s, \(segments.count) speaker stretches in \(Date().timeIntervalSince(spoken), format: .fixed(precision: 1))s")
        return LocalMeetingResult(words: words, segments: segments, voices: voices)
    }

    private static func transcribe(_ audio: URL, models directory: URL) async throws -> [LocalMeetingResult.Word] {
        let models = try AsrModels.loadLocal(from: directory, version: .v3)
        let manager = AsrManager(config: .default, models: models)
        var decoder = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result: ASRResult
        do {
            // No language hint: with Fluid Speech Pro's top-K joint it filters
            // tokens by script, which breaks non-Latin speech.
            result = try await manager.transcribeDiskBacked(audio, decoderState: &decoder)
        } catch {
            await manager.cleanup()
            throw error
        }
        // Released before the diarizer loads, so the two never share memory.
        await manager.cleanup()
        guard let timings = result.tokenTimings, !timings.isEmpty else {
            guard result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.noTimings }
            return []
        }
        return words(timings)
    }

    /// Tokens joined into words at SentencePiece boundaries: a token with a
    /// leading space starts a word. Fluid Speech Mini also emits the boundary
    /// as a token of its own before digits (" " then "12"), so a space-only
    /// token starts the next word too; joining across it gave "by12%".
    /// Timings are encoder-frame emissions and run up to two frames (160 ms)
    /// ahead of the audio, which the join by time tolerates.
    static func words(_ timings: [TokenTiming]) -> [LocalMeetingResult.Word] {
        var out: [LocalMeetingResult.Word] = []
        var boundary = true
        for timing in timings {
            let piece = timing.token
            let text = piece.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { boundary = true; continue }
            if boundary || piece.hasPrefix(" ") {
                out.append(.init(text: text, start: timing.startTime, end: max(timing.endTime, timing.startTime)))
            } else {
                out[out.count - 1].text += piece
                out[out.count - 1].end = max(out[out.count - 1].end, timing.endTime)
            }
            boundary = false
        }
        return out
    }

    /// pyannote community-1 with automatic speaker count, then more speakers while
    /// their voices stay clearly apart: the defaults merge two similar voices
    /// (Samantha and Karen) into one. MEASURED 2026-11-06 on 33 files, the
    /// threshold tuned on half and checked on the other half: exact speaker
    /// count on 31 by leave-one-out, against 28 at the defaults; no
    /// single-voice file split; one person recorded in two sessions split in
    /// two. See `activities/2026-11-06-offline-speaker-diarizer.md`.
    /// The chosen clustering, or nil when the model heard nobody.
    static func clustered(_ audio: URL, models directory: URL, cpuOnly: Bool) async throws -> DiarizationResult? {
        let models = try loadDiarizer(from: directory, cpuOnly: cpuOnly)
        func manager(speakers: Int?) -> OfflineDiarizerManager {
            var config = OfflineDiarizerConfig.default
            config.exposeChunkEmbeddings = true
            config.clustering.numSpeakers = speakers
            // FluidAudio 0.18.8's 0.1 added three AMI error frames without finding more speakers.
            config.clustering.warmStartFa = 0.07
            let manager = OfflineDiarizerManager(config: config)
            manager.initialize(models: models)
            return manager
        }
        let (source, _) = try AudioSourceFactory().makeDiskBackedSource(
            from: audio, targetSampleRate: OfflineDiarizerConfig.default.segmentation.sampleRate)
        defer { source.cleanup() }
        do {
            let defaults = manager(speakers: nil)
            let prepared = try await defaults.prepare(audioSource: source)
            var best = try defaults.cluster(prepared)
            let found = Set(best.segments.map(\.speakerId)).count
            for count in stride(from: found + 1, through: min(found + extraSpeakers, maxSpeakers), by: 1) {
                let candidate = try manager(speakers: count).cluster(prepared)
                guard voicesApart(candidate.chunkEmbeddings ?? [], speakers: count) else { break }
                best = candidate
            }
            return best
        } catch OfflineDiarizationError.noSpeechDetected {
            return nil
        }
    }

    static let extraSpeakers = 3
    static let maxSpeakers = 8
    /// Cosine distance between the two closest speakers' mean voices, tuned
    /// the same in every leave-one-out fold. A single voice forced into two
    /// scored at most 0.111.
    static let closestVoices: Float = 0.275
    static let embeddingsPerSpeaker = 3

    static func voicesApart(_ chunks: [ChunkEmbedding], speakers: Int) -> Bool {
        let voices = means(chunks)
        guard voices.count == speakers, let fewest = voices.values.map(\.chunks).min(), fewest >= embeddingsPerSpeaker else { return false }
        let centroids = Array(voices.values.map(\.embedding))
        var closest = Float.infinity
        for i in centroids.indices {
            for j in centroids.indices where j > i {
                closest = min(closest, 1 - zip(centroids[i], centroids[j]).reduce(0) { $0 + $1.0 * $1.1 })
            }
        }
        return closest >= closestVoices
    }

    /// Each cluster's voice: the unit-length mean of its unit-length chunk embeddings.
    static func means(_ chunks: [ChunkEmbedding]) -> [String: (embedding: [Float], chunks: Int)] {
        var sums: [String: [Float]] = [:], counts: [String: Int] = [:]
        for chunk in chunks {
            let norm = chunk.embedding256.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard norm.isFinite, norm > 0 else { continue }
            var sum = sums[chunk.speakerId] ?? [Float](repeating: 0, count: chunk.embedding256.count)
            for index in sum.indices { sum[index] += chunk.embedding256[index] / norm }
            sums[chunk.speakerId] = sum
            counts[chunk.speakerId, default: 0] += 1
        }
        var out: [String: (embedding: [Float], chunks: Int)] = [:]
        for (id, sum) in sums {
            let norm = sum.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard norm.isFinite, norm > 0 else { continue }
            out[id] = (sum.map { $0 / norm }, counts[id] ?? 0)
        }
        return out
    }

    /// The diarizer's ids ("S1", "S2", ...) as slots numbered in order of
    /// first appearance, its cluster numbers following no such order, with
    /// each slot's voice.
    /// Small clusters that are another's voice (`merges`) join it first.
    private static func slots(_ result: DiarizationResult) -> ([LocalMeetingResult.Segment], [LocalMeetingResult.Voice]) {
        let chunks = result.chunkEmbeddings ?? []
        let into = merges(means(chunks))
        var seen: [String: Int] = [:]
        let segments = result.segments.map { segment -> LocalMeetingResult.Segment in
            let id = into[segment.speakerId] ?? segment.speakerId
            let slot = seen[id] ?? seen.count
            seen[id] = slot
            return .init(speaker: slot, start: Double(segment.startTimeSeconds), end: Double(segment.endTimeSeconds))
        }
        let merged = chunks.map { chunk in
            ChunkEmbedding(speakerId: into[chunk.speakerId] ?? chunk.speakerId, chunkIndex: chunk.chunkIndex,
                           speakerIndex: chunk.speakerIndex, startTimeSeconds: chunk.startTimeSeconds,
                           endTimeSeconds: chunk.endTimeSeconds, embedding256: chunk.embedding256, rho128: chunk.rho128)
        }
        let voices = means(merged).compactMap { id, voice in
            seen[id].map { LocalMeetingResult.Voice(speaker: $0, embedding: voice.embedding, chunks: voice.chunks) }
        }.sorted { $0.speaker < $1.speaker }
        return (segments, voices)
    }

    /// A cluster of a few chunks whose voice is close to one other cluster's,
    /// and far from every other, is a piece of that speaker the clustering
    /// split off (often their first turn), and joins it. MEASURED 2026-12-08
    /// (`DiarizeProbe`, 17 recordings: the Meet mock, AMI ES2004a-d, IS1009a
    /// and TS3003a far sides and rooms, s1-s4): the mock's Lena Fischer came
    /// back as a 7-chunk cluster at 0.304 from her own (next closest 0.922)
    /// and stayed unnamed; no other cluster had under 10 chunks. One person's
    /// voices across meetings were at most 0.42 apart, two people's at least 0.58.
    static func merges(_ voices: [String: (embedding: [Float], chunks: Int)]) -> [String: String] {
        var into: [String: String] = [:]
        for (id, voice) in voices where voice.chunks < splitChunks {
            let ranked = voices.filter { $0.key != id }
                .map { (id: $0.key, distance: 1 - zip(voice.embedding, $0.value.embedding).reduce(0) { $0 + $1.0 * $1.1 }) }
                .sorted { $0.distance < $1.distance }
            guard let nearest = ranked.first, nearest.distance < splitDistance,
                  voices[nearest.id].map({ $0.chunks >= splitChunks }) == true,
                  ranked.count < 2 || ranked[1].distance - nearest.distance >= splitMargin else { continue }
            into[id] = nearest.id
        }
        return into
    }

    static let splitChunks = 10
    static let splitDistance: Float = 0.4
    static let splitMargin: Float = 0.2

    /// The same models and compute units `OfflineDiarizerModels.load` uses.
    /// That loader and `prepareModels` download, or purge the folder and
    /// download again, whenever FluidAudio's own revision marker is missing,
    /// which it always is in a verified install.
    private static func loadDiarizer(from directory: URL, cpuOnly: Bool) throws -> OfflineDiarizerModels {
        let started = Date()
        func model(_ name: String, _ units: MLComputeUnits) throws -> MLModel {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = cpuOnly ? .cpuOnly : units
            configuration.allowLowPrecisionAccumulationOnGPU = true
            return try MLModel(contentsOf: directory.appendingPathComponent(name), configuration: configuration)
        }
        return OfflineDiarizerModels(
            segmentationModel: try model(ModelNames.OfflineDiarizer.segmentationFile, .all),
            fbankModel: try model(ModelNames.OfflineDiarizer.fbankFile, .cpuOnly),
            embeddingModel: try model(ModelNames.OfflineDiarizer.embeddingFile, .all),
            pldaRhoModel: try model(ModelNames.OfflineDiarizer.pldaRhoFile, .all),
            pldaPsi: try pldaPsi(from: directory.appendingPathComponent(ModelNames.OfflineDiarizer.pldaParameters)),
            compilationDuration: Date().timeIntervalSince(started)
        )
    }

    /// A copy of FluidAudio's private PLDA reader (`loadPLDAPsi`).
    private static func pldaPsi(from url: URL) throws -> [Double] {
        struct Parameters: Decodable {
            struct Tensor: Decodable {
                let base64: String
                enum CodingKeys: String, CodingKey { case base64 = "data_base64" }
            }
            let tensors: [String: Tensor]
        }
        let parameters = try JSONDecoder().decode(Parameters.self, from: Data(contentsOf: url))
        guard let encoded = parameters.tensors["psi"]?.base64,
              let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
              data.count >= MemoryLayout<Float>.size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var psi = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
        _ = psi.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return psi.map(Double.init)
    }
}
