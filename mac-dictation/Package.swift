// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Murmur",
    platforms: [.macOS(.v14)],
    dependencies: [
        // WhisperKit: on-device Whisper (Core ML / Apple Neural Engine)
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", from: "0.9.0"),
    ],
    targets: [
        .executableTarget(
            name: "Murmur",
            dependencies: [
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
            ],
            path: "Sources/Murmur"
        ),
        .testTarget(name: "MurmurTests", dependencies: ["Murmur"]),
    ]
)
