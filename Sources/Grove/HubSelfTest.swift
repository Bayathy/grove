#if DEBUG
import AppKit
import GroveHubCore
import GroveKit
import SwiftUI

/// 開発用: 固定の仮想データ（導入済み・未導入・権限未許可・ショートカット衝突・アップデートあり）で
/// ダッシュボードを描画して PNG に書き出し、メニュー構成をテキスト出力して終了する。
@MainActor
enum HubSelfTest {
    static func run(evidenceDir: String) {
        let sharedSuiteName = "dev.local.grove.selftest.shared.\(UUID().uuidString)"
        let appSuiteName = "dev.local.grove.selftest.app.\(UUID().uuidString)"
        let sharedDefaults = UserDefaults(suiteName: sharedSuiteName)!
        let appDefaults = UserDefaults(suiteName: appSuiteName)!

        // 共有スイートの外から衝突が入った状態を再現する（Capture と Clip がどちらも ⌃⌥A）
        let store = HotKeyStore(defaults: sharedDefaults, tools: GroveTool.tools, notificationName: nil)
        store.setKey(HotKeyAction.captureArea.defaultKey, for: .clipboard, in: .clip)

        let entries: [ToolEntry] = [
            ToolEntry(
                tool: .capture,
                appURL: URL(fileURLWithPath: "/Applications/Grove Capture.app"),
                icon: makeSyntheticIcon(color: NSColor(srgbRed: 0.31, green: 0.62, blue: 0.39, alpha: 1)),
                version: "0.2.0",
                isRunning: true,
                status: ToolStatus(
                    version: "0.2.0",
                    permissions: ["screenRecording": true, "microphone": true],
                    failedActionIDs: []
                )
            ),
            ToolEntry(
                tool: .clip,
                appURL: URL(fileURLWithPath: "/Applications/Grove Clip.app"),
                icon: makeSyntheticIcon(color: NSColor(srgbRed: 0.94, green: 0.69, blue: 0.31, alpha: 1)),
                version: "0.2.0",
                isRunning: true,
                status: ToolStatus(
                    version: "0.2.0",
                    permissions: ["accessibility": false],
                    failedActionIDs: []
                )
            ),
            ToolEntry(
                tool: .note,
                appURL: nil,
                icon: nil,
                version: nil,
                isRunning: false,
                status: nil
            ),
            ToolEntry(
                tool: .switch,
                appURL: URL(fileURLWithPath: "/Applications/Grove Switch.app"),
                icon: makeSyntheticIcon(color: NSColor(srgbRed: 0.42, green: 0.65, blue: 0.85, alpha: 1)),
                version: "0.2.0",
                isRunning: false,
                status: ToolStatus(
                    version: "0.2.0",
                    permissions: ["accessibility": true, "screenRecording": true],
                    failedActionIDs: []
                )
            ),
        ]

        let availableRelease = ReleaseInfo(
            tagName: "v0.3.0",
            version: SemanticVersion(parsing: "0.3.0")!,
            versionString: "0.3.0",
            pkgAsset: ReleaseAsset(
                name: "Grove-0.3.0.pkg",
                downloadURL: URL(string: "https://github.com/Bayathy/grove/releases/download/v0.3.0/Grove-0.3.0.pkg")!,
                size: 8_421_000
            ),
            sha256Asset: ReleaseAsset(
                name: "Grove-0.3.0.pkg.sha256",
                downloadURL: URL(string: "https://github.com/Bayathy/grove/releases/download/v0.3.0/Grove-0.3.0.pkg.sha256")!,
                size: 82
            )
        )

        let model = HubModel.makeSelfTestModel(
            sharedDefaults: sharedDefaults,
            appDefaults: appDefaults,
            hotKeyStore: store,
            currentVersion: "0.2.0",
            toolEntries: entries,
            availableRelease: availableRelease
        )

        let hostingView = NSHostingView(rootView: DashboardView(model: model))
        let fittingHeight = max(560, ceil(hostingView.fittingSize.height))
        let size = NSSize(width: 720, height: min(fittingHeight, 900))
        hostingView.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Grove"
        window.contentView = hostingView
        window.center()
        window.orderFront(nil)

        Task { @MainActor in
            defer {
                sharedDefaults.removePersistentDomain(forName: sharedSuiteName)
                appDefaults.removePersistentDomain(forName: appSuiteName)
            }

            try? await Task.sleep(for: .milliseconds(250))

            // 実際のレイアウト後の高さに合わせて切れないスナップショットを撮る
            hostingView.layoutSubtreeIfNeeded()
            let adjustedHeight = max(560, min(ceil(hostingView.fittingSize.height), 900))
            if abs(adjustedHeight - window.contentLayoutRect.height) > 2 {
                window.setContentSize(NSSize(width: 720, height: adjustedHeight))
                try? await Task.sleep(for: .milliseconds(100))
            }

            let evidenceURL = URL(fileURLWithPath: evidenceDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: evidenceURL, withIntermediateDirectories: true)
            let snapshotURL = evidenceURL.appendingPathComponent("hub-dashboard.png")
            var snapshotBytes = 0
            if let contentView = window.contentView {
                contentView.layoutSubtreeIfNeeded()
                contentView.displayIfNeeded()
                if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
                    contentView.cacheDisplay(in: contentView.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: snapshotURL, options: .atomic)
                        snapshotBytes = png.count
                    }
                }
            }

            // Grove のメニュー構成（インストール済みツールのセクションと各項目）をログに出す
            let sections = model.menuSections()
            for section in sections {
                print("hub-selftest: menu-section=\(section.tool.displayName)")
                for item in section.items {
                    let shortcut = item.key?.display ?? "なし"
                    let url = item.tool.actionURL(for: item.actionID)?.absoluteString ?? ""
                    print("hub-selftest:   item=\(item.title) shortcut=\(shortcut) url=\(url)")
                }
            }
            print("hub-selftest: menu-footer=ダッシュボード…")
            print("hub-selftest: menu-footer=Grove を終了")

            let installedCount = entries.filter(\.isInstalled).count
            let missingPermCount = entries.flatMap(\.permissions).filter { !$0.granted }.count
            let conflictCount = entries.filter(\.isInstalled).flatMap { entry in
                entry.tool.actions.compactMap { action -> String? in
                    guard let key = store.key(for: action, in: entry.tool),
                          store.conflict(for: key, excluding: action, in: entry.tool) != nil else {
                        return nil
                    }
                    return "\(entry.tool.shortName).\(action.id)"
                }
            }.count
            print(
                "hub-selftest: tools=\(entries.count) installed=\(installedCount) missingPermissions=\(missingPermCount) conflicts=\(conflictCount) update=\(availableRelease.tagName) snapshot=\(snapshotURL.path) bytes=\(snapshotBytes)"
            )
            print("hub-selftest: done")
            fflush(stdout)

            try? await Task.sleep(for: .milliseconds(100))
            window.orderOut(nil)
            NSApp.terminate(nil)
        }
    }

    private static func makeSyntheticIcon(color: NSColor) -> NSImage {
        let size = NSSize(width: 64, height: 64)
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)
        let path = NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14)
        color.setFill()
        path.fill()
        image.unlockFocus()
        return image
    }
}
#endif
