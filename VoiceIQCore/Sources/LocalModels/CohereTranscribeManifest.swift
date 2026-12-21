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
    static let cohereTranscribe2NanoCoreML = nanoCoreML(.current)

    static func inactiveNanoDirectory(for active: NanoDecoder) -> String {
        switch active {
        case .v4: nanoV5.directoryName
        case .v5Int8: nanoV4.directoryName
        }
    }

    static func nanoCoreML(_ decoder: NanoDecoder) -> LocalModelManifest {
        switch decoder {
        case .v4: nanoV4
        case .v5Int8: nanoV5
        }
    }

    private static let nanoV5 = LocalModelManifest(
        repository: "FluidInference/cohere-transcribe-2.0-nano-coreml",
        revision: "e7abe35295a4d6e7cea3d8c81655f7223f10b31f",
        remotePrefix: "q8/",
        directoryName: "cohere-transcribe-2-nano-coreml-v5-int8",
        files: [
            .init(path: "cohere_cross_kv.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "d0a57fa09e967b8dc6cf4c7eee3f18573851e5fad59f88ec8d9342c87e544393"),
            .init(path: "cohere_cross_kv.mlmodelc/coremldata.bin", size: 708, sha256: "31d91870cebca71a254aaac74d610a9bfb5255a69e35314b0c4acaf1979fdf56"),
            .init(path: "cohere_cross_kv.mlmodelc/metadata.json", size: 4_245, sha256: "1a6b24a3e0a9061e104950c7cb67f4aba648f8318973b8477b7ed9abc6392bff"),
            .init(path: "cohere_cross_kv.mlmodelc/model.mil", size: 22_127, sha256: "3da561cffc85ae35d080fd3183a937de2d68f98b15a1b5904d47cc5bb928ed9f"),
            .init(path: "cohere_cross_kv.mlmodelc/weights/weight.bin", size: 16_781_184, sha256: "9bb78b81803bcbf2e4d194dfebf2e84a96359fc56d94404bab3a80b661d328d7"),
            .init(path: "cohere_decoder_cache_external_v5_int8.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "d2db31cba9f1bce69328b494634b0e600c0d3edd6839821d4a143357711fafd3"),
            .init(path: "cohere_decoder_cache_external_v5_int8.mlmodelc/coremldata.bin", size: 1_351, sha256: "a9135d4ea66cc3b0458b91426fd82e574e973ce25ffeb974c14db90043fe8725"),
            .init(path: "cohere_decoder_cache_external_v5_int8.mlmodelc/metadata.json", size: 11_006, sha256: "2b476dae224f26b5ce2b997e81d6426283435165667e347132ac453c19870395"),
            .init(path: "cohere_decoder_cache_external_v5_int8.mlmodelc/model.mil", size: 186_523, sha256: "96d840cbd1117078d602cf2b6015b641f9369322c4acd78f0f2d3f693aed0f86"),
            .init(path: "cohere_decoder_cache_external_v5_int8.mlmodelc/weights/weight.bin", size: 75_859_328, sha256: "1151b9245a6a68e1fd2479805e6032943ba20e9903d53ec54442602010cf728b"),
        ] + nanoEncoderAndVocabulary
    )

    private static let nanoV4 = LocalModelManifest(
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
        ] + nanoEncoderAndVocabulary
    )

    private static let nanoEncoderAndVocabulary: [LocalModelManifest.File] = [
            .init(path: "cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "c467108ec9242bedfdc18019cd433fd7af1aeaeee579b1ca7282f7cb78cc0287"),
            .init(path: "cohere_encoder_v3.mlmodelc/coremldata.bin", size: 758, sha256: "a8a91233101c67e7cf5b20651960075b78cb84ddfefe5ddcbf2ff364c1505192"),
            .init(path: "cohere_encoder_v3.mlmodelc/metadata.json", size: 3_600, sha256: "35483b73da322692e7900ed793e8aa8430a89da6bc436f021fee4d32a2e4a5ab"),
            .init(path: "cohere_encoder_v3.mlmodelc/model.mil", size: 1_276_775, sha256: "f3e39a468d1056b3aaab655dc1d4a56fc51052c50f5ca75c647e4e72e7b1461a"),
            .init(path: "cohere_encoder_v3.mlmodelc/weights/weight.bin", size: 359_977_728, sha256: "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
            .init(path: "vocab.json", size: 322_131, sha256: "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
    ]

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
