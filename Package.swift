// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Grove",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Grove", targets: ["Grove"]),
        .executable(name: "GroveCapture", targets: ["GroveCapture"]),
        .executable(name: "GroveClip", targets: ["GroveClip"]),
        .executable(name: "GroveNote", targets: ["GroveNote"]),
        .executable(name: "GroveSwitch", targets: ["GroveSwitch"]),
    ],
    targets: [
        // Grove の各アプリが共有する部品（ホットキー、画像の書き出し、旧データの移行、ログイン時に起動）。
        .target(name: "GroveKit"),
        // UI に依存しないバージョン比較・GitHub Releases 解析・SHA-256 検証ロジック。テスト対象。
        .target(name: "GroveHubCore"),
        // UI に依存しない描画・幾何・命名ロジック。テスト対象。
        .target(name: "GroveCaptureCore"),
        // UI に依存しないメモの保存・Markdown 装飾・編集ロジック。テスト対象。
        .target(name: "GroveNoteCore"),
        // UI に依存しないウィンドウ一覧の並び替え・除外・スイッチャー状態遷移ロジック。テスト対象。
        .target(name: "GroveSwitchCore"),
        .executableTarget(name: "Grove", dependencies: ["GroveHubCore", "GroveKit"]),
        .executableTarget(name: "GroveCapture", dependencies: ["GroveCaptureCore", "GroveKit"]),
        .executableTarget(name: "GroveClip", dependencies: ["GroveKit"]),
        .executableTarget(name: "GroveNote", dependencies: ["GroveNoteCore", "GroveKit"]),
        .executableTarget(name: "GroveSwitch", dependencies: ["GroveSwitchCore", "GroveKit"]),
        .testTarget(name: "GroveHubCoreTests", dependencies: ["GroveHubCore"]),
        .testTarget(name: "GroveCaptureCoreTests", dependencies: ["GroveCaptureCore"]),
        .testTarget(name: "GroveNoteCoreTests", dependencies: ["GroveNoteCore"]),
        .testTarget(name: "GroveSwitchCoreTests", dependencies: ["GroveSwitchCore"]),
        .testTarget(name: "GroveKitTests", dependencies: ["GroveKit"]),
    ]
)
