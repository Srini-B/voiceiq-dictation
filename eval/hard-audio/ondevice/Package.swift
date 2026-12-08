// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "OnDeviceEval",
    platforms: [.macOS(.v14), .iOS(.v18)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "c95fd7a2b744a70d6c58631093d5b6f8eabc81cd"),
    ],
    targets: [
        // transcribe.cpp v0.6.0, the build VoiceIQCore links on the Mac.
        .binaryTarget(
            name: "CTranscribe",
            url: "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.6.0/TranscribeCpp.xcframework.zip",
            checksum: "f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd"
        ),
        .executableTarget(
            name: "OnDeviceEval",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio"), "CTranscribe"],
            linkerSettings: [
                .linkedLibrary("c++"), .linkedLibrary("z"),
                .linkedFramework("Accelerate"), .linkedFramework("Metal"), .linkedFramework("MetalKit"),
            ]
        ),
    ]
)
