import AppKit
import GroveKit
import SwiftUI

@main
struct GroveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Grove", systemImage: "tree") {
            HubMenuContent(model: delegate.model)
        }
        .menuBarExtraStyle(.menu)

        Window("Grove", id: DashboardWindow.id) {
            DashboardView(model: delegate.model)
        }
        .defaultSize(width: 720, height: 560)
        // メニューバー常駐アプリのため、起動直後にダッシュボードウィンドウを自動で開かない
        .defaultLaunchBehavior(.suppressed)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = HubModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        #if DEBUG
        if let evidenceDir = ProcessInfo.processInfo.environment["GROVE_HUB_SELFTEST"] {
            HubSelfTest.run(evidenceDir: evidenceDir)
            return
        }
        #endif
        model.startLiveMonitoring()
        model.launchInstalledToolsOnStartupIfEnabled()
    }
}

private struct HubMenuContent: View {
    let model: HubModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let sections = model.menuSections()
        ForEach(sections) { section in
            Section(section.tool.displayName) {
                ForEach(section.items) { item in
                    Button(item.action.title) {
                        model.invokeAction(item.action, of: item.tool)
                    }
                    .keyboardShortcut(item.key?.keyboardShortcut)
                }
            }
        }

        if !sections.isEmpty {
            Divider()
        }

        Button("ダッシュボード…") {
            NSApp.activate()
            openWindow(id: DashboardWindow.id)
        }
        Button("Grove を終了") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
