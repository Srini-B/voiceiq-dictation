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
        // processing stay out, and Diarizer
        // gates OfflineDiarizerManager (LocalMeetingJob).
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["Diarizer"]),
    ],
    targets: [
        .binaryTarget(name: "CTinyASR", path: "Vendor/TinyASR/CTinyASR.xcframework"),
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
                "CTinyASR",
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
            resources: [.copy("LocalModels/TinyASR.json"), .copy("LocalModels/TinyASR-Licenses.txt")],
            linkerSettings: [
                .linkedLibrary("z"),
                .linkedLibrary("c++", .when(platforms: [.macOS])),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        // Speaker separation and voice embeddings, isolated in a helper on Mac.
        .target(
            name: "VoiceIQInference",
            dependencies: [
                "VoiceIQSpeech",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "Inference"
        ),
        // Shared wire types used by VoiceIQCore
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
