import AppKit
import Foundation
import GroveHubCore
import GroveKit
import Observation

/// システム設定の権限ペインと日本語名の対応。
enum PermissionMetadata {
    static let preferredOrder = [
        PermissionRequester.screenRecordingKey,
        PermissionRequester.accessibilityKey,
        PermissionRequester.microphoneKey,
    ]

    static func title(for key: String) -> String {
        switch key {
        case PermissionRequester.screenRecordingKey: "画面収録"
        case PermissionRequester.accessibilityKey: "アクセシビリティ"
        case PermissionRequester.microphoneKey: "マイク"
        default: key
        }
    }

    static func settingsURL(for key: String) -> URL? {
        PermissionRequester.settingsURL(for: key)
    }

    static func sortedEntries(from permissions: [String: Bool]) -> [(key: String, granted: Bool)] {
        permissions.sorted { lhs, rhs in
            let li = preferredOrder.firstIndex(of: lhs.key) ?? Int.max
            let ri = preferredOrder.firstIndex(of: rhs.key) ?? Int.max
            if li != ri { return li < ri }
            return lhs.key < rhs.key
        }
        .map { (key: $0.key, granted: $0.value) }
    }
}

/// ダッシュボードの 1 行に表示するツールの状態。
struct ToolEntry: Identifiable {
    let tool: GroveTool
    var appURL: URL?
    var icon: NSImage?
    var version: String?
    var isRunning: Bool
    var status: ToolStatus?

    var id: String { tool.bundleID }
    var isInstalled: Bool { appURL != nil }

    var permissions: [(key: String, granted: Bool)] {
        guard let status else { return [] }
        return PermissionMetadata.sortedEntries(from: status.permissions)
    }

    /// 起動中のツールで登録に失敗したショートカットの操作名。
    var failedActionTitles: [String] {
        guard isRunning, let failedIDs = status?.failedActionIDs, !failedIDs.isEmpty else { return [] }
        let titlesByID = Dictionary(uniqueKeysWithValues: tool.actions.map { ($0.id, $0.title) })
        return failedIDs.map { titlesByID[$0] ?? $0 }
    }
}

/// Grove メニューの 1 セクション（インストール済みツール単位）。
struct HubMenuSection: Identifiable {
    let tool: GroveTool
    let items: [HubMenuItem]
    var id: String { tool.bundleID }
}

/// Grove メニューの 1 項目（ショートカット操作・メニュー専用操作・設定のいずれも統一して表す）。
struct HubMenuItem: Identifiable {
    let tool: GroveTool
    let actionID: String
    let title: String
    let key: HotKey?
    let activatesTarget: Bool
    var id: String { "\(tool.bundleID).\(actionID)" }
}

/// アップデート確認・導入の進行状態。
enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(latestVersion: String)
    case available(ReleaseInfo)
    case downloading(version: String)
    case verifying(version: String)
    case openedInstaller(version: String)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying: true
        default: false
        }
    }
}

/// Grove（ハブアプリ）のメニューとダッシュボード全体を支える状態モデル。
@MainActor @Observable
final class HubModel {
    static let launchToolsOnStartKey = "launchToolsOnStart"
    static let lastUpdateCheckKey = "lastUpdateCheckAt"

    let hotKeyStore: HotKeyStore
    let recordingSession = HotKeyRecordingSession()
    let currentVersion: String
    let isSelfTest: Bool

    private(set) var toolEntries: [ToolEntry] = []
    private(set) var hotKeyRevision: Int = 0
    private(set) var isSystemScreenshotEnabled = false
    private(set) var updateState: UpdateState = .idle
    private(set) var latestRelease: ReleaseInfo?

    var launchToolsOnStart: Bool {
        didSet {
            appDefaults.set(launchToolsOnStart, forKey: Self.launchToolsOnStartKey)
        }
    }

    @ObservationIgnored private let sharedDefaults: UserDefaults
    @ObservationIgnored private let appDefaults: UserDefaults
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var monitoringStarted = false
    @ObservationIgnored private var updateTask: Task<Void, Never>?

    init(
        sharedDefaults: UserDefaults = GroveShared.makeDefaults(),
        appDefaults: UserDefaults = .standard,
        hotKeyStore: HotKeyStore? = nil,
        currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0",
        isSelfTest: Bool = false
    ) {
        self.sharedDefaults = sharedDefaults
        self.appDefaults = appDefaults
        self.hotKeyStore = hotKeyStore ?? HotKeyStore(defaults: sharedDefaults, tools: GroveTool.tools)
        self.currentVersion = currentVersion
        self.isSelfTest = isSelfTest
        appDefaults.register(defaults: [Self.launchToolsOnStartKey: true])
        self.launchToolsOnStart = appDefaults.bool(forKey: Self.launchToolsOnStartKey)

        if !isSelfTest {
            refreshTools()
        }
    }

