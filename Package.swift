// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BetterSS",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "BetterSS", targets: ["BetterSS"]),
    ],
    targets: [
        // UI に依存しない描画・幾何・命名ロジック。テスト対象。
        .target(name: "BetterSSCore"),
        .executableTarget(
            name: "BetterSS",
            dependencies: ["BetterSSCore"]
        ),
        .testTarget(
            name: "BetterSSCoreTests",
            dependencies: ["BetterSSCore"]
        ),
    ]
)
