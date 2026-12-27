import CoreML
import FluidAudio
import Foundation
import VoiceIQSpeech

/// Identifies speakers without producing any text.
enum LocalMeetingJob {
    static func run(_ request: LocalMeetingRequest) async throws -> LocalMeetingResult {
        try Task.checkCancellation()
        let heard = try await clustered(request.audio, models: request.diarizerDirectory, cpuOnly: request.cpuOnly == true)
        let (segments, voices) = heard.map(slots) ?? ([], [])
        return LocalMeetingResult(words: [], segments: segments, voices: voices)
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
