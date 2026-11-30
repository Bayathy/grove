import Foundation

/// 旧アプリ BetterSS のデータを、初回起動時に Grove の各アプリへ移す。
///
/// Bundle ID が変わると UserDefaults のドメインと Application Support の置き場所が別になるため、
/// 何もしないと既存の設定と履歴が見えなくなる。どの設定とディレクトリを引き継ぐかはアプリごとに `Rules` で決める。
/// すべて成功したときだけ完了の印を付け、失敗したら次回また試す。
public struct LegacyMigration {
    public static let legacyID = "dev.local.betterss"
    public static let doneKey = "migratedFromBetterSS"

    /// アプリごとの引き継ぎ方。
    public struct Rules: Sendable {
        /// 引き継ぐ設定キー。nil なら旧ドメインのすべて。
        public var keys: Set<String>?
        /// 引き継がない設定キー。別のアプリが引き継ぐものなど。
        public var excludedKeys: Set<String>
        /// 旧キー名 → 新キー名。ウィンドウ位置の autosave 名など、名前が変わったもの。
        public var renamedKeys: [String: String]
        /// 旧名の既定値のまま保存されていた値。引き継がずに新しい既定値を使わせる。
        public var legacyDefaultValues: [String: String]
        /// Application Support の旧ディレクトリ直下から、新しい置き場所へ丸ごと移すディレクトリ名。
        public var directories: [String]
        /// Caches の旧ディレクトリを消すか。
        public var removesLegacyCaches: Bool

        public init(
            keys: Set<String>? = nil, excludedKeys: Set<String> = [], renamedKeys: [String: String] = [:], legacyDefaultValues: [String: String] = [:],
            directories: [String] = [], removesLegacyCaches: Bool = false
        ) {
            self.keys = keys
            self.excludedKeys = excludedKeys
            self.renamedKeys = renamedKeys
            self.legacyDefaultValues = legacyDefaultValues
            self.directories = directories
            self.removesLegacyCaches = removesLegacyCaches
        }
    }

    public var rules: Rules
    /// 旧ドメインと旧ディレクトリの名前。テストでは実機の BetterSS のデータに触れないよう差し替える。
    public var legacyID: String = LegacyMigration.legacyID
    public var currentID: String
    public var defaults: UserDefaults
    public var applicationSupport: URL
    public var caches: URL
    public var fileManager: FileManager = .default

    public init(rules: Rules, currentID: String, defaults: UserDefaults, applicationSupport: URL, caches: URL) {
        self.rules = rules
        self.currentID = currentID
        self.defaults = defaults
        self.applicationSupport = applicationSupport
        self.caches = caches
    }

    /// アプリ本体から呼ぶ入口。`skipEnvironment` の環境変数がある開発用の起動（自己テスト）では何もしない。
    public static func runForCurrentApp(rules: Rules, fallbackID: String, skipEnvironment: String? = nil) {
        #if DEBUG
        if let skipEnvironment, ProcessInfo.processInfo.environment[skipEnvironment] != nil { return }
        #endif
        let fm = FileManager.default
        LegacyMigration(
            rules: rules,
            currentID: Bundle.main.bundleIdentifier ?? fallbackID,
            defaults: .standard,
            applicationSupport: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
            caches: fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        ).runIfNeeded()
    }

    public func runIfNeeded() {
        guard !defaults.bool(forKey: Self.doneKey) else { return }
        do {
            migrateDefaults()
            for name in rules.directories { try migrateDirectory(name) }
            removeIfEmpty(applicationSupport.appendingPathComponent(legacyID, isDirectory: true))
            if rules.removesLegacyCaches { try removeLegacyCaches() }
            defaults.set(true, forKey: Self.doneKey)
        } catch {
            NSLog("Grove: BetterSS からの移行に失敗しました: \(error)")
        }
    }

    /// 旧ドメインの値のうち、新ドメインにまだ無いものだけを写す。新しい側で変えた設定は上書きしない。
    func migrateDefaults() {
        guard let legacy = defaults.persistentDomain(forName: legacyID), !legacy.isEmpty else { return }
        let current = defaults.persistentDomain(forName: currentID) ?? [:]
        for (key, value) in legacy {
            if let keys = rules.keys, !keys.contains(key) { continue }
            if rules.excludedKeys.contains(key) { continue }
            let newKey = rules.renamedKeys[key] ?? key
            guard current[newKey] == nil else { continue }
            if let legacyDefault = rules.legacyDefaultValues[key], value as? String == legacyDefault { continue }
            defaults.set(value, forKey: newKey)
        }
    }

    /// ディレクトリを丸ごと移す。新しい側に中身があればそちらを残す。
    func migrateDirectory(_ name: String) throws {
        let legacyDir = applicationSupport.appendingPathComponent("\(legacyID)/\(name)", isDirectory: true)
        let newDir = applicationSupport.appendingPathComponent("\(currentID)/\(name)", isDirectory: true)
        guard fileManager.fileExists(atPath: legacyDir.path) else { return }
        if fileManager.fileExists(atPath: newDir.path) {
            // 新しいアプリが先に空のディレクトリだけ作っていることがある。ファイルが一つでもあれば移さない
            guard isEffectivelyEmpty(newDir) else { return }
            try fileManager.removeItem(at: newDir)
        }
        try fileManager.createDirectory(at: newDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.moveItem(at: legacyDir, to: newDir)
    }

    /// 撮影キャッシュは引き継がずに消す（新しい側の古いキャッシュ掃除は旧ディレクトリを見ないため）。
    func removeLegacyCaches() throws {
        let legacy = caches.appendingPathComponent(legacyID, isDirectory: true)
        guard fileManager.fileExists(atPath: legacy.path) else { return }
        try fileManager.removeItem(at: legacy)
    }

    /// サブディレクトリをたどって、.DS_Store 以外のファイルが一つもなければ true。
    private func isEffectivelyEmpty(_ dir: URL) -> Bool {
        guard let walker = fileManager.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return true }
        for case let url as URL in walker {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if !isDirectory, url.lastPathComponent != ".DS_Store" { return false }
        }
        return true
    }

    private func removeIfEmpty(_ dir: URL) {
        guard fileManager.fileExists(atPath: dir.path), isEffectivelyEmpty(dir) else { return }
        try? fileManager.removeItem(at: dir)
    }
}