    /// セルフテスト用に固定データを流し込んだモデルを作る。
    static func makeSelfTestModel(
        sharedDefaults: UserDefaults,
        appDefaults: UserDefaults,
        hotKeyStore: HotKeyStore,
        currentVersion: String,
        toolEntries: [ToolEntry],
        availableRelease: ReleaseInfo
    ) -> HubModel {
        let model = HubModel(
            sharedDefaults: sharedDefaults,
            appDefaults: appDefaults,
            hotKeyStore: hotKeyStore,
            currentVersion: currentVersion,
            isSelfTest: true
        )
        model.toolEntries = toolEntries
        model.isSystemScreenshotEnabled = true
        model.latestRelease = availableRelease
        model.updateState = .available(availableRelease)
        return model
    }

    /// 起動・終了通知、分散通知（状態・ショートカット変更）の監視を始める。
    func startLiveMonitoring() {
        guard !isSelfTest, !monitoringStarted else { return }
        monitoringStarted = true

        let wsCenter = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ] {
            observers.append(wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                // Notification 自体は非 Sendable のため、終了中プロセスの PID だけを取り出してから MainActor へ渡す
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let terminatingPID: pid_t? = (notification.name == NSWorkspace.didTerminateApplicationNotification)
                    ? app?.processIdentifier
                    : nil
                MainActor.assumeIsolated {
                    self?.refreshTools(excludingTerminatingPID: terminatingPID)
                }
            })
        }

        let distCenter = DistributedNotificationCenter.default()
        observers.append(distCenter.addObserver(
            forName: GroveShared.statusChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshStatuses()
            }
        })
        observers.append(distCenter.addObserver(
            forName: GroveShared.hotKeysChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.hotKeyRevision += 1
            }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshTools()
                self.requestStatuses()
            }
        })

        refreshTools()
        requestStatuses()
    }

    /// 「起動時にツールも起動する」がオンなら、インストール済みかつ未起動のツールを背面で開く。
    func launchInstalledToolsOnStartupIfEnabled() {
        guard !isSelfTest, launchToolsOnStart else { return }
        let runningBundleIDs = Self.runningBundleIDs(excludingPID: nil)
        for tool in GroveTool.tools where !runningBundleIDs.contains(tool.bundleID) {
            launchTool(tool)
        }
    }

    /// ダッシュボードを開いたときの更新処理。状態の再公開を要求し、1 時間以上空いていれば更新を確認する。
    func onDashboardOpen() {
        guard !isSelfTest else { return }
        refreshTools()
        requestStatuses()
        checkForUpdates(manual: false)
    }

    /// 起動中の全ツールへ最新状態の書き出しを依頼する。
    func requestStatuses() {
        guard !isSelfTest else { return }
        DistributedNotificationCenter.default().postNotificationName(
            GroveShared.statusRequestNotification,
            object: GroveTool.hub.bundleID,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    /// インストール状況・バンドル版・起動状態・共有ステータス・システムのスクリーンショット設定をまとめて読み直す。
    func refreshTools(excludingTerminatingPID terminatingPID: pid_t? = nil) {
        guard !isSelfTest else { return }
        isSystemScreenshotEnabled = SystemScreenshotShortcuts.isAnyEnabled
        let workspace = NSWorkspace.shared
        let runningBundleIDs = Self.runningBundleIDs(excludingPID: terminatingPID)

        toolEntries = GroveTool.tools.map { tool in
            let appURL = workspace.urlForApplication(withBundleIdentifier: tool.bundleID)
            let icon = appURL.map { workspace.icon(forFile: $0.path) }
            let bundleVersion = appURL.flatMap {
                Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            }
            let status = ToolStatus.load(for: tool, from: sharedDefaults)
            return ToolEntry(
                tool: tool,
                appURL: appURL,
                icon: icon,
                version: bundleVersion ?? status?.version,
                isRunning: runningBundleIDs.contains(tool.bundleID),
                status: status
            )
        }
    }

    private static func runningBundleIDs(excludingPID: pid_t?) -> Set<String> {
        Set(
            NSWorkspace.shared.runningApplications
                .filter { !$0.isTerminated && $0.processIdentifier != excludingPID }
                .compactMap(\.bundleIdentifier)
        )
    }

    /// 共有スイートから各ツールの `ToolStatus` だけを読み直す。
    func refreshStatuses() {
        guard !isSelfTest else { return }
        for index in toolEntries.indices {
            let tool = toolEntries[index].tool
            let status = ToolStatus.load(for: tool, from: sharedDefaults)
            toolEntries[index].status = status
            if toolEntries[index].version == nil {
                toolEntries[index].version = status?.version
            }
        }
    }

    /// ダッシュボードからのショートカット編集を即座にメニュー・他行へ反映する。
    func notifyHotKeyEdited() {
        hotKeyRevision += 1
    }

    /// インストール済みツールを並べて、メニューバー表示とセルフテスト出力の両方に使うセクション一覧を返す。
    /// 各ツールごとにショートカット操作、メニュー専用操作、設定の順で並べる。
    func menuSections() -> [HubMenuSection] {
        _ = hotKeyRevision
        return toolEntries.compactMap { entry in
            guard entry.isInstalled else { return nil }
            var items: [HubMenuItem] = entry.tool.actions.map { action in
                HubMenuItem(
                    tool: entry.tool,
                    actionID: action.id,
                    title: action.title,
                    key: hotKeyStore.key(for: action, in: entry.tool),
                    activatesTarget: false
                )
            }
            items.append(contentsOf: entry.tool.menuActions.map { menuAction in
                HubMenuItem(
                    tool: entry.tool,
                    actionID: menuAction.id,
                    title: menuAction.title,
                    key: nil,
                    activatesTarget: false
                )
            })
            items.append(HubMenuItem(
                tool: entry.tool,
                actionID: GroveTool.settingsActionID,
                title: "設定…",
                key: nil,
                activatesTarget: true
            ))
            return HubMenuSection(tool: entry.tool, items: items)
        }
    }

    /// ツール操作を URL スキームで呼ぶ。Clip や Note のように前面アプリを保ったまま動く操作は `activates = false` で開く。
    func invokeMenuItem(_ item: HubMenuItem) {
        guard !isSelfTest, let url = item.tool.actionURL(for: item.actionID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = item.activatesTarget
        NSWorkspace.shared.open(url, configuration: config, completionHandler: nil)
    }

    func launchTool(_ tool: GroveTool) {
        guard !isSelfTest,
              let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: tool.bundleID) else {
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: appURL, configuration: config, completionHandler: nil)
    }

    func terminateTool(_ tool: GroveTool) {
        guard !isSelfTest else { return }
        for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier == tool.bundleID && !app.isTerminated {
            app.terminate()
        }
    }

    func openToolSettings(_ tool: GroveTool) {
        guard !isSelfTest, let url = tool.settingsURL else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(url, configuration: config, completionHandler: nil)
    }

    /// 対象ツールのプロセスからシステム権限を要求させる。
    /// macOS はアプリ自身が要求するまでシステム設定の一覧に載せないため、ツール側の URL アクションを前面起動で呼ぶ。
    func requestPermission(for tool: GroveTool, key: String) {
        guard !isSelfTest else { return }
        guard let url = tool.requestPermissionURL(for: key) else {
            openPermissionSettings(for: key)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        // 許可プロンプトを他ウィンドウの背後に隠さないよう対象ツールを前面化する。未起動なら OS が起動する。
        config.activates = true
        NSWorkspace.shared.open(url, configuration: config) { _, error in
            guard error != nil else { return }
            // ツール側の URL スキームが開けなかった場合だけ、システム設定ペインへ直接フォールバックする
            Task { @MainActor in
                PermissionRequester.openSettings(for: key)
            }
        }
    }

    func openPermissionSettings(for permissionKey: String) {
        guard !isSelfTest, let url = PermissionMetadata.settingsURL(for: permissionKey) else { return }
        NSWorkspace.shared.open(url)
    }

    func openSystemScreenshotSettings() {
        guard !isSelfTest else { return }
        SystemScreenshotShortcuts.openSettings()
    }

    // MARK: - Updates

    func checkForUpdates(manual: Bool) {
        guard !isSelfTest, !updateState.isBusy else { return }
        let now = Date.now
        if !manual {
            let lastChecked = appDefaults.object(forKey: Self.lastUpdateCheckKey) as? Date
            guard UpdateSchedule.shouldAutoCheck(lastCheckedAt: lastChecked, now: now) else { return }
        }

        updateState = .checking
        updateTask?.cancel()
        updateTask = Task { [weak self] in
            guard let self else { return }
            do {
                let release = try await self.fetchLatestRelease()
                if ReleaseParser.isNewer(release, than: self.currentVersion) {
                    self.updateState = .available(release)
                } else {
                    self.updateState = .upToDate(latestVersion: release.versionString)
                }
            } catch {
                // 自動確認ではオフライン等のエラーで画面を赤くせず静かに戻す
                if manual {
                    self.updateState = .failed(self.describeUpdateError(error))
                } else {
                    self.updateState = .idle
                }
            }
        }
    }

    /// 最新リリースの `.pkg` と `.sha256` を一時ディレクトリへ落とし、SHA-256 を検証してからインストーラを開く。
    func downloadAndInstallLatest() {
        guard !isSelfTest, !updateState.isBusy else { return }
        updateTask?.cancel()
        updateTask = Task { [weak self] in
            guard let self else { return }
            do {
                let release: ReleaseInfo
                if let cached = self.latestRelease {
                    release = cached
                } else {
                    self.updateState = .checking
                    release = try await self.fetchLatestRelease()
                }

                self.updateState = .downloading(version: release.versionString)
                let pkgURL = try await self.downloadAndVerify(release: release)
                NSWorkspace.shared.open(pkgURL)
                self.updateState = .openedInstaller(version: release.versionString)
            } catch {
                self.updateState = .failed(self.describeUpdateError(error))
            }
        }
    }

    /// 最新リリースを取得し、確認日時と結果を記録する。
    private func fetchLatestRelease() async throws -> ReleaseInfo {
        var request = makeRequest(url: ReleaseParser.latestReleaseURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.ensureSuccess(response)
        let release = try ReleaseParser.parse(data: data)
        appDefaults.set(Date.now, forKey: Self.lastUpdateCheckKey)
        latestRelease = release
        return release
    }

    private func makeRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Grove/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func ensureSuccess(_ response: URLResponse) throws {
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw UpdateTransportError.httpStatus(http.statusCode)
        }
    }

    private func downloadAndVerify(release: ReleaseInfo) async throws -> URL {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("grove-update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let (downloadedTmpURL, pkgResponse) = try await URLSession.shared.download(
            for: makeRequest(url: release.pkgAsset.downloadURL)
        )
        try Self.ensureSuccess(pkgResponse)

        let destinationPkgURL = tempDir.appendingPathComponent(release.pkgAsset.name)
        try fm.moveItem(at: downloadedTmpURL, to: destinationPkgURL)

        let (shaData, shaResponse) = try await URLSession.shared.data(
            for: makeRequest(url: release.sha256Asset.downloadURL)
        )
        do {
            try Self.ensureSuccess(shaResponse)
        } catch {
            try? fm.removeItem(at: tempDir)
            throw error
        }
        guard let checksumText = String(data: shaData, encoding: .utf8) else {
            try? fm.removeItem(at: tempDir)
            throw ChecksumError.invalidChecksumFormat
        }

        updateState = .verifying(version: release.versionString)
        do {
            _ = try await Task.detached(priority: .userInitiated) {
                try SHA256Verifier.verify(fileAt: destinationPkgURL, checksumText: checksumText)
            }.value
        } catch {
            // 検証に通らなかったインストーラは残さず即座に削除する
            try? fm.removeItem(at: tempDir)
            throw error
        }

        return destinationPkgURL
    }

    private func describeUpdateError(_ error: Error) -> String {
        switch error {
        case ChecksumError.mismatch:
            return "SHA-256 が一致しませんでした"
        case ChecksumError.invalidChecksumFormat:
            return "チェックサムの形式が不正です"
        case ChecksumError.fileReadFailed:
            return "ダウンロードしたファイルを読み取れませんでした"
        case ReleaseParseError.missingPackageAsset, ReleaseParseError.missingChecksumAsset:
            return "配布ファイルが見つかりませんでした"
        case ReleaseParseError.invalidJSON, ReleaseParseError.invalidVersion, ReleaseParseError.invalidAssetURL:
            return "リリース情報の解析に失敗しました"
        case UpdateTransportError.httpStatus(let code):
            return "取得に失敗しました（HTTP \(code)）"
        default:
            return "確認に失敗しました"
        }
    }
}

private enum UpdateTransportError: Error {
    case httpStatus(Int)
}
