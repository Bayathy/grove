import AppKit
import GroveCaptureCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    let model: EditorModel
    private let store: CaptureStore
    private let onClose: (EditorWindowController) -> Void

    init(model: EditorModel, store: CaptureStore, onClose: @escaping (EditorWindowController) -> Void) {
        self.model = model
        self.store = store
        self.onClose = onClose
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = CGSize(width: 860, height: 540)
        window.isReleasedWhenClosed = false
        window.title = "Grove Capture"
        window.setFrameAutosaveName("GroveCaptureEditor")
        super.init(window: window)
        window.delegate = self

        let view = EditorView(
            model: model,
            onCopy: { [weak self] in self?.copy() },
            onSave: { [weak self] in self?.save() },
            onSaveAs: { [weak self] in self?.saveAs() },
            onDone: { [weak self] in self?.done() }
        )
        window.contentView = NSHostingView(rootView: view)
        if window.frame.origin == .zero { window.center() }
    }

    required init?(coder: NSCoder) { fatalError() }

    func present() {
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onClose(self)
    }

    private func copy() {
        model.commitPendingEdits?()
        Task {
            guard let data = await model.pngData() else { return }
            let pb = NSPasteboard.general
            pb.clearContents()
            let item = NSPasteboardItem()
            item.setData(data, forType: .png)
            pb.writeObjects([item])
            showToast("コピーしました")
        }
    }

    private func save() {
        model.commitPendingEdits?()
        Task {
            guard let data = await model.pngData() else { return }
            let name = Preferences.fileName(kind: "Screenshot", ext: "png")
            let url = FileNaming.uniqueURL(in: Preferences.saveDirectory, fileName: name)
            if write(data, to: url) { showToast("\(url.lastPathComponent) を保存しました") }
        }
    }

    private func saveAs() {
        guard let window else { return }
        model.commitPendingEdits?()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.directoryURL = Preferences.saveDirectory
        panel.nameFieldStringValue = Preferences.fileName(kind: "Screenshot", ext: "png")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                guard let self, let data = await self.model.pngData() else { return }
                if self.write(data, to: url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    @discardableResult
    private func write(_ data: Data, to url: URL) -> Bool {
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            if let window { NSAlert(error: error).beginSheetModal(for: window) }
            return false
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { model.toast = text }
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if model.toast == text { withAnimation(.easeOut(duration: 0.25)) { model.toast = nil } }
        }
    }

    /// 編集結果を履歴の項目に反映して閉じる。
    private func done() {
        model.commitPendingEdits?()
        Task {
            guard let image = await model.renderFull() else { return close() }
            let replaced: Bool = if let id = model.captureID {
                await store.replaceImage(of: id, with: image, document: model.document)
            } else {
                false
            }
            // 元の項目が履歴から押し出されていた場合も、編集結果を捨てずに新しい項目として残す
            // 元画像で項目を作り直してから置き換えるので、再編集の元画像と編集内容も保たれる
            if !replaced, let item = await store.addImage(model.source, pointScale: model.document.pointScale) {
                _ = await store.replaceImage(of: item.id, with: image, document: model.document)
            }
            close()
        }
    }
}
