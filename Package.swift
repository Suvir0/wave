// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Wave",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "WaveCore"),
        .executableTarget(name: "Wave", dependencies: ["WaveCore"]),
        .testTarget(name: "WaveCoreTests", dependencies: ["WaveCore"]),
    ]
)
