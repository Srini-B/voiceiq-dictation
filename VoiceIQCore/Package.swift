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
        // gates OfflineDiarizerManager (LocalMeetingJob). Pinned to the main
        // commit that added Cohere Transcribe 2 (#1234, after 0.18.5); move to
        // the first release that carries it.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "5ce731476a5e815c42635ea79e58bf37642fcb5c", traits: ["Diarizer"]),
    ],
    targets: [
        // WebRTC's AEC3 echo canceller and a small C bridge, built by
        // Vendor/WebRTCAEC/build.sh. BSD-licensed; see Vendor/WebRTCAEC/Notices.
        .binaryTarget(
            name: "CVoiceIQAEC",
            path: "Vendor/WebRTCAEC/CVoiceIQAEC.xcframework"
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
        // iOS in-process; the Mac UI never links it.
        .target(
            name: "VoiceIQInference",
            dependencies: [
                "VoiceIQSpeech",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "Inference"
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
