import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// ローカルのキー押下を同時に 1 件だけ監視する記録セッション。
/// 各ツールの `HotKeyCenter`（Carbon 登録の一時解除を伴う）と、
/// ダッシュボードからの `HotKeyStore` 直接編集でキー捕捉の仕組みを共有する。
@MainActor @Observable
public final class HotKeyRecordingSession {
    public struct Target: Hashable, Sendable {
        public let bundleID: String
        public let actionID: String

        public init(bundleID: String, actionID: String) {
            self.bundleID = bundleID
            self.actionID = actionID
        }

        public init(tool: GroveTool, action: HotKeyAction) {
            self.bundleID = tool.bundleID
            self.actionID = action.id
        }
    }

    public private(set) var activeTarget: Target?

    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var onStop: (() -> Void)?

    public init() {}

    public func isRecording(_ target: Target) -> Bool {
        activeTarget == target
    }

    /// 指定した操作のキー記録を始める。ほかの操作を記録中ならそちらを止める。
    /// アプリやウィンドウが前面から外れたら自動で記録を終了する。
    public func start(
        _ target: Target,
        onKeyDown: @escaping (NSEvent) -> Void,
        onStop: (() -> Void)? = nil
    ) {
        stop()
        activeTarget = target
        self.onStop = onStop
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            onKeyDown(event)
            return nil
        }
        let center = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            })
        }
    }

    public func stop() {
        guard activeTarget != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        activeTarget = nil
        let callback = onStop
        onStop = nil
        callback?()
    }
}

/// 記録中に受け取ったキー入力の判定結果。
enum HotKeyKeyDownOutcome: Equatable {
    case cancelled
    case cleared
    case rejected(String)
    case accepted(HotKey)
}

/// ショートカットの記録コントロール。欄を押すと次に押したキーを記録する。
/// Esc で取り消し、Delete で無効化。
/// 各ツールの設定画面では `HotKeyCenter` 経由で、ダッシュボードでは任意の `(tool, action)` を `HotKeyStore` 経由で編集する。
public struct HotKeyRecorder: View {
    private enum Backend {
        case center(HotKeyCenter)
        case store(
            tool: GroveTool,
            store: HotKeyStore,
            session: HotKeyRecordingSession,
            revision: Int,
            isFailed: Bool,
            onChanged: (() -> Void)?
        )
    }

    private let action: HotKeyAction
    private let backend: Backend
    private let showsLabel: Bool
    private let inlineNote: Bool

    @State private var message: String?

    /// 実行中ツールの操作を `HotKeyCenter.shared` 経由で編集する（各ツールの設定画面向け）。
    public init(action: HotKeyAction) {
        self.action = action
        self.backend = .center(.shared)
        self.showsLabel = true
        self.inlineNote = false
    }

    /// 任意の `(tool, action)` を `HotKeyStore` 経由で直接編集する（ダッシュボード向け）。
    /// Carbon のグローバル登録は行わず、共有スイートの書き換えと分散通知だけを行う。
    public init(
        tool: GroveTool,
        action: HotKeyAction,
        store: HotKeyStore = .shared,
        session: HotKeyRecordingSession,
        revision: Int = 0,
        isFailed: Bool = false,
        showsLabel: Bool = false,
        inlineNote: Bool = false,
        onChanged: (() -> Void)? = nil
    ) {
        self.action = action
        self.backend = .store(
            tool: tool,
            store: store,
            session: session,
            revision: revision,
            isFailed: isFailed,
            onChanged: onChanged
        )
        self.showsLabel = showsLabel
        self.inlineNote = inlineNote
    }

    private var isRecording: Bool {
        switch backend {
        case .center(let center):
            center.recordingActionID == action.id
        case .store(let tool, _, let session, _, _, _):
            session.isRecording(.init(tool: tool, action: action))
        }
    }

    private var targetTool: GroveTool? {
        switch backend {
        case .center(let center): center.tool
        case .store(let tool, _, _, _, _, _): tool
        }
    }

    private var externalChangeToken: Int {
        switch backend {
        case .center(let center): center.externalChangeCount
        case .store(_, _, _, let revision, _, _): revision
        }
    }

    private var isFailed: Bool {
        switch backend {
        case .center(let center): center.failedActionIDs.contains(action.id)
        case .store(_, _, _, _, let isFailed, _): isFailed
        }
    }

    public var body: some View {
        let currentKey = currentKeyValue()
        let existingConflict = currentKey.flatMap { conflict(for: $0) }
        let noteText = note(existingConflict: existingConflict)
        let hasConflict = existingConflict != nil

        Group {
            if showsLabel {
                LabeledContent {
                    recorderContent(currentKey: currentKey, hasConflict: hasConflict, noteText: noteText)
                } label: {
                    Text(action.title)
                }
            } else {
                recorderContent(currentKey: currentKey, hasConflict: hasConflict, noteText: noteText)
            }
        }
        .onChange(of: externalChangeToken) {
            message = nil
        }
        .onDisappear {
            if isRecording { stopRecording() }
        }
    }

