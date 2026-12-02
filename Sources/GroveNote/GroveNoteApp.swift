import AppKit
import GroveKit
import GroveNoteCore
import SwiftUI

@main
struct GroveNoteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var hub = HubPresence.shared

    var body: some Scene {
        MenuBarExtra("Grove Note", systemImage: "note.text", isInserted: .constant(!hub.isRunning)) {
            MenuContent(panel: delegate.panel)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            NoteSettingsView(panel: delegate.panel)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store: NoteStore
    let panel: NotePanelController
    private var statusPublisher: ToolStatusPublisher?
    private var isLaunched = false
    private var pendingURLs: [URL] = []

    override init() {
        store = NoteStore()
        panel = NotePanelController(store: store)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        #if DEBUG
        if let evidenceDir = ProcessInfo.processInfo.environment["GROVE_NOTE_SELFTEST"] {
            NoteSelfTest.run(evidenceDir: evidenceDir)
            return
        }
        #endif

        HotKeyCenter.shared.bind(.noteToggle) { [weak self] in
            self?.panel.toggle()
        }
        // Grove Note は特別なシステム許可を必要としないため空のマップを公開する
        let publisher = ToolStatusPublisher { [:] }
        statusPublisher = publisher
        publisher.start()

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
        store.flushAllSaves()
    }

    private func handleURLs(_ urls: [URL]) {
        for url in urls {
            guard let actionID = GroveTool.note.actionID(from: url) else { continue }
            if actionID == GroveTool.settingsActionID {
                GroveTool.openSettingsWindow()
            } else {
                HotKeyCenter.shared.perform(actionID: actionID)
            }
        }
    }
}

private struct MenuContent: View {
    let panel: NotePanelController
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("メモを開く") { panel.show() }
            .keyboardShortcut(HotKeyCenter.shared.key(for: .noteToggle)?.keyboardShortcut)
        Button("新規メモ") { panel.createAndShow() }
        Divider()
        Button("設定…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Grove Note を終了") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
