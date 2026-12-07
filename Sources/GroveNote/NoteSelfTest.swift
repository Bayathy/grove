#if DEBUG
import AppKit
import GroveNoteCore

/// 開発用: 一時保存先でパネルを開き、実際の NSTextView（TextKit 2）経由の入力・装飾・メモ切り替え・
/// デバウンス保存・PNG スナップショットを証拠ディレクトリへ書き出して終了する。
@MainActor
enum NoteSelfTest {
    static func run(evidenceDir: String) {
        let suiteName = "dev.local.grovenote.selftest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let store = NoteStore(directory: NoteStore.defaultDirectory(), defaults: defaults)
        let panel = NotePanelController(store: store, defaults: defaults, persistFrame: false)

        Task { @MainActor in
            defer {
                defaults.removePersistentDomain(forName: suiteName)
            }

            let openStart = ContinuousClock.now
            panel.show()
            let openElapsed = openStart.duration(to: .now)
            let openMs = Double(openElapsed.components.seconds) * 1000
                + Double(openElapsed.components.attoseconds) / 1e15

            // SwiftUI が NSViewRepresentable（NoteTextView）を配置するまで待つ
            var textView: NoteTextView?
            for _ in 0 ..< 20 {
                if let found = findTextView(in: panel.window?.contentView) {
                    textView = found
                    break
                }
                try? await Task.sleep(for: .milliseconds(50))
            }

            guard let textView else {
                print("note-selftest: textView not found")
                fflush(stdout)
                NSApp.terminate(nil)
                return
            }

            let sample = """
            # Grove Note デモ

            **太字** と *斜体* と `inlineCode` と [Grove](https://example.com)

            - リスト項目と **強調**
            - [ ] 未完了のタスク
            - [x] 完了したタスク

            > 引用のサンプル行

            ```swift
            let note = "Grove Note"
            ```
            """

            textView.insertText(sample, replacementRange: NSRange(location: 0, length: 0))
            try? await Task.sleep(for: .milliseconds(100))

            let firstNoteID = store.activeNoteID
            let runs = textView.currentRuns
            let runKinds = runs.map(describe)
            let isTextKit2 = textView.textLayoutManager != nil

            // TextKit 2 の座標変換経由でチェックボックス（`[ ]`）をクリックし、反転→再クリックで戻ることも確かめる
            let checkboxToggled = verifyCheckboxClick(on: textView)

            // 2 件目のメモを作って入力し、前のメモ（1 件目）へ切り替え直す
            panel.createNewNote()
            try? await Task.sleep(for: .milliseconds(120))
            textView.insertText("# 2件目のメモ\n切り替えテスト", replacementRange: NSRange(location: 0, length: 0))
            try? await Task.sleep(for: .milliseconds(120))

            panel.selectPreviousNote()
            try? await Task.sleep(for: .milliseconds(150))
            let switchedBack = store.activeNoteID == firstNoteID && textView.string.contains("# Grove Note デモ")

            // 300ms デバウンスによる自動保存が完了するまで待つ
            try? await Task.sleep(for: .milliseconds(500))
            await store.waitForPendingSaves()

            let savedFiles = ((try? FileManager.default.contentsOfDirectory(
                at: store.directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? [])
                .filter { $0.pathExtension.lowercased() == "md" }
                .map(\.path)
                .sorted()

            // パネル内容の PNG スナップショットを証拠ディレクトリへ書き出す
            let evidenceURL = URL(fileURLWithPath: evidenceDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: evidenceURL, withIntermediateDirectories: true)
            let snapshotURL = evidenceURL.appendingPathComponent("note-panel.png")
            var snapshotBytes = 0
            if let contentView = panel.window?.contentView {
                contentView.layoutSubtreeIfNeeded()
                contentView.displayIfNeeded()
                if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
                    contentView.cacheDisplay(in: contentView.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: snapshotURL, options: .atomic)
                        snapshotBytes = png.count
                    }
                }
            }

            print(String(format: "note-selftest: openMs=%.1f textKit2=%@ checkboxToggled=%@ switchedBack=%@ noteCount=%d", openMs, "\(isTextKit2)", "\(checkboxToggled)", "\(switchedBack)", store.notes.count))
            print("note-selftest: runs=\(runKinds)")
            print("note-selftest: files=\(savedFiles)")
            print("note-selftest: snapshot=\(snapshotURL.path) bytes=\(snapshotBytes)")
            print("note-selftest: done")
            fflush(stdout)

            // ログの読み取りを待ってから静かに終了する
            try? await Task.sleep(for: .milliseconds(100))
            panel.hide()
            NSApp.terminate(nil)
        }
    }

    private static func verifyCheckboxClick(on textView: NoteTextView) -> Bool {
        textView.layoutSubtreeIfNeeded()
        guard let boxRun = textView.currentRuns.first(where: { $0.kind == .checkbox(checked: false) }),
              let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager,
              let loc = contentManager.location(contentManager.documentRange.location, offsetBy: boxRun.range.location + 1) else {
            return false
        }
        layoutManager.ensureLayout(for: layoutManager.documentRange)
        guard let fragment = layoutManager.textLayoutFragment(for: loc) else { return false }
        let paragraphStart = contentManager.offset(from: contentManager.documentRange.location, to: fragment.rangeInElement.location)
        let indexInParagraph = (boxRun.range.location + 1) - paragraphStart
        guard let line = fragment.textLineFragments.first(where: { NSLocationInRange(indexInParagraph, $0.characterRange) }) else {
            return false
        }
        let glyphPt = line.locationForCharacter(at: indexInParagraph)
        let viewPoint = NSPoint(
            x: textView.textContainerOrigin.x + fragment.layoutFragmentFrame.minX + line.typographicBounds.minX + glyphPt.x,
            y: textView.textContainerOrigin.y + fragment.layoutFragmentFrame.minY + line.typographicBounds.midY
        )
        guard let clickEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: textView.convert(viewPoint, to: nil),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: textView.window?.windowNumber ?? 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ) else {
            return false
        }
        textView.mouseDown(with: clickEvent)
        let toggledOn = textView.string.contains("- [x] 未完了のタスク")
        textView.mouseDown(with: clickEvent)
        let toggledBack = textView.string.contains("- [ ] 未完了のタスク")
        return toggledOn && toggledBack
    }

    private static func findTextView(in view: NSView?) -> NoteTextView? {
        guard let view else { return nil }
        if let tv = view as? NoteTextView { return tv }
        for sub in view.subviews {
            if let found = findTextView(in: sub) { return found }
        }
        return nil
    }

    private static func describe(_ run: MarkdownStyleRun) -> String {
        switch run.kind {
        case let .heading(level): "heading(\(level))"
        case .bold: "bold"
        case .italic: "italic"
        case .inlineCode: "inlineCode"
        case .codeBlock: "codeBlock"
        case .link: "link"
        case .listMarker: "listMarker"
        case let .checkbox(checked): "checkbox(\(checked))"
        case .quote: "quote"
        }
    }
}
#endif
