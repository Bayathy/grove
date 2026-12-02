import Foundation

/// 全アプリが共有する UserDefaults スイートでショートカットの割り当てを読み書きする。
/// Carbon の登録（HotKeyCenter）と分離し、メインアクター外やダッシュボードからも全ツールの設定を扱えるようにする。
public struct HotKeyStore: @unchecked Sendable {
    public static let shared = HotKeyStore(defaults: GroveShared.makeDefaults())
    /// 無効にした操作の保存値。未保存（既定値を使う）と区別するため明示的な文字列を置く。
    public static let disabledMarker = "none"
    /// 旧来のアプリ固有 UserDefaults から共有スイートへ移し終えたことを示すフラグ（旧 UserDefaults 側に保存）。
    public static let migrationDoneKey = "hotKeysMigratedToShared"

    public let defaults: UserDefaults
    public let tools: [GroveTool]
    private let notificationName: Notification.Name?

    public init(
        defaults: UserDefaults,
        tools: [GroveTool] = GroveTool.tools,
        notificationName: Notification.Name? = GroveShared.hotKeysChangedNotification
    ) {
        self.defaults = defaults
        self.tools = tools
        self.notificationName = notificationName
    }

    public static func storageKey(for action: HotKeyAction, in tool: GroveTool) -> String {
        storageKey(actionID: action.id, bundleID: tool.bundleID)
    }

    public static func storageKey(actionID: String, bundleID: String) -> String {
        "hotKey.\(bundleID).\(actionID)"
    }

    static func legacyStorageKey(for action: HotKeyAction) -> String {
        "hotKey.\(action.id)"
    }

    /// 操作に割り当てたキー。無効にしていれば nil、未保存や破損時は既定のキーを返す。
    public func key(for action: HotKeyAction, in tool: GroveTool) -> HotKey? {
        guard let raw = defaults.string(forKey: Self.storageKey(for: action, in: tool)) else {
            return action.defaultKey
        }
        if raw == Self.disabledMarker { return nil }
        return (try? JSONDecoder().decode(HotKey.self, from: Data(raw.utf8))) ?? action.defaultKey
    }

    /// キーを保存する。nil で無効にする。変更は分散通知でほかのアプリにも知らせる。
    public func setKey(_ key: HotKey?, for action: HotKeyAction, in tool: GroveTool) {
        let storageKey = Self.storageKey(for: action, in: tool)
        if let key {
            guard let data = try? JSONEncoder().encode(key),
                  let text = String(data: data, encoding: .utf8) else { return }
            defaults.set(text, forKey: storageKey)
        } else {
            defaults.set(Self.disabledMarker, forKey: storageKey)
        }
        postChanged(for: tool)
    }

    /// 既定のキーに戻す。既定のキーを別の操作（他アプリを含む）が使っていれば戻さず、衝突先を返す。
    @discardableResult
    public func resetToDefault(_ action: HotKeyAction, in tool: GroveTool) -> (tool: GroveTool, action: HotKeyAction)? {
        if let other = conflict(for: action.defaultKey, excluding: action, in: tool) {
            return other
        }
        defaults.removeObject(forKey: Self.storageKey(for: action, in: tool))
        postChanged(for: tool)
        return nil
    }

    /// 全ツールの操作から、このキーをすでに使っている別の操作を探す。無効な操作は衝突しない。
    public func conflict(
        for key: HotKey,
        excluding action: HotKeyAction,
        in tool: GroveTool
    ) -> (tool: GroveTool, action: HotKeyAction)? {
        for candidateTool in tools {
            for candidateAction in candidateTool.actions {
                if candidateTool.bundleID == tool.bundleID && candidateAction.id == action.id {
                    continue
                }
                if self.key(for: candidateAction, in: candidateTool) == key {
                    return (candidateTool, candidateAction)
                }
            }
        }
        return nil
    }

    /// アプリ固有の UserDefaults にあった `hotKey.<actionID>` を、初回だけ共有スイートへ写す。
    /// 共有側にすでに値があるキーは上書きしない。
    public func migrateIfNeeded(from legacyDefaults: UserDefaults, for tool: GroveTool) {
        guard !legacyDefaults.bool(forKey: Self.migrationDoneKey) else { return }
        var migrated = false
        for action in tool.actions {
            let newKey = Self.storageKey(for: action, in: tool)
            guard defaults.object(forKey: newKey) == nil else { continue }
            if let raw = legacyDefaults.string(forKey: Self.legacyStorageKey(for: action)) {
                defaults.set(raw, forKey: newKey)
                migrated = true
            }
        }
        legacyDefaults.set(true, forKey: Self.migrationDoneKey)
        if migrated {
            postChanged(for: tool)
        }
    }

    private func postChanged(for tool: GroveTool) {
        guard let notificationName else { return }
        DistributedNotificationCenter.default().postNotificationName(
            notificationName,
            object: tool.bundleID,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}
