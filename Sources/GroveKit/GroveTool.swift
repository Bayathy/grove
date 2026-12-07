import Foundation

/// ショートカットを持たず、Grove のメニューや URL スキームから呼び出すツール固有の操作。
public struct ToolMenuAction: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

public extension ToolMenuAction {
    static let openImageFile = Self(id: "openImageFile", title: "画像を開いて編集…")
    static let openCapturesFolder = Self(id: "openCapturesFolder", title: "キャプチャのフォルダを開く")
    static let newNote = Self(id: "newNote", title: "新規メモ")
}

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
    /// ショートカットを持たないメニュー専用操作の一覧。Grove のメニューでショートカット操作の後に並べる。
    public let menuActions: [ToolMenuAction]

    public var id: String { bundleID }
    /// 他アプリやダッシュボードから操作を呼び出すための URL スキーム（例: "grove-capture"）。
    public var urlScheme: String { "grove-\(shortName)" }

    public init(
        executable: String,
        displayName: String,
        bundleID: String,
        shortName: String,
        actions: [HotKeyAction] = [],
        menuActions: [ToolMenuAction] = []
    ) {
        self.executable = executable
        self.displayName = displayName
        self.bundleID = bundleID
        self.shortName = shortName
        self.actions = actions
        self.menuActions = menuActions
    }

    /// URL スキームから取り出した操作 ID とクエリ項目。
    public struct ActionRequest: Equatable, Sendable {
        public let id: String
        public let queryItems: [URLQueryItem]

        public init(id: String, queryItems: [URLQueryItem] = []) {
            self.id = id
            self.queryItems = queryItems
        }

        /// 指定名のクエリ値。欠落または空文字なら nil。
        public func queryValue(for name: String) -> String? {
            guard let value = queryItems.first(where: { $0.name == name })?.value,
                  !value.isEmpty else {
                return nil
            }
            return value
        }
    }

    /// 各ツールの設定ウィンドウを開く予約済み URL アクション ID（`grove-<short>://action/settings`）。
    public static let settingsActionID = "settings"
    /// 各ツールのプロセス内からシステム権限を要求する予約済み URL アクション ID（`grove-<short>://action/requestPermission?key=<key>`）。
    public static let requestPermissionActionID = "requestPermission"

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
    public func actionURL(for actionID: String, queryItems: [URLQueryItem] = []) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "action"
        components.path = "/\(actionID)"
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        return components.url
    }

    /// このツールへ権限要求を依頼する URL（`grove-<short>://action/requestPermission?key=<key>`）。
    public func requestPermissionURL(for key: String) -> URL? {
        guard !key.isEmpty else { return nil }
        return actionURL(
            for: Self.requestPermissionActionID,
            queryItems: [URLQueryItem(name: "key", value: key)]
        )
    }

    /// 受け取った URL が `grove-<short>://action/<actionID>` の形式なら操作 ID とクエリを取り出す。
    public func actionRequest(from url: URL) -> ActionRequest? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == urlScheme,
              components.host == "action",
              components.path.hasPrefix("/") else {
            return nil
        }
        let actionID = String(components.path.dropFirst())
        guard !actionID.isEmpty, !actionID.contains("/") else { return nil }
        return ActionRequest(id: actionID, queryItems: components.queryItems ?? [])
    }

    /// 受け取った URL が `grove-<short>://action/<actionID>` の形式なら操作 ID を取り出す。
    public func actionID(from url: URL) -> String? {
        actionRequest(from: url)?.id
    }

    /// 受け取った URL が `grove-<short>://action/requestPermission?key=<key>` なら権限キーを取り出す。
    public func requestedPermissionKey(from url: URL) -> String? {
        guard let request = actionRequest(from: url),
              request.id == Self.requestPermissionActionID else {
            return nil
        }
        return request.queryValue(for: "key")
    }

    public static let hub = GroveTool(
        executable: "Grove",
        displayName: "Grove",
        bundleID: "dev.local.grove",
        shortName: "hub"
    )

    public static let capture = GroveTool(
        executable: "GroveCapture",
        displayName: "Grove Capture",
        bundleID: "dev.local.grovecapture",
        shortName: "capture",
        actions: [.captureArea, .captureWindow, .captureFullscreen, .captureText, .recordArea],
        menuActions: [.openImageFile, .openCapturesFolder]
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
        actions: [.noteToggle],
        menuActions: [.newNote]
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
    public static let tools: [GroveTool] = all.filter { $0 != hub }
}
