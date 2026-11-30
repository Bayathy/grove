#if DEBUG
import AppKit
import GroveCaptureCore

/// 開発用: エディタのキャンバスにアプリ内部から操作を流し、書き出し結果をファイルに残す。
/// OS へ入力を合成しないので、他のアプリに操作が漏れない。
@MainActor
enum EditorSelfTest {
    static func run(on controller: EditorWindowController, exportTo path: String) async {
        // SwiftUI が NSViewRepresentable を配置し終えるまで待つ
        try? await Task.sleep(for: .milliseconds(800))
        guard let window = controller.window, let canvas = findCanvas(in: window.contentView) else {
            print("selftest: canvas not found"); fflush(stdout); return
        }
        let model = controller.model
        let b = canvas.bounds
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: b.width * x, y: b.height * y) }

        model.tool = .arrow
        drag(canvas, from: p(0.30, 0.65), to: p(0.50, 0.45))
        model.tool = .rectangle
        model.color = EditorModel.palette[4]
        drag(canvas, from: p(0.33, 0.25), to: p(0.62, 0.36))
        model.tool = .highlight
        model.color = EditorModel.palette[2]
        drag(canvas, from: p(0.33, 0.48), to: p(0.55, 0.48))
        model.tool = .pixelate
        drag(canvas, from: p(0.32, 0.44), to: p(0.50, 0.52))
        model.tool = .step
        model.color = EditorModel.palette[0]
        click(canvas, at: p(0.70, 0.30))
        click(canvas, at: p(0.80, 0.30))
        // 選択ツールで矢印をつかんで右へ動かす
        model.tool = .select
        drag(canvas, from: p(0.40, 0.55), to: p(0.45, 0.55))

        try? await Task.sleep(for: .milliseconds(300))
        guard let data = await model.pngData() else { return }
        try? data.write(to: URL(fileURLWithPath: path))
        print("selftest: annotations=\(model.document.annotations.map(\.kind.rawValue)) selected=\(model.selectedID != nil)")
        fflush(stdout)
    }

    private static func findCanvas(in view: NSView?) -> CanvasView? {
        guard let view else { return nil }
        if let canvas = view as? CanvasView { return canvas }
        for sub in view.subviews { if let found = findCanvas(in: sub) { return found } }
        return nil
    }

    /// `view` 座標の点に合成マウスイベントを作る。
    static func event(_ type: NSEvent.EventType, _ view: NSView, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!
    }

    private static func drag(_ view: CanvasView, from a: CGPoint, to b: CGPoint) {
        view.mouseDown(with: event(.leftMouseDown, view, a))
        for i in 1...10 {
            let t = CGFloat(i) / 10
            view.mouseDragged(with: event(.leftMouseDragged, view, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)))
        }
        view.mouseUp(with: event(.leftMouseUp, view, b))
    }

    private static func click(_ view: CanvasView, at point: CGPoint) {
        view.mouseDown(with: event(.leftMouseDown, view, point))
        view.mouseUp(with: event(.leftMouseUp, view, point))
    }
}

/// 開発用: 合成画像を撮影済みの画面として範囲選択オーバーレイを出し、ドラッグ途中の状態で止めて自動で閉じる。
@MainActor
enum OverlaySelfTest {
    static func run(imagePath: String) {
        guard let screen = NSScreen.main,
              let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: imagePath) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        let frozen = FrozenDisplay(screen: screen, image: image)
        Task {
            let result = await SelectionSession.run(mode: .hybrid, frozen: [frozen])
            print("overlay-selftest: result=\(String(describing: result))"); fflush(stdout)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard let session = SelectionSession.current, let view = session.views.first(where: { $0.window?.screen == screen }) else { return }
            let b = view.bounds
            let a = CGPoint(x: b.width * 0.3, y: b.height * 0.25), z = CGPoint(x: b.width * 0.62, y: b.height * 0.6)
            view.mouseDown(with: EditorSelfTest.event(.leftMouseDown, view, a))
            view.mouseDragged(with: EditorSelfTest.event(.leftMouseDragged, view, z))
            print("overlay-selftest: ready"); fflush(stdout)
            try? await Task.sleep(for: .seconds(3))
            session.finish(nil)
        }
    }
}
#endif

#if DEBUG
/// 開発用: 専用のペーストボードに書き込み、履歴への取り込みとパネル表示を確かめる。利用者のクリップボードには触れない。
@MainActor
enum ClipboardSelfTest {
    static func run(imagePath: String) {
        let pb = NSPasteboard(name: NSPasteboard.Name("dev.local.grovecapture.selftest"))
        let store = ClipboardStore(pasteboard: pb)
        let panel = ClipboardPanelController(store: store)
        store.start()
        Task { @MainActor in
            await put(pb) { pb.setString("SELECT id, name FROM users\nWHERE created_at > now() - interval '7 days';", forType: .string) }
            await put(pb) { pb.setString("https://developer.apple.com/documentation/screencapturekit", forType: .string) }
            await put(pb) { pb.writeObjects([URL(fileURLWithPath: imagePath) as NSURL]) }
            await put(pb) {
                if let data = try? Data(contentsOf: URL(fileURLWithPath: imagePath)) { pb.setData(data, forType: .png) }
            }
            await put(pb) {
                pb.setString("secret-password", forType: .string)
                pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            }
            await put(pb) { pb.setString("短いメモ: 明日 10 時に打ち合わせ", forType: .string) }
            // 重複は先頭へ移るだけで増えない
            await put(pb) { pb.setString("https://developer.apple.com/documentation/screencapturekit", forType: .string) }
            try? await Task.sleep(for: .milliseconds(800))
            print("clipboard-selftest: kinds=\(store.entries.map(\.kind.rawValue)) count=\(store.entries.count) concealedSkipped=\(!store.entries.contains { $0.text == "secret-password" })")
            fflush(stdout)
            panel.show()
            try? await Task.sleep(for: .seconds(5))
            panel.close()
            print("clipboard-selftest: done"); fflush(stdout)
        }
    }

    /// 書き込んでから、ポーリング（0.5 秒）が拾うまで待つ。
    private static func put(_ pb: NSPasteboard, _ write: () -> Void) async {
        pb.clearContents()
        write()
        try? await Task.sleep(for: .milliseconds(700))
    }
}
#endif
