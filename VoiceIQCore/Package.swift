// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "VoiceIQCore",
    platforms: [.macOS(.v14), .iOS(.v18)],
    products: [
        .library(name: "VoiceIQCore", targets: ["VoiceIQCore"]),
        .library(name: "VoiceIQSpeech", targets: ["VoiceIQSpeech"]),
        .library(name: "VoiceIQInference", targets: ["VoiceIQInference"]),
        // The keyboard and Live Activity extensions link only this: it is
        // extension-safe and carries no network or audio code.
        .library(name: "VoiceIQBridge", targets: ["VoiceIQBridge"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0"),
        .package(url: "https://github.com/Clipy/Sauce.git", from: "2.5.1"),
        // Listing traits turns FluidAudio's defaults off: TTS and NeMo text
        // processing stay out (`SpokenNumbers` writes numbers), and Diarizer
        // gates OfflineDiarizerManager (LocalMeetingJob). After 0.18.6 for
        // Nano's v3 encoder and v4 decoder, which avoid fp16 pow on the
        // Neural Engine (#1242), and the matching KV cache fixes.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "21da845be254c736aa7f02e68e0b5e129f8deb6f", traits: ["Diarizer"]),
    ],
    targets: [
        // WebRTC's AEC3 echo canceller and a small C bridge, built by
        // Vendor/WebRTCAEC/build.sh. BSD-licensed; see Vendor/WebRTCAEC/Notices.
        .binaryTarget(
            name: "CVoiceIQAEC",
            path: "Vendor/WebRTCAEC/CVoiceIQAEC.xcframework"
        ),
        // transcribe.cpp v0.6.0 (MIT; ggml, miniz and Silero VAD inside, MIT):
        // the release's static library with Metal embedded, module
        // `CTranscribe`. It runs Cohere Transcribe 2 and 2 Nano from Handy's
        // GGUFs on the Mac (`TranscribeSession`).
        .binaryTarget(
            name: "CTranscribe",
            url: "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.6.0/TranscribeCpp.xcframework.zip",
            checksum: "f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd"
        ),
        // Catches Objective-C exceptions that Swift cannot (AVFAudio raises
        // them while the input device is changing).
        .target(
            name: "VoiceIQObjC",
            path: "ObjCSupport"
        ),
        .target(
            name: "VoiceIQCore",
            dependencies: [
                "VoiceIQObjC",
                "VoiceIQBridge",
                "VoiceIQSpeech",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "Sauce", package: "Sauce", condition: .when(platforms: [.macOS])),
                // The vendored xcframework carries a macOS slice only. iOS
                // meetings record the mic alone, so there is no echo to cancel.
                .target(name: "CVoiceIQAEC", condition: .when(platforms: [.macOS])),
            ],
            path: "Sources",
            exclude: ["Bridge"],
            linkerSettings: [
                .linkedLibrary("c++", .when(platforms: [.macOS])),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        // On-device speech (Cohere Transcribe 2 and 2 Nano, and the meeting
        // diarizer). The Mac runs it in the VoiceiQLocalSpeech helper,
        // iOS in-process; the Mac UI never links it. The Mac transcribes with
        // transcribe.cpp, iOS with FluidAudio's Core ML Nano.
        .target(
            name: "VoiceIQInference",
            dependencies: [
                "VoiceIQSpeech",
                .product(name: "FluidAudio", package: "FluidAudio"),
                .target(name: "CTranscribe", condition: .when(platforms: [.macOS])),
            ],
            path: "Inference",
            linkerSettings: [
                .linkedLibrary("c++", .when(platforms: [.macOS])),
                .linkedLibrary("z", .when(platforms: [.macOS])),
                .linkedFramework("Accelerate", .when(platforms: [.macOS])),
                .linkedFramework("Metal", .when(platforms: [.macOS])),
                .linkedFramework("MetalKit", .when(platforms: [.macOS])),
            ]
        ),
        // Shared wire types and spoken-number formatting used by VoiceIQCore
        // and VoiceIQInference.
        .target(name: "VoiceIQSpeech", path: "Speech"),
        // VoiceIQObjC rides along for the keyboard's guarded private reads
        // (VQPrivateRuntime).
        .target(
            name: "VoiceIQBridge",
            dependencies: ["VoiceIQObjC"],
            path: "Sources/Bridge"
        ),
        .testTarget(
            name: "VoiceIQCoreTests",
            dependencies: ["VoiceIQCore", "VoiceIQSpeech", "VoiceIQBridge", "VoiceIQObjC"],
            path: "Tests",
            resources: [.copy("VoiceIQCoreTests/Fixtures"), .copy("VoiceIQCoreTests/SavedData")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
