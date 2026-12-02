import Carbon.HIToolbox
import Foundation

/// Grove スイートに含まれる各アプリの定義。
/// リポジトリ直下の `apps.tsv` と同じ一覧を Swift 側にも持ち、単体テストで一致を確かめる。
public struct GroveTool: Identifiable, Hashable, Sendable {
    /// SwiftPM の実行ファイル名（例: "GroveCapture"）。
    public let executable: String
    /// メニューや .app バンドル名に使う表示名（例: "Grove Capture"）。
    public let displayName: String
    /// macOS の Bundle Identifier（例: "dev.local.grovecapture"）。
    public let bundleID: String
    /// `apps.tsv` の短縮名（例: "capture"）。URL スキームの組み立てに使う。
    public let shortName: String
    /// このツールが提供するショートカット操作の一覧。
    public let actions: [HotKeyAction]

    public var id: String { bundleID }
    /// 他アプリやダッシュボードから操作を呼び出すための URL スキーム（例: "grove-capture"）。
    public var urlScheme: String { "grove-\(shortName)" }

    public init(
        executable: String,
        displayName: String,
        bundleID: String,
        shortName: String,
        actions: [HotKeyAction] = []
    ) {
        self.executable = executable
        self.displayName = displayName
        self.bundleID = bundleID
        self.shortName = shortName
        self.actions = actions
    }

    /// 各ツールの設定ウィンドウを開く予約済み URL アクション ID（`grove-<short>://action/settings`）。
    public static let settingsActionID = "settings"

    /// このツールの設定画面を URL スキームから開く URL（`grove-<short>://action/settings`）。
    public var settingsURL: URL? {
        actionURL(for: Self.settingsActionID)
    }

    /// 実行中のプロセスに対応するツール。テストなど .app バンドル外で動くときは nil。
    public static var current: GroveTool? {
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        return all.first { $0.bundleID == bundleID }
    }

    /// このツールの操作を URL スキームから呼び出す URL（`grove-<short>://action/<actionID>`）。
    public func actionURL(for actionID: String) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "action"
        components.path = "/\(actionID)"
        return components.url
    }

    /// 受け取った URL が `grove-<short>://action/<actionID>` の形式なら操作 ID を取り出す。
    public func actionID(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == urlScheme,
              components.host == "action",
              components.path.hasPrefix("/") else {
            return nil
        }
        let actionID = String(components.path.dropFirst())
        guard !actionID.isEmpty, !actionID.contains("/") else { return nil }
        return actionID
    }

    public static let hub = GroveTool(
        executable: "Grove",
        displayName: "Grove",
        bundleID: "dev.local.grove",
        shortName: "hub",
        actions: []
    )

    public static let capture = GroveTool(
        executable: "GroveCapture",
        displayName: "Grove Capture",
        bundleID: "dev.local.grovecapture",
        shortName: "capture",
        actions: [.captureArea, .captureWindow, .captureFullscreen, .captureText, .recordArea]
    )

    public static let clip = GroveTool(
        executable: "GroveClip",
        displayName: "Grove Clip",
        bundleID: "dev.local.groveclip",
        shortName: "clip",
        actions: [.clipboard]
    )

    public static let note = GroveTool(
        executable: "GroveNote",
        displayName: "Grove Note",
        bundleID: "dev.local.grovenote",
        shortName: "note",
        actions: [.noteToggle]
    )

    public static let `switch` = GroveTool(
        executable: "GroveSwitch",
        displayName: "Grove Switch",
        bundleID: "dev.local.groveswitch",
        shortName: "switch",
        actions: [.switchWindows]
    )

    /// 全アプリの一覧（ハブを含む）。`apps.tsv` と同じ並びで保つ。
    public static let all: [GroveTool] = [
        .hub,
        .capture,
        .clip,
        .note,
        .switch,
    ]

    /// ハブを除いたツール群。ダッシュボードの一覧やショートカット管理で使う。
    public static let tools: [GroveTool] = [
        .capture,
        .clip,
        .note,
        .switch,
    ]
}

public extension HotKeyAction {
    static let noteToggle = Self(
        id: "noteToggle",
        title: "メモを開く・閉じる",
        defaultKey: HotKey(keyCode: kVK_ANSI_N, modifiers: [.control, .option])
    )
}
