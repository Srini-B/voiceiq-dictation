// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "OnDeviceEval",
    platforms: [.macOS(.v14), .iOS(.v18)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "5ce731476a5e815c42635ea79e58bf37642fcb5c"),
    ],
    targets: [
        .executableTarget(name: "OnDeviceEval", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
    ]
)
