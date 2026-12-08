// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "OnDeviceEval",
    platforms: [.macOS(.v14), .iOS(.v18)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "c95fd7a2b744a70d6c58631093d5b6f8eabc81cd"),
    ],
    targets: [
        .executableTarget(name: "OnDeviceEval", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
    ]
)
