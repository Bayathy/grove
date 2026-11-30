// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GroveCapture",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "GroveCapture", targets: ["GroveCapture"]),
    ],
    targets: [
        // UI に依存しない描画・幾何・命名ロジック。テスト対象。
        .target(name: "GroveCaptureCore"),
        .executableTarget(
            name: "GroveCapture",
            dependencies: ["GroveCaptureCore"]
        ),
        .testTarget(
            name: "GroveCaptureCoreTests",
            dependencies: ["GroveCaptureCore"]
        ),
    ]
)
