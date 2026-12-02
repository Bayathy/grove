import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 設定画面の 1 行。欄を押すと次に押したキーを記録する。
/// Esc で取り消し、Delete で無効化。記録の状態は HotKeyCenter が一つだけ持つ。
public struct HotKeyRecorder: View {
    let action: HotKeyAction
    @State private var center = HotKeyCenter.shared
    @State private var message: String?

    public init(action: HotKeyAction) {
        self.action = action
    }

    private var isRecording: Bool { center.recordingActionID == action.id }

    public var body: some View {
        let currentKey = center.key(for: action)
        return LabeledContent {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    Button(action: toggleRecording) {
                        Text(label(for: currentKey))
                            .font(.body.monospaced())
                            .foregroundStyle(isRecording || currentKey == nil ? .secondary : .primary)
                            .frame(minWidth: 96)
                    }
                    .buttonStyle(.bordered)
                    .tint(isRecording ? .accentColor : nil)

                    Button(action: resetToDefault) {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderless)
                    .help("既定に戻す（\(action.defaultKey.display)）")
                    .disabled(currentKey == action.defaultKey)
                }
                if let note = note(for: currentKey) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        } label: {
            Text(action.title)
        }
        .onChange(of: center.externalChangeCount) {
            message = nil
        }
        .onDisappear {
            if isRecording { center.stopRecording() }
        }
    }

    private func label(for key: HotKey?) -> String {
        if isRecording { return "キーを押す…" }
        return key?.display ?? "なし"
    }

    private func note(for currentKey: HotKey?) -> String? {
        if let message { return message }
        // 移行直後や他アプリ側からの変更で、保存済みのキー自体が衝突している状態も即座に見せる
        if let currentKey, let other = center.conflict(for: currentKey, excluding: action) {
            return Self.conflictMessage(for: other, currentTool: center.tool)
        }
        if center.failedActionIDs.contains(action.id) { return "登録できませんでした" }
        return nil
    }

    private func toggleRecording() {
        message = nil
        if isRecording {
            center.stopRecording()
        } else {
            center.startRecording(action, onKeyDown: handle)
        }
    }

    private func resetToDefault() {
        message = nil
        if let other = center.resetToDefault(action) {
            message = Self.resetConflictMessage(defaultKey: action.defaultKey, conflict: other, currentTool: center.tool)
        }
    }

    private func handle(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(HotKey.relevantModifiers)
        let keyCode = Int(event.keyCode)

        if modifiers.isEmpty, keyCode == kVK_Escape {
            message = nil
            center.stopRecording()
            return
        }
        if modifiers.isEmpty, keyCode == kVK_Delete || keyCode == kVK_ForwardDelete {
            message = nil
            center.stopRecording()
            center.setKey(nil, for: action)
            return
        }

        let key = HotKey(keyCode: keyCode, modifiers: modifiers)
        guard key.isValid else {
            message = "⌃ か ⌥ と組み合わせてください"
            return
        }
        if let other = center.conflict(for: key, excluding: action) {
            message = Self.conflictMessage(for: other, currentTool: center.tool)
            return
        }
        message = nil
        center.stopRecording()
        center.setKey(key, for: action)
    }

    static func conflictMessage(for conflict: (tool: GroveTool, action: HotKeyAction), currentTool: GroveTool?) -> String {
        if conflict.tool == currentTool {
            return "「\(conflict.action.title)」と同じキーです"
        }
        return "\(conflict.tool.displayName) の「\(conflict.action.title)」と同じキーです"
    }

    static func resetConflictMessage(
        defaultKey: HotKey,
        conflict: (tool: GroveTool, action: HotKeyAction),
        currentTool: GroveTool?
    ) -> String {
        if conflict.tool == currentTool {
            return "既定の \(defaultKey.display) は「\(conflict.action.title)」が使っています"
        }
        return "既定の \(defaultKey.display) は \(conflict.tool.displayName) の「\(conflict.action.title)」が使っています"
    }
}
