import AppKit
import Carbon.HIToolbox
import GroveNoteCore
import Observation
import SwiftUI

/// メモパネルの UI 状態。パネル表示やオーバーレイ切り替えを SwiftUI と共有する。
@MainActor @Observable
final class NotePanelState {
    var isPinned: Bool
    var isSearchPresented = false
    var searchQuery = ""
    var selectedSearchID: UUID?
    /// エディタへフォーカスを戻す合図。
    var focusEditorToken = 0
    /// 検索欄へフォーカスを移す合図。
    var focusSearchToken = 0
    /// メモ切り替え・削除・復元でエディタ本文を同期し直す合図。
    var syncVersion = 0

    init(isPinned: Bool) {
        self.isPinned = isPinned
    }
}

/// Grove Note のフローティングパネル。
///
/// Clip と同じ非アクティブ化パネルなので、開いても前面アプリはアクティブのまま。
/// 打ち終えてもう一度ホットキーや Esc を押せば、フォーカスがそのまま元のアプリへ戻る。
@MainActor
final class NotePanelController: NSObject, NSWindowDelegate {
    nonisolated static let pinByDefaultKey = "notePinByDefault"
    private static let frameAutosaveName = "GroveNotePanel"
    private static let defaultSize = NSSize(width: 420, height: 520)

    let store: NoteStore
    let state: NotePanelState

    private let defaults: UserDefaults
    private let persistFrame: Bool
    private var panel: NotePanel?
    private weak var textView: NoteTextView?

    var window: NSPanel? { panel }
    var isVisible: Bool { panel?.isVisible == true }

    init(store: NoteStore, defaults: UserDefaults = .standard, persistFrame: Bool = true) {
        self.store = store
        self.defaults = defaults
        self.persistFrame = persistFrame
        defaults.register(defaults: [Self.pinByDefaultKey: true])
        self.state = NotePanelState(isPinned: defaults.bool(forKey: Self.pinByDefaultKey))
        super.init()
    }

    func toggle() {
        guard let panel, panel.isVisible else {
            show()
            return
        }
        // ピン留め解除中で他ウィンドウの背面に回っているときは、隠さず前面へ呼び戻す
        if !state.isPinned && !panel.isKeyWindow {
            show()
        } else {
            hide()
        }
    }

