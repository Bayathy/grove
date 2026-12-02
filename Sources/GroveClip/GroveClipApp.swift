import AppKit
import ApplicationServices
import GroveKit
import SwiftUI

@main
struct GroveClipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var hub = HubPresence.shared

    var body: some Scene {
        MenuBarExtra("Grove Clip", systemImage: "list.clipboard", isInserted: .constant(!hub.isRunning)) {
            MenuContent(panel: delegate.panel)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            ClipSettingsView(store: delegate.store)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store: ClipboardStore
    let panel: ClipboardPanelController
    private var statusPublisher: ToolStatusPublisher?
    private var isLaunched = false
    private var pendingURLs: [URL] = []

    override init() {
        // 履歴を読む前に、旧名 BetterSS のクリップボード履歴を移しておく
        LegacyMigration.runForCurrentApp(rules: .groveClip, fallbackID: "dev.local.groveclip", skipEnvironment: "GROVE_CLIP_CLIPBOARD_DIR")
        store = ClipboardStore()
        panel = ClipboardPanelController(store: store)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["GROVE_CLIP_SELFTEST"] {
            ClipboardSelfTest.run(imagePath: path)
            return
        }
        #endif
        HotKeyCenter.shared.bind(.clipboard) { [weak self] in self?.panel.toggle() }
        let publisher = ToolStatusPublisher {
            ["accessibility": AXIsProcessTrusted()]
        }
        statusPublisher = publisher
        publisher.start()
        store.start()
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

    private func handleURLs(_ urls: [URL]) {
        for url in urls {
            guard let actionID = GroveTool.clip.actionID(from: url) else { continue }
            if actionID == GroveTool.settingsActionID {
                GroveTool.openSettingsWindow()
            } else {
                HotKeyCenter.shared.perform(actionID: actionID)
            }
        }
    }
}

private struct MenuContent: View {
    let panel: ClipboardPanelController
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("クリップボード履歴") { panel.show() }
            .keyboardShortcut(HotKeyCenter.shared.key(for: .clipboard)?.keyboardShortcut)
        Divider()
        Button("設定…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Grove Clip を終了") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

extension LegacyMigration.Rules {
    /// クリップボード履歴と、その記録設定だけを引き継ぐ。
    static let groveClip = Self(
        keys: [ClipboardStore.recordingKey, ClipboardStore.limitKey],
        directories: ["Clipboard"]
    )
}
