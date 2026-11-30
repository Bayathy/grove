import AppKit
import ApplicationServices
import GroveKit
import SwiftUI

/// クリップボード履歴のフローティングパネル。
///
/// 非アクティブ化パネルなので、開いても前面アプリはアクティブのまま。
/// そのため選んだ項目を書き戻した直後に ⌘V を送れば、元のアプリへそのまま貼り付けられる。
@MainActor
final class ClipboardPanelController: NSObject, NSWindowDelegate {
    private let store: ClipboardStore
    private var panel: ClipboardPanel?
    private let state = ClipboardViewState()

    init(store: ClipboardStore) {
        self.store = store
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        isVisible ? close() : show()
    }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        state.reset()
        state.focusToken += 1
        // ポインタのある画面の、やや上寄りの中央に出す
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
        let size = panel.frame.size
        let visible = screen.visibleFrame
        let origin = CGPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2 + visible.height * 0.08
        )
        panel.setFrameOrigin(origin)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    func close() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        // 他をクリックしたら閉じる
        close()
    }

    private func makePanel() -> ClipboardPanel {
        let panel = ClipboardPanel(
            contentRect: CGRect(x: 0, y: 0, width: 780, height: 500),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        panel.delegate = self
        let root = ClipboardView(
            store: store, state: state,
            onPaste: { [weak self] entry, plain in self?.paste(entry, plainText: plain) },
            onCopy: { [weak self] entry in self?.copy(entry) },
            onClose: { [weak self] in self?.close() }
        )
        panel.contentView = NSHostingView(rootView: root)
        return panel
    }

    private func copy(_ entry: ClipEntry) {
        close()
        BannerPanel.shared.show(store.write(entry) ? "コピーしました" : "この項目の内容が見つかりません")
    }

    /// 書き戻して、アクセシビリティが許可されていれば ⌘V を送る。未許可ならコピーだけにする。
    private func paste(_ entry: ClipEntry, plainText: Bool) {
        close()
        guard store.write(entry, plainText: plainText) else {
            BannerPanel.shared.show("この項目の内容が見つかりません")
            return
        }
        guard AXIsProcessTrusted() else {
            BannerPanel.shared.show("コピーしました")
            return
        }
        Task {
            // パネルが消えてフォーカスが元のアプリに戻るのを待つ
            try? await Task.sleep(for: .milliseconds(60))
            Self.postCommandV()
        }
    }

    private static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cgAnnotatedSessionEventTap)
        up?.post(tap: .cgAnnotatedSessionEventTap)
    }
}

final class ClipboardPanel: NSPanel {
    // 検索欄に入力するためキーになる（アプリ自体はアクティブにならない）
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor @Observable
final class ClipboardViewState {
    enum Filter: String, CaseIterable, Identifiable {
        case all, text, link, image, files, pinned
        var id: Self { self }
        var label: String {
            switch self {
            case .all: "すべて"
            case .text: "テキスト"
            case .link: "リンク"
            case .image: "画像"
            case .files: "ファイル"
            case .pinned: "ピン留め"
            }
        }
        var symbol: String {
            switch self {
            case .all: "square.stack"
            case .text: "text.alignleft"
            case .link: "link"
            case .image: "photo"
            case .files: "doc"
            case .pinned: "pin"
            }
        }
    }

    var query = ""
    var filter: Filter = .all
    var selectedID: ClipEntry.ID?
    /// 表示のたびに検索欄へフォーカスを戻すための合図。
    var focusToken = 0

    func reset() {
        query = ""
        filter = .all
        selectedID = nil
    }
}
