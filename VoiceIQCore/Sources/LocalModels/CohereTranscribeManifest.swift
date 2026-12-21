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
    static func nanoCoreML(_ decoder: NanoDecoder) -> LocalModelManifest {
        cohereTranscribe2NanoCoreML
    }

    /// `FluidInference/cohere-transcribe-2.0-nano-coreml`, folder `q8`, for
    /// iPhone and iPad. 11 files, 529,766,194 bytes.
    static let cohereTranscribe2NanoCoreML = LocalModelManifest(
        repository: "FluidInference/cohere-transcribe-2.0-nano-coreml",
        revision: "98f452ae43451bd13c66d9a9ef697f439c5e8a61",
        remotePrefix: "q8/",
        directoryName: "cohere-transcribe-2-nano-coreml",
        files: [
            .init(path: "cohere_decoder_cache_external_v4.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "a41164899ccfa5303fe62d87796f4bf5df43bb415d72abc46f7b88c8b9d0cb08"),
            .init(path: "cohere_decoder_cache_external_v4.mlmodelc/coremldata.bin", size: 1_127, sha256: "00c43be36ed504cc3a3b32c1e7b16e8ed41c9d8e55fdcf4a16f7def5a191cbba"),
            .init(path: "cohere_decoder_cache_external_v4.mlmodelc/metadata.json", size: 8_703, sha256: "75d4b5b4eaa8b5f590ec34092cb14fbf9b48de09f726930c09ddceb14c357008"),
            .init(path: "cohere_decoder_cache_external_v4.mlmodelc/model.mil", size: 193_766, sha256: "e01bc229146924fb5a8f5aa72f104dfd263ebe360189cc4a99815296ce29d386"),
            .init(path: "cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin", size: 167_981_120, sha256: "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"),
            .init(path: "cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "c467108ec9242bedfdc18019cd433fd7af1aeaeee579b1ca7282f7cb78cc0287"),
            .init(path: "cohere_encoder_v3.mlmodelc/coremldata.bin", size: 758, sha256: "a8a91233101c67e7cf5b20651960075b78cb84ddfefe5ddcbf2ff364c1505192"),
            .init(path: "cohere_encoder_v3.mlmodelc/metadata.json", size: 3_600, sha256: "35483b73da322692e7900ed793e8aa8430a89da6bc436f021fee4d32a2e4a5ab"),
            .init(path: "cohere_encoder_v3.mlmodelc/model.mil", size: 1_276_775, sha256: "f3e39a468d1056b3aaab655dc1d4a56fc51052c50f5ca75c647e4e72e7b1461a"),
            .init(path: "cohere_encoder_v3.mlmodelc/weights/weight.bin", size: 359_977_728, sha256: "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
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
