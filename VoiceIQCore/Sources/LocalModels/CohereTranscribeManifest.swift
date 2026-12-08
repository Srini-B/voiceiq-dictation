import Foundation
import VoiceIQSpeech

/// Cohere Transcribe 2 and Transcribe 2 Nano (Cohere, Apache-2.0, released
/// 2026-12-07). Weights are Cohere's, unchanged except for precision.
///
/// iPhone and iPad run Nano converted to Core ML by FluidInference for
/// FluidAudio's `CoherePipeline` (INT8 encoder). Only the compiled
/// `.mlmodelc` folders and `vocab.json` are listed; the `.mlpackage` sources
/// beside them are not needed at runtime. Sizes and SHA-256 digests come from
/// the commit's tree metadata (LFS files carry their SHA-256; small git files
/// were downloaded and hashed), made by `gen_cohere_manifest.py`.
///
/// The Mac runs both through transcribe.cpp from Handy's Q8_0 GGUFs
/// (Apache-2.0, converted from CohereLabs' checkpoints by the transcribe.cpp
/// authors), the files Handy and Hex ship.
extension LocalModelManifest {
    /// `FluidInference/cohere-transcribe-2.0-nano-coreml`, folder `q8`, for
    /// iPhone and iPad. 11 files, 529,794,507 bytes.
    static let cohereTranscribe2NanoCoreML = LocalModelManifest(
        repository: "FluidInference/cohere-transcribe-2.0-nano-coreml",
        revision: "dc066bf4cafdb54044d0584666a125deb5859087",
        remotePrefix: "q8/",
        directoryName: "cohere-transcribe-2-nano",
        files: [
            .init(path: "cohere_decoder_cache_external_v3.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "59e1059c7766ca10b1bb9117628781d57bbce5109e99dd43a8bef008ddcc62ad"),
            .init(path: "cohere_decoder_cache_external_v3.mlmodelc/coremldata.bin", size: 1_127, sha256: "4aee9019bf9be03b38543480feb7a76e01a415762bd96474f8f2f591705dd277"),
            .init(path: "cohere_decoder_cache_external_v3.mlmodelc/metadata.json", size: 8_727, sha256: "2b0cea92a591f7870656c67c443da500fd7fcaae1cdb9988f09d077533e8cf45"),
            .init(path: "cohere_decoder_cache_external_v3.mlmodelc/model.mil", size: 198_499, sha256: "664cb97f69c9385d15f3fec2d14dea3fb67bd0d69fed42cbcc83d88182a34d4f"),
            .init(path: "cohere_decoder_cache_external_v3.mlmodelc/weights/weight.bin", size: 167_981_120, sha256: "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"),
            .init(path: "cohere_encoder.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "c150fc09c261bf8463ba41155267c03c19dbf2be7312077f32c618e26aee574d"),
            .init(path: "cohere_encoder.mlmodelc/coremldata.bin", size: 540, sha256: "576fc238202d7677759121887a2fc97c904a330cafc08d40dbf77b4d83608769"),
            .init(path: "cohere_encoder.mlmodelc/metadata.json", size: 2_869, sha256: "f8514a5765b65fcb6851df62365d1d93b1f2399b587834039532d6e4bf3ee5de"),
            .init(path: "cohere_encoder.mlmodelc/model.mil", size: 1_301_280, sha256: "2b6bcd7b39131ff3b87268781fdcaa14a8c13cef2fd6cb8b48500e23be20c5b8"),
            .init(path: "cohere_encoder.mlmodelc/weights/weight.bin", size: 359_977_728, sha256: "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
            .init(path: "vocab.json", size: 322_131, sha256: "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
        ]
    )

    /// `handy-computer/cohere-transcribe-2.0-nano-gguf`, Q8_0, the Mac's Nano.
    /// Handy's and Hex's pinned file (size and SHA-256 from the Hub's LFS
    /// metadata, matching both apps' pins).
    static let cohereTranscribe2NanoGGUF = LocalModelManifest(
        repository: "handy-computer/cohere-transcribe-2.0-nano-gguf",
        revision: "e964315c3683c5c767418452ccce0819f455ac11",
        directoryName: "cohere-transcribe-2-nano-gguf",
        files: [
            .init(path: LocalSpeechModel.cohereTranscribe2Nano.ggufFileName, size: 527_797_280, sha256: "2afb16bce03e75f2c25aefc3dbc0eaba8734a98a6ddb3bba50147d6b6fcbcd89"),
        ]
    )

    /// `handy-computer/cohere-transcribe-2.0-gguf`, Q8_0, the Mac's full model.
    static let cohereTranscribe2GGUF = LocalModelManifest(
        repository: "handy-computer/cohere-transcribe-2.0-gguf",
        revision: "c5ee570b152bafdede71a08da15a10526d889209",
        directoryName: "cohere-transcribe-2-gguf",
        files: [
            .init(path: LocalSpeechModel.cohereTranscribe2.ggufFileName, size: 2_352_361_856, sha256: "5541edf296d1c2eac72aa299d653ad750dc1161c8986e1a3df560c3f1507d9ca"),
        ]
    )
}
