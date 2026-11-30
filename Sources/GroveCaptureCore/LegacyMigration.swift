import Foundation

/// 旧名 BetterSS の設定・クリップボード履歴・キャッシュを、初回起動時に Grove Capture へ移す。
///
/// Bundle ID が変わると UserDefaults のドメインと Application Support の置き場所が別になるため、
/// 何もしないと既存の設定と履歴が見えなくなる。すべて成功したときだけ完了の印を付け、失敗したら次回また試す。
public struct LegacyMigration {
    public static let legacyID = "dev.local.betterss"
    public static let doneKey = "migratedFromBetterSS"

    /// 旧名のまま保存されているウィンドウ位置のキーを、新しい autosave 名へ付け替える。
    static let renamedKeys = ["NSWindow Frame BetterSSEditor": "NSWindow Frame GroveCaptureEditor"]

    /// 旧ドメインと旧ディレクトリの名前。テストでは実機の BetterSS のデータに触れないよう差し替える。
    public var legacyID: String = LegacyMigration.legacyID
    public var currentID: String
    public var defaults: UserDefaults
    public var applicationSupport: URL
    public var caches: URL
    public var fileManager: FileManager = .default

    public init(currentID: String, defaults: UserDefaults, applicationSupport: URL, caches: URL) {
        self.currentID = currentID
        self.defaults = defaults
        self.applicationSupport = applicationSupport
        self.caches = caches
    }

    /// 旧名の既定値のまま保存されていた値。引き継がずに新しい既定値を使わせる。
    static let legacyDefaultValues: [String: String] = ["fileNamePattern": "BetterSS {date} {time}"]

    /// アプリ本体から呼ぶ入口。
    public static func runForCurrentApp() {
        #if DEBUG
        // 自己テストは履歴の置き場所を差し替えて動くので、本物の履歴を移さない
        if ProcessInfo.processInfo.environment["GROVE_CAPTURE_CLIPBOARD_DIR"] != nil { return }
        #endif
        let fm = FileManager.default
        LegacyMigration(
            currentID: Bundle.main.bundleIdentifier ?? "dev.local.grovecapture",
            defaults: .standard,
            applicationSupport: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
            caches: fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        ).runIfNeeded()
    }

    public func runIfNeeded() {
        guard !defaults.bool(forKey: Self.doneKey) else { return }
        do {
            migrateDefaults()
            try migrateClipboard()
            try removeLegacyCaches()
            defaults.set(true, forKey: Self.doneKey)
        } catch {
            NSLog("Grove Capture: BetterSS からの移行に失敗しました: \(error)")
        }
    }

    /// 旧ドメインの値のうち、新ドメインにまだ無いものだけを写す。新しい側で変えた設定は上書きしない。
    func migrateDefaults() {
        guard let legacy = defaults.persistentDomain(forName: legacyID), !legacy.isEmpty else { return }
        let current = defaults.persistentDomain(forName: currentID) ?? [:]
        for (key, value) in legacy {
            let newKey = Self.renamedKeys[key] ?? key
            guard current[newKey] == nil else { continue }
            if let legacyDefault = Self.legacyDefaultValues[key], value as? String == legacyDefault { continue }
            defaults.set(value, forKey: newKey)
        }
    }

    /// クリップボード履歴のディレクトリを丸ごと移す。新しい側に履歴があればそちらを残す。
    func migrateClipboard() throws {
        let legacyDir = applicationSupport.appendingPathComponent("\(legacyID)/Clipboard", isDirectory: true)
        let newDir = applicationSupport.appendingPathComponent("\(currentID)/Clipboard", isDirectory: true)
        guard fileManager.fileExists(atPath: legacyDir.path) else { return }
        guard !fileManager.fileExists(atPath: newDir.appendingPathComponent("history.json").path) else { return }

        // 新しい側に空のディレクトリだけができていることがあるので、片付けてから移す
        if fileManager.fileExists(atPath: newDir.path) {
            try fileManager.removeItem(at: newDir)
        }
        try fileManager.createDirectory(at: newDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.moveItem(at: legacyDir, to: newDir)
        removeIfEmpty(applicationSupport.appendingPathComponent(legacyID, isDirectory: true))
    }

    /// 撮影キャッシュは引き継がずに消す（新しい側の古いキャッシュ掃除は旧ディレクトリを見ないため）。
    func removeLegacyCaches() throws {
        let legacy = caches.appendingPathComponent(legacyID, isDirectory: true)
        guard fileManager.fileExists(atPath: legacy.path) else { return }
        try fileManager.removeItem(at: legacy)
    }

    private func removeIfEmpty(_ dir: URL) {
        let contents = (try? fileManager.contentsOfDirectory(atPath: dir.path)) ?? []
        if contents.allSatisfy({ $0 == ".DS_Store" }) {
            try? fileManager.removeItem(at: dir)
        }
    }
}
