import AppKit
import AVFoundation
import GroveCaptureCore
import GroveKit
import SwiftUI

@main
struct GroveCaptureApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var hub = HubPresence.shared

    var body: some Scene {
        // Grove 起動中は自分のアイコンを隠すが、録画中だけは一押しで停止できるよう表示を残す
        let showsMenuBarIcon = !hub.isRunning || delegate.app.recordingState != .idle
        MenuBarExtra(isInserted: .constant(showsMenuBarIcon)) {
            MenuContent(app: delegate.app)
        } label: {
            MenuBarLabel(state: delegate.app.recordingState)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let app: AppModel
    private var statusPublisher: ToolStatusPublisher?
    private var isLaunched = false
    private var pendingURLs: [URL] = []

    override init() {
        // 設定や履歴を読む前に、旧名 BetterSS のデータを移しておく
        LegacyMigration.runForCurrentApp(rules: .groveCapture, fallbackID: "dev.local.grovecapture")
        app = AppModel()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Preferences.registerDefaults()
        NSApp.setActivationPolicy(.accessory)
        app.registerHotKeys()
        let publisher = ToolStatusPublisher {
            [
                "screenRecording": CGPreflightScreenCaptureAccess(),
                "microphone": AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            ]
        }
        statusPublisher = publisher
        publisher.start()
        isLaunched = true
        if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs.removeAll()
            handleURLs(urls)
        }
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let path = env["GROVE_CAPTURE_OVERLAY_SELFTEST"] {
            OverlaySelfTest.run(imagePath: path)
        } else if let path = env["GROVE_CAPTURE_DEMO_IMAGE"] {
            openDemo(path)
        }
        #endif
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
        GroveTool.capture.handleActionURLs(urls, extraHandlers: [
            ToolMenuAction.openImageFile.id: { [weak self] in self?.app.openImageFile() },
            ToolMenuAction.openCapturesFolder.id: { [weak self] in self?.app.openCapturesFolder() },
        ])
    }

    #if DEBUG
    /// 権限なしで編集画面を確かめるための入口（開発用）。
    private func openDemo(_ path: String) {
        let url = URL(fileURLWithPath: path)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        Task {
            if let item = await app.store.addImage(image, pointScale: 2) {
                app.quickAccess.show(item)
                if ProcessInfo.processInfo.environment["GROVE_CAPTURE_DEMO_EDITOR"] != nil {
                    app.openEditor(for: item.id)
                }
            }
        }
    }
    #endif
}

private struct MenuBarLabel: View {
    let state: AppModel.RecordingState

    var body: some View {
        switch state {
        case .recording(let since):
            // Text(timerInterval:) はシステムが更新するので、自前のタイマーを回さない
            HStack(spacing: 4) {
                Image(systemName: "stop.circle.fill")
                Text(timerInterval: since...Date.distantFuture, countsDown: false)
                    .monospacedDigit()
            }
        case .finishing, .preparing:
            Image(systemName: "record.circle")
        case .idle:
            Image(systemName: "camera.viewfinder")
        }
    }
}

private struct MenuContent: View {
    let app: AppModel
    private let hotKeys = HotKeyCenter.shared
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if case .recording = app.recordingState {
            Button("録画を停止") { app.stopRecording() }
                .keyboardShortcut(hotKeys.key(for: .recordArea)?.keyboardShortcut)
            Divider()
        }

        Button("範囲をキャプチャ") { app.captureArea() }
            .keyboardShortcut(hotKeys.key(for: .captureArea)?.keyboardShortcut)
        Button("ウィンドウをキャプチャ") { app.captureWindow() }
            .keyboardShortcut(hotKeys.key(for: .captureWindow)?.keyboardShortcut)
        Button("全画面をキャプチャ") { app.captureFullscreen() }
            .keyboardShortcut(hotKeys.key(for: .captureFullscreen)?.keyboardShortcut)
        Button("テキストを読み取る") { app.captureText() }
            .keyboardShortcut(hotKeys.key(for: .captureText)?.keyboardShortcut)

        Divider()

        if app.recordingState == .idle {
            Button("画面を録画") { app.toggleRecording() }
                .keyboardShortcut(hotKeys.key(for: .recordArea)?.keyboardShortcut)
        }

        Divider()

        Button("画像を開いて編集…") { app.openImageFile() }

        if !app.store.items.isEmpty {
            Menu("最近のキャプチャ") {
                ForEach(app.store.items) { item in
                    Button {
                        if item.kind == .image { app.openEditor(for: item.id) } else { NSWorkspace.shared.open(item.fileURL) }
                    } label: {
                        Label {
                            Text(item.date, format: .dateTime.hour().minute().second())
                        } icon: {
                            Image(nsImage: menuThumbnail(item.thumbnail))
                        }
                    }
                }
            }
        }

        Divider()

        Button("設定…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Grove Capture を終了") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func menuThumbnail(_ image: NSImage) -> NSImage {
        let target = NSSize(width: 32, height: 20)
        return NSImage(size: target, flipped: false) { rect in
            let size = image.size
            let scale = min(rect.width / size.width, rect.height / size.height)
            let w = size.width * scale, h = size.height * scale
            image.draw(in: CGRect(x: (rect.width - w) / 2, y: (rect.height - h) / 2, width: w, height: h))
            return true
        }
    }
}

extension LegacyMigration.Rules {
    /// 撮影まわりの設定とエディタのウィンドウ位置を引き継ぐ。クリップボードは Grove Clip が引き継ぐ。
    static let groveCapture = Self(
        excludedKeys: ["clipboardRecording", "clipboardLimit"],
        renamedKeys: ["NSWindow Frame BetterSSEditor": "NSWindow Frame GroveCaptureEditor"],
        legacyDefaultValues: ["fileNamePattern": "BetterSS {date} {time}"],
        removesLegacyCaches: true
    )
}
