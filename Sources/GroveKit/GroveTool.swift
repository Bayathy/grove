/// Grove スイートに含まれる各アプリの定義。
/// リポジトリ直下の `apps.tsv` と同じ一覧を Swift 側にも持ち、単体テストで一致を確かめる。
public struct GroveTool: Identifiable, Hashable, Sendable {
    /// SwiftPM の実行ファイル名（例: "GroveCapture"）。
    public let executable: String
    /// メニューや .app バンドル名に使う表示名（例: "Grove Capture"）。
    public let displayName: String
    /// macOS の Bundle Identifier（例: "dev.local.grovecapture"）。
    public let bundleID: String

    public var id: String { bundleID }

    public init(executable: String, displayName: String, bundleID: String) {
        self.executable = executable
        self.displayName = displayName
        self.bundleID = bundleID
    }

    public static let capture = GroveTool(
        executable: "GroveCapture",
        displayName: "Grove Capture",
        bundleID: "dev.local.grovecapture"
    )

    public static let clip = GroveTool(
        executable: "GroveClip",
        displayName: "Grove Clip",
        bundleID: "dev.local.groveclip"
    )

    /// 全ツールの一覧。`apps.tsv` と同じ並びで保つ。
    public static let all: [GroveTool] = [
        .capture,
        .clip,
    ]
}