    func show() {
        store.ensureActiveNote()
        let panel = panel ?? makePanel()
        self.panel = panel
        applyPinBehavior(to: panel)
        state.isSearchPresented = false
        state.searchQuery = ""
        state.focusEditorToken += 1

        panel.makeKeyAndOrderFront(nil)
        if let textView {
            panel.makeFirstResponder(textView)
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        state.isSearchPresented = false
        state.searchQuery = ""
        panel.orderOut(nil)
    }

    func createAndShow() {
        createNewNote()
        show()
    }

    func setPinned(_ pinned: Bool) {
        state.isPinned = pinned
        if let panel {
            applyPinBehavior(to: panel)
        }
    }

    func togglePinned() {
        setPinned(!state.isPinned)
    }

    // MARK: - Note Commands

    func createNewNote() {
        store.createNote()
        state.isSearchPresented = false
        state.searchQuery = ""
        state.syncVersion += 1
        state.focusEditorToken += 1
    }

    func selectNote(_ id: UUID) {
        store.selectNote(id)
        state.isSearchPresented = false
        state.searchQuery = ""
        state.syncVersion += 1
        state.focusEditorToken += 1
    }

    func selectPreviousNote() {
        guard store.selectPreviousNote() != nil else { return }
        state.syncVersion += 1
        state.focusEditorToken += 1
    }

    func selectNextNote() {
        guard store.selectNextNote() != nil else { return }
        state.syncVersion += 1
        state.focusEditorToken += 1
    }

    func deleteActiveNote() {
        guard store.deleteActiveNote() != nil else { return }
        state.isSearchPresented = false
        state.searchQuery = ""
        state.syncVersion += 1
        state.focusEditorToken += 1
    }

    /// ⌘Z の振り分け: エディタに未取り消しの文字編集があれば文字を戻し、なければ直前に削除したメモを戻す。
    func handleUndo() -> Bool {
        if let undoManager = textView?.undoManager, undoManager.canUndo {
            undoManager.undo()
            return true
        }
        if store.undoDelete() != nil {
            state.syncVersion += 1
            state.focusEditorToken += 1
            return true
        }
        return false
    }

    func handleRedo() -> Bool {
        if let undoManager = textView?.undoManager, undoManager.canRedo {
            undoManager.redo()
            return true
        }
        return false
    }

    func toggleSearch() {
        if state.isSearchPresented {
            dismissSearch()
        } else {
            state.searchQuery = ""
            state.selectedSearchID = store.activeNoteID
            state.isSearchPresented = true
            state.focusSearchToken += 1
        }
    }

    func dismissSearch() {
        state.isSearchPresented = false
        state.searchQuery = ""
        state.focusEditorToken += 1
        if let textView {
            panel?.makeFirstResponder(textView)
        }
    }

    func handleEscape() {
        if state.isSearchPresented {
            dismissSearch()
        } else {
            hide()
        }
    }

    // MARK: - Panel Construction

    private func makePanel() -> NotePanel {
        let panel = NotePanel(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .resizable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.minSize = NSSize(width: 320, height: 320)
        panel.delegate = self
        panel.keyEquivalentHandler = { [weak self] event in
            self?.handleKeyEquivalent(event) ?? false
        }
        panel.escapeHandler = { [weak self] in
            self?.handleEscape()
        }

        let root = NotePanelView(
            store: store,
            state: state,
            onBodyChange: { [weak self] body in self?.store.updateActiveBody(body) },
            onEscape: { [weak self] in self?.handleEscape() },
            onNewNote: { [weak self] in self?.createNewNote() },
            onDeleteNote: { [weak self] in self?.deleteActiveNote() },
            onSelectNote: { [weak self] id in self?.selectNote(id) },
            onSelectPrevious: { [weak self] in self?.selectPreviousNote() },
            onSelectNext: { [weak self] in self?.selectNextNote() },
            onTogglePin: { [weak self] in self?.togglePinned() },
            onToggleSearch: { [weak self] in self?.toggleSearch() },
            onDismissSearch: { [weak self] in self?.dismissSearch() },
            onTextViewReady: { [weak self] view in self?.textView = view }
        )
        panel.contentView = NSHostingView(rootView: root)

        if persistFrame {
            if !panel.setFrameUsingName(Self.frameAutosaveName) {
                placeDefaultFrame(on: panel)
            }
            panel.setFrameAutosaveName(Self.frameAutosaveName)
        } else {
            placeDefaultFrame(on: panel)
        }

        applyPinBehavior(to: panel)
        return panel
    }

    private func placeDefaultFrame(on panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let size = Self.defaultSize
        let origin = CGPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2 + visible.height * 0.05
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
    }

    private func applyPinBehavior(to panel: NSPanel) {
        if state.isPinned {
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        } else {
            panel.level = .normal
            panel.collectionBehavior = []
        }
    }

    /// 非アクティブ化パネルはメインメニューが有効にならないため、⌘ 系の編集・移動コマンドをパネル側で直接受ける。
    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if mods == .command {
            switch chars {
            case "n":
                createNewNote()
                return true
            case "p":
                toggleSearch()
                return true
            case "[":
                guard !state.isSearchPresented else { return false }
                selectPreviousNote()
                return true
            case "]":
                guard !state.isSearchPresented else { return false }
                selectNextNote()
                return true
            case "z":
                if state.isSearchPresented {
                    return sendResponderAction(#selector(UndoManager.undo))
                }
                return handleUndo()
            case "c":
                return sendResponderAction(#selector(NSText.copy(_:)))
            case "v":
                return sendResponderAction(#selector(NSText.paste(_:)))
            case "x":
                return sendResponderAction(#selector(NSText.cut(_:)))
            case "a":
                return sendResponderAction(#selector(NSText.selectAll(_:)))
            default:
                break
            }

            if event.keyCode == UInt16(kVK_Delete) && !state.isSearchPresented {
                deleteActiveNote()
                return true
            }
        }

        if mods == [.command, .shift], chars == "z" {
            if state.isSearchPresented {
                return sendResponderAction(#selector(UndoManager.redo))
            }
            return handleRedo()
        }

        return false
    }

    private func sendResponderAction(_ selector: Selector) -> Bool {
        guard let responder = panel?.firstResponder else { return false }
        return responder.tryToPerform(selector, with: nil)
    }
}

/// 非アクティブのままキー入力を受け取れるフローティングパネル。
final class NotePanel: NSPanel {
    var keyEquivalentHandler: ((NSEvent) -> Bool)?
    var escapeHandler: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyEquivalentHandler?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        escapeHandler?()
    }
}
