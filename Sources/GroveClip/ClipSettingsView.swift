import AppKit
import ApplicationServices
import GroveKit
import SwiftUI

struct ClipSettingsView: View {
    let store: ClipboardStore
    @AppStorage(ClipboardStore.recordingKey) private var recording = true
    @AppStorage(ClipboardStore.limitKey) private var limit = 500
    @State private var trusted = AXIsProcessTrusted()
    @State private var confirmClear = false

    var body: some View {
        Form {
            Toggle("履歴を記録", isOn: $recording)
            LaunchAtLoginToggle()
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
            LabeledContent("履歴パネル") {
                Text(HotKeyCenter.Shortcut.clipboard.display)
                    .font(.body.monospaced())
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            }
            LabeledContent("履歴") {
                Button("ピン留め以外を消去…", role: .destructive) { confirmClear = true }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .scenePadding()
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
