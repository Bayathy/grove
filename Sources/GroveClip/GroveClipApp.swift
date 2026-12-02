import AppKit
import Carbon.HIToolbox
import GroveKit
import SwiftUI

@main
struct GroveClipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Grove Clip", systemImage: "list.clipboard") {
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
        store.start()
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

extension HotKeyAction {
    static let clipboard = Self(id: "clipboard", title: "クリップボード履歴", defaultKey: HotKey(keyCode: kVK_ANSI_V, modifiers: [.control, .option]))
}

extension LegacyMigration.Rules {
    /// クリップボード履歴と、その記録設定だけを引き継ぐ。
    static let groveClip = Self(
        keys: [ClipboardStore.recordingKey, ClipboardStore.limitKey],
        directories: ["Clipboard"]
    )
}
