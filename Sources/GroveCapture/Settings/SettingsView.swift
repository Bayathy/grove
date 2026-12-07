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
    @State private var hasScreenRecording = PermissionRequester.isGranted(PermissionRequester.screenRecordingKey)
    @State private var hasMicrophone = PermissionRequester.isGranted(PermissionRequester.microphoneKey)

    var body: some View {
        Form {
            Section {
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

            Section("権限") {
                permissionRow(title: "画面収録", key: PermissionRequester.screenRecordingKey, granted: hasScreenRecording)
                permissionRow(title: "マイク", key: PermissionRequester.microphoneKey, granted: hasMicrophone)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    @ViewBuilder
    private func permissionRow(title: String, key: String, granted: Bool) -> some View {
        LabeledContent(title) {
            if granted {
                Label("許可済み", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                HStack(spacing: 8) {
                    Text("未許可")
                        .foregroundStyle(.secondary)
                    Button("許可する") {
                        Task {
                            await PermissionRequester.request(key)
                            refreshPermissions()
                        }
                    }
                }
            }
        }
    }

    private func refreshPermissions() {
        hasScreenRecording = PermissionRequester.isGranted(PermissionRequester.screenRecordingKey)
        hasMicrophone = PermissionRequester.isGranted(PermissionRequester.microphoneKey)
        ToolStatusPublisher.republishActive()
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
    @State private var isSystemScreenshotEnabled = SystemScreenshotShortcuts.isAnyEnabled

    var body: some View {
        Form {
            Section {
                ForEach(GroveTool.capture.actions) { HotKeyRecorder(action: $0) }
            }
            Section {
                LabeledContent("macOS のスクリーンショット") {
                    HStack(spacing: 8) {
                        Text(isSystemScreenshotEnabled ? "有効" : "無効")
                            .foregroundStyle(.secondary)
                        if isSystemScreenshotEnabled {
                            Button("設定を開く") {
                                SystemScreenshotShortcuts.openSettings()
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refreshSystemShortcuts()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemShortcuts()
        }
    }

    private func refreshSystemShortcuts() {
        isSystemScreenshotEnabled = SystemScreenshotShortcuts.isAnyEnabled
    }
}
