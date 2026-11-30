import AppKit
import GroveCaptureCore
import GroveKit
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("一般", systemImage: "gearshape") }
            RecordingSettings()
                .tabItem { Label("録画", systemImage: "record.circle") }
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
            LaunchAtLoginToggle()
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

private struct ShortcutSettings: View {
    private let rows: [(String, HotKeyCenter.Shortcut)] = [
        ("範囲をキャプチャ", .captureArea),
        ("ウィンドウをキャプチャ", .captureWindow),
        ("全画面をキャプチャ", .captureFullscreen),
        ("テキストを読み取る", .captureText),
        ("録画の開始・停止", .recordArea),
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
