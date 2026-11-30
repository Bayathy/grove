import AppKit
import ApplicationServices
import GroveCaptureCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let clipboard: ClipboardStore

    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("一般", systemImage: "gearshape") }
            RecordingSettings()
                .tabItem { Label("録画", systemImage: "record.circle") }
            ClipboardSettings(store: clipboard)
                .tabItem { Label("クリップボード", systemImage: "clipboard") }
            ShortcutSettings()
                .tabItem { Label("ショートカット", systemImage: "keyboard") }
        }
        .frame(width: 500)
        .scenePadding()
    }
}

private struct GeneralSettings: View {
    @AppStorage(PrefKey.saveDirectory) private var saveDirectory = ""
    @AppStorage(PrefKey.fileNamePattern) private var pattern = FileNaming.defaultPattern
    @AppStorage(PrefKey.afterCapture) private var afterCapture = AfterCaptureAction.showOverlay.rawValue
    @AppStorage(PrefKey.playSound) private var playSound = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            LabeledContent("保存先") {
                HStack {
                    Text(Preferences.saveDirectory.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Button("変更…") { chooseDirectory() }
                }
            }
            TextField("ファイル名", text: $pattern)
            LabeledContent("") {
                Text(FileNaming.name(pattern: pattern, date: .now, kind: "Screenshot", ext: "png"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Picker("キャプチャ後", selection: $afterCapture) {
                ForEach(AfterCaptureAction.allCases) { Text($0.label).tag($0.rawValue) }
            }
            Toggle("シャッター音", isOn: $playSound)
            Toggle("ログイン時に起動", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    do {
                        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
        }
        .formStyle(.grouped)
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = Preferences.saveDirectory
        if panel.runModal() == .OK, let url = panel.url {
            saveDirectory = url.path
        }
    }
}

private struct RecordingSettings: View {
    @AppStorage(PrefKey.recordFPS) private var fps = 60
    @AppStorage(PrefKey.showCursor) private var showCursor = true
    @AppStorage(PrefKey.highlightClicks) private var highlightClicks = true
    @AppStorage(PrefKey.recordMicrophone) private var microphone = false
    @AppStorage(PrefKey.recordSystemAudio) private var systemAudio = false

    var body: some View {
        Form {
            Picker("フレームレート", selection: $fps) {
                Text("30 fps").tag(30)
                Text("60 fps").tag(60)
            }
            .pickerStyle(.segmented)
            Toggle("カーソルを表示", isOn: $showCursor)
            Toggle("クリックを強調", isOn: $highlightClicks)
            Toggle("マイク音声", isOn: $microphone)
            Toggle("システム音声", isOn: $systemAudio)
        }
        .formStyle(.grouped)
    }
}

private struct ClipboardSettings: View {
    let store: ClipboardStore
    @AppStorage(ClipboardStore.recordingKey) private var recording = true
    @AppStorage(ClipboardStore.limitKey) private var limit = 500
    @State private var trusted = AXIsProcessTrusted()
    @State private var confirmClear = false

    var body: some View {
        Form {
            Toggle("履歴を記録", isOn: $recording)
            Picker("保存する件数", selection: $limit) {
                ForEach([100, 300, 500, 1000], id: \.self) { Text("\($0) 件").tag($0) }
            }
            .onChange(of: limit) { store.trim() }
            LabeledContent("自動貼り付け") {
                if trusted {
                    Label("有効", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("アクセシビリティを許可…") { requestAccessibility() }
                }
            }
            LabeledContent("履歴") {
                Button("ピン留め以外を消去…", role: .destructive) { confirmClear = true }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
        }
        .confirmationDialog("ピン留め以外の履歴を消去しますか？", isPresented: $confirmClear) {
            Button("消去", role: .destructive) {
                store.clearUnpinned()
            }
        }
    }

    private func requestAccessibility() {
        // kAXTrustedCheckOptionPrompt は可変グローバルなので、同じ値の文字列キーを使う
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        trusted = AXIsProcessTrustedWithOptions(options)
    }
}

private struct ShortcutSettings: View {
    private let rows: [(String, HotKeyCenter.Shortcut)] = [
        ("範囲をキャプチャ", .captureArea),
        ("ウィンドウをキャプチャ", .captureWindow),
        ("全画面をキャプチャ", .captureFullscreen),
        ("テキストを読み取る", .captureText),
        ("録画の開始・停止", .recordArea),
        ("クリップボード履歴", .clipboard),
    ]

    var body: some View {
        Form {
            ForEach(rows, id: \.0) { title, shortcut in
                LabeledContent(title) {
                    Text(shortcut.display)
                        .font(.body.monospaced())
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                }
            }
        }
        .formStyle(.grouped)
    }
}