    @ViewBuilder
    private func recorderContent(currentKey: HotKey?, hasConflict: Bool, noteText: String?) -> some View {
        if inlineNote {
            HStack(alignment: .center, spacing: 8) {
                controlRow(currentKey: currentKey, hasConflict: hasConflict)
                if let noteText {
                    Text(noteText)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            VStack(alignment: .trailing, spacing: 4) {
                controlRow(currentKey: currentKey, hasConflict: hasConflict)
                if let noteText {
                    Text(noteText)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func controlRow(currentKey: HotKey?, hasConflict: Bool) -> some View {
        HStack(spacing: 6) {
            Button(action: toggleRecording) {
                Text(label(for: currentKey))
                    .font(.body.monospaced())
                    .foregroundStyle(keyForegroundStyle(currentKey: currentKey, hasConflict: hasConflict))
                    .frame(minWidth: inlineNote ? 84 : 96)
            }
            .buttonStyle(.bordered)
            .tint(buttonTint(hasConflict: hasConflict))

            Button(action: resetToDefault) {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(.borderless)
            .help("既定に戻す（\(action.defaultKey.display)）")
            .disabled(currentKey == action.defaultKey)
        }
    }

    private func keyForegroundStyle(currentKey: HotKey?, hasConflict: Bool) -> AnyShapeStyle {
        if isRecording { return AnyShapeStyle(.secondary) }
        if hasConflict { return AnyShapeStyle(.red) }
        if currentKey == nil { return AnyShapeStyle(.secondary) }
        return AnyShapeStyle(.primary)
    }

    private func buttonTint(hasConflict: Bool) -> Color? {
        if isRecording { return .accentColor }
        if hasConflict { return .red }
        return nil
    }

    private func label(for key: HotKey?) -> String {
        if isRecording { return "キーを押す…" }
        return key?.display ?? "なし"
    }

    private func note(existingConflict: (tool: GroveTool, action: HotKeyAction)?) -> String? {
        if let message { return message }
        // 移行直後や他アプリ側からの変更で、保存済みのキー自体が衝突している状態も即座に見せる
        if let existingConflict {
            return Self.conflictMessage(for: existingConflict, currentTool: targetTool)
        }
        if isFailed { return "登録できませんでした" }
        return nil
    }

    private func currentKeyValue() -> HotKey? {
        switch backend {
        case .center(let center):
            return center.key(for: action)
        case .store(let tool, let store, _, let revision, _, _):
            _ = revision
            return store.key(for: action, in: tool)
        }
    }

    private func conflict(for key: HotKey) -> (tool: GroveTool, action: HotKeyAction)? {
        switch backend {
        case .center(let center):
            center.conflict(for: key, excluding: action)
        case .store(let tool, let store, _, _, _, _):
            store.conflict(for: key, excluding: action, in: tool)
        }
    }

    private func setKey(_ key: HotKey?) {
        switch backend {
        case .center(let center):
            center.setKey(key, for: action)
        case .store(let tool, let store, _, _, _, let onChanged):
            store.setKey(key, for: action, in: tool)
            onChanged?()
        }
    }

    private func toggleRecording() {
        message = nil
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        switch backend {
        case .center(let center):
            center.startRecording(action, onKeyDown: handle)
        case .store(let tool, _, let session, _, _, _):
            session.start(.init(tool: tool, action: action), onKeyDown: handle)
        }
    }

    private func stopRecording() {
        switch backend {
        case .center(let center):
            center.stopRecording()
        case .store(_, _, let session, _, _, _):
            session.stop()
        }
    }

    private func resetToDefault() {
        message = nil
        let other: (tool: GroveTool, action: HotKeyAction)?
        switch backend {
        case .center(let center):
            other = center.resetToDefault(action)
        case .store(let tool, let store, _, _, _, let onChanged):
            other = store.resetToDefault(action, in: tool)
            if other == nil { onChanged?() }
        }
        if let other {
            message = Self.resetConflictMessage(defaultKey: action.defaultKey, conflict: other, currentTool: targetTool)
        }
    }

    private func handle(_ event: NSEvent) {
        let outcome = Self.evaluateKeyDown(
            keyCode: Int(event.keyCode),
            modifiers: event.modifierFlags,
            currentTool: targetTool,
            conflict: conflict(for:)
        )
        switch outcome {
        case .cancelled:
            message = nil
            stopRecording()
        case .cleared:
            message = nil
            stopRecording()
            setKey(nil)
        case .rejected(let errorMessage):
            message = errorMessage
        case .accepted(let key):
            message = nil
            stopRecording()
            setKey(key)
        }
    }

    /// 記録中のキー押下を判定する純粋ロジック。HotKeyCenter 経由でも HotKeyStore 直接編集でも同じ規則を使う。
    static func evaluateKeyDown(
        keyCode: Int,
        modifiers: NSEvent.ModifierFlags,
        currentTool: GroveTool?,
        conflict: (HotKey) -> (tool: GroveTool, action: HotKeyAction)?
    ) -> HotKeyKeyDownOutcome {
        let relevant = modifiers.intersection(HotKey.relevantModifiers)
        if relevant.isEmpty, keyCode == kVK_Escape {
            return .cancelled
        }
        if relevant.isEmpty, keyCode == kVK_Delete || keyCode == kVK_ForwardDelete {
            return .cleared
        }

        let key = HotKey(keyCode: keyCode, modifiers: relevant)
        guard key.isValid else {
            return .rejected("⌃ か ⌥ と組み合わせてください")
        }
        if let other = conflict(key) {
            return .rejected(conflictMessage(for: other, currentTool: currentTool))
        }
        return .accepted(key)
    }

    public static func conflictMessage(for conflict: (tool: GroveTool, action: HotKeyAction), currentTool: GroveTool?) -> String {
        if conflict.tool == currentTool {
            return "「\(conflict.action.title)」と同じキーです"
        }
        return "\(conflict.tool.displayName) の「\(conflict.action.title)」と同じキーです"
    }

    public static func resetConflictMessage(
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
