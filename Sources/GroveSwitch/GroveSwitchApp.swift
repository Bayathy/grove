import AppKit
import GroveKit
import SwiftUI

@main
struct GroveSwitchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var hub = HubPresence.shared

    var body: some Scene {
        MenuBarExtra("Grove Switch", systemImage: "macwindow.on.rectangle", isInserted: .constant(!hub.isRunning)) {
            MenuContent(controller: delegate.controller)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SwitchSettingsView(
                preferences: delegate.preferences,
                onPermissionsChanged: { delegate.refreshRuntimePermissions() }
            )
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let preferences: SwitchPreferences
    let mruTracker: MRUTracker
    let controller: SwitcherController
    private let eventTap: EventTapController
    private var statusPublisher: ToolStatusPublisher?
    private var activeObserver: NSObjectProtocol?
    private var isLaunched = false
    private var pendingURLs: [URL] = []

    override init() {
        let preferences = SwitchPreferences()
        let mruTracker = MRUTracker()
        let controller = SwitcherController(preferences: preferences, mruTracker: mruTracker)
        self.preferences = preferences
        self.mruTracker = mruTracker
        self.controller = controller
        self.eventTap = EventTapController()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        #if DEBUG
        if let evidenceDir = ProcessInfo.processInfo.environment["GROVE_SWITCH_SELFTEST"] {
            SwitchSelfTest.run(evidenceDir: evidenceDir)
            return
        }
        #endif

        mruTracker.start()
        controller.prewarmPanel()
        configureEventTap()
        eventTap.start()

        let publisher = ToolStatusPublisher {
            SwitchPermission.statusDictionary()
        }
        statusPublisher = publisher
        publisher.start()

        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshRuntimePermissions()
            }
        }

        isLaunched = true
        if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs.removeAll()
            handleURLs(urls)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // 未起動のまま URL スキームで起こされた場合、起動完了前に届くことがあるため保留して後で実行する
        if isLaunched {
            handleURLs(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        eventTap.stop()
        mruTracker.stop()
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
            self.activeObserver = nil
        }
    }

    func refreshRuntimePermissions() {
        eventTap.ensureInstalled()
        mruTracker.refreshObserversIfNeeded()
        statusPublisher?.publish()
    }

    private func configureEventTap() {
        eventTap.isSwitcherOpen = { [weak self] in
            self?.controller.isPanelOpen ?? false
        }
        eventTap.isStickyMode = { [weak self] in
            self?.controller.isSticky ?? false
        }
        // タップのコールバックが返るまで全アプリのキー入力が止まるため、ここでは横取りの判断だけを返し、
        // ウィンドウの列挙やフォーカス（AX の応答待ちがある）はメインキューへ回す。キューは順に処理されるので
        // 開く・移動・確定の順序は保たれる。
        eventTap.onTriggerOpen = { [weak self] _, reverse, startedAt in
            DispatchQueue.main.async { self?.controller.openFromTrigger(reverse: reverse, startedAt: startedAt) }
        }
        eventTap.onNavigationKey = { [weak self] key in
            DispatchQueue.main.async { self?.controller.handleNavigation(key) }
        }
        eventTap.onModifierReleasedCommit = { [weak self] in
            DispatchQueue.main.async { self?.controller.commit() }
        }
        eventTap.onTapAvailabilityChanged = { [weak self] in
            self?.mruTracker.refreshObserversIfNeeded()
            self?.statusPublisher?.publish()
        }
    }

    private func handleURLs(_ urls: [URL]) {
        for url in urls {
            guard let request = GroveTool.switch.actionRequest(from: url) else { continue }
            if request.id == GroveTool.settingsActionID {
                GroveTool.openSettingsWindow()
            } else if request.id == GroveTool.requestPermissionActionID {
                guard let key = request.queryValue(for: "key") else { continue }
                Task { @MainActor [weak self] in
                    await PermissionRequester.request(key)
                    self?.refreshRuntimePermissions()
                }
            } else if request.id == HotKeyAction.switchWindows.id {
                controller.openSticky()
            }
        }
    }
}

private struct MenuContent: View {
    let controller: SwitcherController
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("ウィンドウを切り替える") { controller.openSticky() }
            .keyboardShortcut(HotKeyCenter.shared.key(for: .switchWindows)?.keyboardShortcut)
        Divider()
        Button("設定…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Grove Switch を終了") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
