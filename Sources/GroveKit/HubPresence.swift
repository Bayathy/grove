import AppKit
import Observation

/// ハブアプリ Grove（`dev.local.grove`）が起動中かどうかを監視する。
/// Grove が動いている間は各ツールのメニューバーアイコンを隠し、終了したら戻すために使う。
@MainActor @Observable
public final class HubPresence {
    public static let shared = HubPresence()

    public private(set) var isRunning: Bool

    @ObservationIgnored private let hubBundleID: String
    @ObservationIgnored private let workspace: NSWorkspace
    @ObservationIgnored private var observerTokens: [NotificationObserverToken] = []

    public init(
        hubBundleID: String = GroveTool.hub.bundleID,
        workspace: NSWorkspace = .shared
    ) {
        self.hubBundleID = hubBundleID
        self.workspace = workspace
        self.isRunning = Self.isAppRunning(bundleID: hubBundleID, in: workspace, excludingPID: nil)

        let center = workspace.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ]
        for name in names {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                // Notification 自体は非 Sendable のため、Sendable な値だけを取り出してから MainActor へ渡す
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let appBundleID = app?.bundleIdentifier
                let terminatingPID: pid_t? = (notification.name == NSWorkspace.didTerminateApplicationNotification)
                    ? app?.processIdentifier
                    : nil
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let appBundleID, appBundleID != self.hubBundleID {
                        return
                    }
                    // 終了直後の通知では runningApplications に終了中プロセスが残ることがあるため PID で除外する
                    self.isRunning = Self.isAppRunning(
                        bundleID: self.hubBundleID,
                        in: self.workspace,
                        excludingPID: terminatingPID
                    )
                }
            }
            observerTokens.append(NotificationObserverToken(center: center, observer: observer))
        }
    }

    public func refresh() {
        isRunning = Self.isAppRunning(bundleID: hubBundleID, in: workspace, excludingPID: nil)
    }

    private static func isAppRunning(
        bundleID: String,
        in workspace: NSWorkspace,
        excludingPID: pid_t?
    ) -> Bool {
        workspace.runningApplications.contains { app in
            guard app.bundleIdentifier == bundleID, !app.isTerminated else { return false }
            if let excludingPID, app.processIdentifier == excludingPID {
                return false
            }
            return true
        }
    }
}

public extension GroveTool {
    /// `grove-<short>://action/<actionID>` を受け取り、設定ウィンドウ・権限要求・メニュー専用操作・
    /// `HotKeyCenter` 登録済み操作のいずれかを実行する。
    @MainActor
    func handleActionURLs(
        _ urls: [URL],
        extraHandlers: [String: () -> Void] = [:],
        permissionHandler: (@MainActor (String) -> Void)? = nil
    ) {
        for url in urls {
            guard let request = actionRequest(from: url) else { continue }
            if request.id == Self.settingsActionID {
                Self.openSettingsWindow()
            } else if request.id == Self.requestPermissionActionID {
                guard let key = request.queryValue(for: "key") else { continue }
                if let permissionHandler {
                    permissionHandler(key)
                } else {
                    Task {
                        await PermissionRequester.request(key)
                    }
                }
            } else if let handler = extraHandlers[request.id] {
                handler()
            } else {
                HotKeyCenter.shared.perform(actionID: request.id)
            }
        }
    }

    /// 実行中アプリの SwiftUI `Settings` ウィンドウを前面に開く。
    /// URL スキーム（`grove-<short>://action/settings`）からの呼び出しで使う。
    @MainActor
    static func openSettingsWindow() {
        NSApp.activate()
        if triggerSettingsWindowAction() { return }
        // 未起動から URL スキームで起こされた直後は、SwiftUI のシーン準備が次のランループになることがある
        DispatchQueue.main.async {
            NSApp.activate()
            _ = triggerSettingsWindowAction()
        }
    }

    @MainActor
    private static func triggerSettingsWindowAction() -> Bool {
        if NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            return true
        }
        if NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil) {
            return true
        }
        // macOS 14 以降の SwiftUI Settings シーンは showSettingsWindow: を受けないことがあるため、
        // SwiftUI が構築したアプリメニューの ⌘, 項目をフォールバックとして呼ぶ
        if let appMenu = NSApp.mainMenu?.items.first?.submenu,
           let index = appMenu.items.firstIndex(where: {
               $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == [.command]
           }) {
            appMenu.performActionForItem(at: index)
            return true
        }
        return false
    }
}
