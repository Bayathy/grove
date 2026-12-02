// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Grove",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "GroveCapture", targets: ["GroveCapture"]),
        .executable(name: "GroveClip", targets: ["GroveClip"]),
        .executable(name: "GroveNote", targets: ["GroveNote"]),
    ],
    targets: [
        // Grove の各アプリが共有する部品（ホットキー、画像の書き出し、旧データの移行、ログイン時に起動）。
        .target(name: "GroveKit"),
        // UI に依存しない描画・幾何・命名ロジック。テスト対象。
        .target(name: "GroveCaptureCore"),
        // UI に依存しないメモの保存・Markdown 装飾・編集ロジック。テスト対象。
        .target(name: "GroveNoteCore"),
        .executableTarget(name: "GroveCapture", dependencies: ["GroveCaptureCore", "GroveKit"]),
        .executableTarget(name: "GroveClip", dependencies: ["GroveKit"]),
        .executableTarget(name: "GroveNote", dependencies: ["GroveNoteCore", "GroveKit"]),
        .testTarget(name: "GroveCaptureCoreTests", dependencies: ["GroveCaptureCore"]),
        .testTarget(name: "GroveNoteCoreTests", dependencies: ["GroveNoteCore"]),
        .testTarget(name: "GroveKitTests", dependencies: ["GroveKit"]),
    ]
)
