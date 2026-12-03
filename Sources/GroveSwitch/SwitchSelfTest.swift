#if DEBUG
import AppKit
import CoreGraphics
import GroveSwitchCore

/// 開発用: OS 権限を使わず固定の仮想ウィンドウ一覧でパネルを描画し、
/// リデューサの next / next / previous 遷移とスナップショット PNG を証拠ディレクトリへ書き出して終了する。
@MainActor
enum SwitchSelfTest {
    static func run(evidenceDir: String) {
        let suiteName = "dev.local.groveswitch.selftest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let preferences = SwitchPreferences(defaults: defaults)
        let mruTracker = MRUTracker()
        let controller = SwitcherController(preferences: preferences, mruTracker: mruTracker)

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        // 同じアプリ（Terminal）の 2 ウィンドウ・最小化・非表示を含め、描画バリエーションを一度に確認する
        let rawEntries: [WindowEntry] = [
            WindowEntry(
                windowID: 1001,
                pid: 5001,
                appName: "Terminal",
                bundleID: "com.apple.Terminal",
                title: "zsh — grove",
                lastActivated: base.addingTimeInterval(60)
            ),
            WindowEntry(
                windowID: 1002,
                pid: 5001,
                appName: "Terminal",
                bundleID: "com.apple.Terminal",
                title: "swift test",
                lastActivated: base.addingTimeInterval(50)
            ),
            WindowEntry(
                windowID: 1003,
                pid: 5002,
                appName: "Xcode",
                bundleID: "com.apple.dt.Xcode",
                title: "SwitcherState.swift — Grove",
                lastActivated: base.addingTimeInterval(40)
            ),
            WindowEntry(
                windowID: 1004,
                pid: 5003,
                appName: "Safari",
                bundleID: "com.apple.Safari",
                title: "Apple Developer Documentation",
                lastActivated: base.addingTimeInterval(30)
            ),
            WindowEntry(
                windowID: 1005,
                pid: 5004,
                appName: "Finder",
                bundleID: "com.apple.finder",
                title: "ダウンロード",
                isMinimized: true,
                lastActivated: base.addingTimeInterval(20)
            ),
            WindowEntry(
                windowID: 1006,
                pid: 5005,
                appName: "Mail",
                bundleID: "com.apple.mail",
                title: "受信ボックス",
                isHidden: true,
                lastActivated: base.addingTimeInterval(10)
            ),
        ]
        let entries = MRUOrder.arrange(rawEntries)

        let palettes: [CGWindowID: (bg: NSColor, accent: NSColor)] = [
            1001: (NSColor(srgbRed: 0.13, green: 0.15, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.31, green: 0.62, blue: 0.39, alpha: 1)),
            1002: (NSColor(srgbRed: 0.14, green: 0.14, blue: 0.17, alpha: 1), NSColor(srgbRed: 0.42, green: 0.65, blue: 0.85, alpha: 1)),
            1003: (NSColor(srgbRed: 0.16, green: 0.17, blue: 0.21, alpha: 1), NSColor(srgbRed: 0.94, green: 0.69, blue: 0.31, alpha: 1)),
            1004: (NSColor(srgbRed: 0.95, green: 0.96, blue: 0.98, alpha: 1), NSColor(srgbRed: 0.42, green: 0.65, blue: 0.85, alpha: 1)),
            1005: (NSColor(srgbRed: 0.93, green: 0.94, blue: 0.95, alpha: 1), NSColor(srgbRed: 0.64, green: 0.81, blue: 0.49, alpha: 1)),
            1006: (NSColor(srgbRed: 0.95, green: 0.95, blue: 0.96, alpha: 1), NSColor(srgbRed: 0.91, green: 0.51, blue: 0.42, alpha: 1)),
        ]

        var thumbnails: [CGWindowID: CGImage] = [:]
        var icons: [pid_t: NSImage] = [:]
        for entry in entries {
            let pair = palettes[entry.windowID] ?? (.windowBackgroundColor, .controlAccentColor)
            if let img = makeSyntheticThumbnail(background: pair.bg, accent: pair.accent) {
                thumbnails[entry.windowID] = img
            }
            if icons[entry.pid] == nil {
                icons[entry.pid] = makeSyntheticIcon(color: pair.accent)
            }
        }

        Task { @MainActor in
            defer {
                defaults.removePersistentDomain(forName: suiteName)
            }

            controller.openForSelfTest(entries: entries, thumbnails: thumbnails, icons: icons)
            logStep("open", state: controller.state)
            try? await Task.sleep(for: .milliseconds(120))

            controller.dispatch(.next)
            logStep("next", state: controller.state)
            try? await Task.sleep(for: .milliseconds(60))

            controller.dispatch(.next)
            logStep("next", state: controller.state)
            try? await Task.sleep(for: .milliseconds(60))

            controller.dispatch(.previous)
            logStep("previous", state: controller.state)
            try? await Task.sleep(for: .milliseconds(120))

            let evidenceURL = URL(fileURLWithPath: evidenceDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: evidenceURL, withIntermediateDirectories: true)
            let snapshotURL = evidenceURL.appendingPathComponent("switch-panel.png")
            var snapshotBytes = 0
            if let contentView = controller.window?.contentView {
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

            print("switch-selftest: entries=\(entries.count) columns=\(controller.currentColumns) snapshot=\(snapshotURL.path) bytes=\(snapshotBytes)")
            print("switch-selftest: done")
            fflush(stdout)

            try? await Task.sleep(for: .milliseconds(100))
            controller.closeForSelfTest()
            NSApp.terminate(nil)
        }
    }

    private static func logStep(_ name: String, state: SwitcherState) {
        let indexDesc = state.selection.map(String.init) ?? "nil"
        let widDesc = state.selectedEntry.map { String($0.windowID) } ?? "nil"
        let titleDesc = state.selectedEntry?.displayTitle ?? "nil"
        print("switch-selftest: step=\(name) selection=\(indexDesc) windowID=\(widDesc) title=\(titleDesc)")
        fflush(stdout)
    }

    private static func makeSyntheticThumbnail(background: NSColor, accent: NSColor) -> CGImage? {
        let width = 384
        let height = 228
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.setFillColor(background.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // 上部のタイトルバー帯とダミーのコンテンツ行を描いて実ウィンドウらしく見せる
        ctx.setFillColor(accent.withAlphaComponent(0.28).cgColor)
        ctx.fill(CGRect(x: 0, y: height - 28, width: width, height: 28))

        ctx.setFillColor(accent.cgColor)
        for i in 0..<3 {
            ctx.fillEllipse(in: CGRect(x: 12 + i * 16, y: height - 19, width: 9, height: 9))
        }

        ctx.setFillColor(accent.withAlphaComponent(0.75).cgColor)
        ctx.fill(CGRect(x: 20, y: height - 66, width: 160, height: 14))
        ctx.setFillColor(accent.withAlphaComponent(0.35).cgColor)
        ctx.fill(CGRect(x: 20, y: height - 96, width: 290, height: 10))
        ctx.fill(CGRect(x: 20, y: height - 118, width: 240, height: 10))
        ctx.fill(CGRect(x: 20, y: height - 140, width: 310, height: 10))

        return ctx.makeImage()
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
