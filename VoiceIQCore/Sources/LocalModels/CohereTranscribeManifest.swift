import Foundation

/// Cohere Transcribe 2 and Transcribe 2 Nano (Cohere, Apache-2.0, released
/// 2026-12-07), converted to Core ML by FluidInference for FluidAudio's
/// `CoherePipeline`. Weights are Cohere's, unchanged except for precision:
/// Nano's encoder is INT8 per-channel, the full model is FP16 only, because
/// INT8 collapses its encoder's output.
///
/// Only the compiled `.mlmodelc` folders and `vocab.json` are listed; the
/// `.mlpackage` sources beside them are not needed at runtime. Sizes and
/// SHA-256 digests come from each commit's tree metadata (LFS files carry
/// their SHA-256; small git files were downloaded and hashed), made by
/// `gen_cohere_manifest.py`.
extension LocalModelManifest {
    /// `FluidInference/cohere-transcribe-2.0-nano-coreml`, folder `q8`.
    /// 11 files, 529,794,507 bytes.
    static let cohereTranscribe2Nano = LocalModelManifest(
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

    /// `FluidInference/cohere-transcribe-2.0-coreml`, folder `f16`.
    /// 11 files, 4,255,175,806 bytes.
    static let cohereTranscribe2 = LocalModelManifest(
        repository: "FluidInference/cohere-transcribe-2.0-coreml",
        revision: "04c840970e5e87a8060baddc36eb0162292df168",
        remotePrefix: "f16/",
        directoryName: "cohere-transcribe-2",
        files: [
            .init(path: "cohere_decoder_cache_external_v3.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "ceee88110bdce7450ccb21e0f7286af986c5acb8f6e7721488776845c14e947f"),
            .init(path: "cohere_decoder_cache_external_v3.mlmodelc/coremldata.bin", size: 1_623, sha256: "d9a0aa9779e24b34c2ea1b26b6dd64aad71794c0f5ae46ddc7e7f212e601555d"),
            .init(path: "cohere_decoder_cache_external_v3.mlmodelc/metadata.json", size: 13_820, sha256: "b6129b912736a3bdfe623f6250a867bdf6f195b462bbcbdd73dcc5ca61738fc5"),
            .init(path: "cohere_decoder_cache_external_v3.mlmodelc/model.mil", size: 384_935, sha256: "55ba0e3730db1446d0fe64ec5bebc6e747acb13643ef199c10b97399cd9b588e"),
            .init(path: "cohere_decoder_cache_external_v3.mlmodelc/weights/weight.bin", size: 302_232_128, sha256: "d71006f19f7e9cd97f866df295583a691e7613a2de032f30d108628291e433b0"),
            .init(path: "cohere_encoder.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "36d7fd4ffdf65c7ce919526544c90c3f3676b511b2bc64fd28105de67568f1d2"),
            .init(path: "cohere_encoder.mlmodelc/coremldata.bin", size: 540, sha256: "fa871747683994d31cb6458a4a0a3628a33cf24ce6d8dedc61475d2d63d2f1e3"),
            .init(path: "cohere_encoder.mlmodelc/metadata.json", size: 2_813, sha256: "f51096fb5eac61672ab66a69614ec5eef7f1b31ce706b42f40f61d44e1df08c9"),
            .init(path: "cohere_encoder.mlmodelc/model.mil", size: 2_321_010, sha256: "2d40435845772c5c5295200276528a98d0e86517376208648fd9e43792c91953"),
            .init(path: "cohere_encoder.mlmodelc/weights/weight.bin", size: 3_949_896_320, sha256: "60d281eac35b82692881902d0bdb6cb2eeadd0ccd9d56268f69a350f764fac25"),
            .init(path: "vocab.json", size: 322_131, sha256: "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
        ]
    )
}
