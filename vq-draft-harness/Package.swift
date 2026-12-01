// swift-tools-version: 6.2
import PackageDescription

// Put next to the branch worktree: VoiceIQCore at ../vq-draft/VoiceIQCore.
// Sources/DraftHarness holds main.swift plus copies of App/Sources/HUD/DraftOverlay.swift,
// App/Sources/HUD/WaveformView.swift, App/Sources/HUD/PillModel.swift and
// App/Sources/DesignSystem/DesignTokens.swift from the worktree.
let package = Package(
    name: "DraftHarness",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "VoiceIQCore", path: "../vq-draft/VoiceIQCore")],
    targets: [
        .executableTarget(
            name: "DraftHarness",
            dependencies: [
                .product(name: "VoiceIQCore", package: "VoiceIQCore"),
                .product(name: "VoiceIQBridge", package: "VoiceIQCore"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
