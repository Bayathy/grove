import AppKit

#if DEBUG
/// 開発用: 専用のペーストボードに書き込み、履歴への取り込みとパネル表示を確かめる。利用者のクリップボードには触れない。
@MainActor
enum ClipboardSelfTest {
    static func run(imagePath: String) {
        let pb = NSPasteboard(name: NSPasteboard.Name("dev.local.groveclip.selftest"))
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
