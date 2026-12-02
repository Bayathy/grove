import Foundation
import Testing
@testable import GroveNoteCore

// MARK: - Title Extraction

@Suite struct NoteTitleTests {
    @Test func extractsFirstNonEmptyLineStrippingHashesAndSpaces() {
        #expect(Note(body: "# 今日のメモ\n本文").title == "今日のメモ")
        #expect(Note(body: "###   見出しレベル3  \n次行").title == "見出しレベル3")
        #expect(Note(body: "\n\n   \n## 空行のあと").title == "空行のあと")
        #expect(Note(body: "  普通の1行目  \n2行目").title == "普通の1行目")
    }

    @Test func fallsBackToUntitledWhenEmptyOrHashesOnly() {
        #expect(Note(body: "").title == "新規メモ")
        #expect(Note(body: "   \n\t\n").title == "新規メモ")
        #expect(Note(body: "###   ").title == "新規メモ")
    }

    @Test func extractsSnippetFromSecondNonEmptyLine() {
        #expect(Note(body: "# 題名\n\n2行目の本文\n3行目").snippet == "2行目の本文")
        #expect(Note(body: "# 題名だけ").snippet == "")
    }
}

// MARK: - NoteStore

/// 複数の書き込み呼び出し回数をスレッド安全に数えるための小さなカウンタ。
private final class WriteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    private var _writtenURLs: [URL] = []

    var count: Int { lock.withLock { _count } }
    var writtenURLs: [URL] { lock.withLock { _writtenURLs } }

    func record(_ url: URL) {
        lock.withLock {
            _count += 1
            _writtenURLs.append(url)
        }
    }
}

@MainActor @Suite struct NoteStoreTests {
    private struct Fixture {
        let dir: URL
        let defaultsName: String
        let defaults: UserDefaults

        init() throws {
            dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("grove-note-test-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defaultsName = "test.grovenote.\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: defaultsName)!
        }

        func cleanUp() {
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: dir)
        }
    }

    @Test func debounceCoalescesRapidEditsIntoOneAtomicWrite() async throws {
        let f = try Fixture()
        defer { f.cleanUp() }

        let counter = WriteCounter()
        let store = NoteStore(
            directory: f.dir,
            defaults: f.defaults,
            debounceDuration: .milliseconds(80),
            writeHandler: { data, url in
                counter.record(url)
                try data.write(to: url, options: .atomic)
            }
        )

        let note = store.createNote(body: "1", scheduleWrite: true)
        store.updateBody("12", for: note.id)
        store.updateBody("123", for: note.id)
        store.updateBody("# 最終の内容\n本文", for: note.id)

        // デバウンス時間内は書き込まれない
        #expect(counter.count == 0)

        await store.waitForPendingSaves()

        // 4 回の変更が 1 回の原子的書き込みにまとまる
        #expect(counter.count == 1)
        let saved = try String(contentsOf: store.fileURL(for: note.id), encoding: .utf8)
        #expect(saved == "# 最終の内容\n本文")
    }

    @Test func listsNotesSortedByModificationDateDescending() throws {
        let f = try Fixture()
        defer { f.cleanUp() }

        let idOld = UUID()
        let idMid = UUID()
        let idNew = UUID()

        try writeNote(id: idOld, body: "# 古いメモ", mtime: Date(timeIntervalSince1970: 1_700_000_000), in: f.dir)
        try writeNote(id: idNew, body: "# 新しいメモ", mtime: Date(timeIntervalSince1970: 1_700_000_200), in: f.dir)
        try writeNote(id: idMid, body: "# 中間のメモ", mtime: Date(timeIntervalSince1970: 1_700_000_100), in: f.dir)
        // UUID でないファイルや .md 以外は無視する
        try Data("ignore".utf8).write(to: f.dir.appendingPathComponent("notes.txt"))
        try Data("ignore".utf8).write(to: f.dir.appendingPathComponent("not-a-uuid.md"))

        let store = NoteStore(directory: f.dir, defaults: f.defaults)
        #expect(store.notes.map(\.id) == [idNew, idMid, idOld])
        #expect(store.activeNoteID == idNew)
    }

    @Test func remembersLastOpenedNoteAcrossRestarts() throws {
        let f = try Fixture()
        defer { f.cleanUp() }

        let id1 = UUID()
        let id2 = UUID()
        try writeNote(id: id1, body: "# 1", mtime: Date(timeIntervalSince1970: 1_700_000_000), in: f.dir)
        try writeNote(id: id2, body: "# 2", mtime: Date(timeIntervalSince1970: 1_700_000_100), in: f.dir)

        let store1 = NoteStore(directory: f.dir, defaults: f.defaults)
        #expect(store1.activeNoteID == id2)
        store1.selectNote(id1)

        // 再起動を模して新しく NoteStore を作ると、前回開いていた id1 に戻る
        let store2 = NoteStore(directory: f.dir, defaults: f.defaults)
        #expect(store2.activeNoteID == id1)
    }

    @Test func deleteMovesToUndoSlotAndUndoRestoresFileAndOrder() async throws {
        let f = try Fixture()
        defer { f.cleanUp() }

        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let store = NoteStore(directory: f.dir, defaults: f.defaults, debounceDuration: .milliseconds(40), now: {
            defer { clock = clock.addingTimeInterval(10) }
            return clock
        })

        let first = store.createNote(body: "# 1件目")
        let second = store.createNote(body: "# 2件目")
        await store.waitForPendingSaves()

        #expect(store.notes.map(\.id) == [second.id, first.id])
        #expect(store.activeNoteID == second.id)

        // 削除するとファイルも消え、隣のメモへ切り替わる
        let deleted = store.deleteActiveNote()
        #expect(deleted?.id == second.id)
        #expect(store.canUndoDelete)
        #expect(store.activeNoteID == first.id)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL(for: second.id).path))

        // ⌘Z 相当の取り消しでファイル・本文・並び順が戻る
        let restored = store.undoDelete()
        #expect(restored?.id == second.id)
        #expect(!store.canUndoDelete)
        #expect(store.activeNoteID == second.id)
        #expect(store.notes.map(\.id) == [second.id, first.id])
        #expect(try String(contentsOf: store.fileURL(for: second.id), encoding: .utf8) == "# 2件目")
    }

    @Test func deleteCancelsInFlightDebouncedSave() async throws {
        let f = try Fixture()
        defer { f.cleanUp() }

        let store = NoteStore(directory: f.dir, defaults: f.defaults, debounceDuration: .milliseconds(80))
        let note = store.createNote(body: "# すぐ消すメモ")
        store.deleteNote(note.id)

        try? await Task.sleep(for: .milliseconds(150))
        // 削除後に遅延保存が走ってファイルが復活していないこと
        #expect(!FileManager.default.fileExists(atPath: store.fileURL(for: note.id).path))
    }

    @Test func navigatesPreviousAndNextByRecencyAndSearchesTitleAndBody() throws {
        let f = try Fixture()
        defer { f.cleanUp() }

        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let store = NoteStore(directory: f.dir, defaults: f.defaults, now: {
            defer { clock = clock.addingTimeInterval(10) }
            return clock
        })

        let n1 = store.createNote(body: "# 買い物\n牛乳とパン", scheduleWrite: false)
        let n2 = store.createNote(body: "# 設計メモ\nSwift 6 の話", scheduleWrite: false)
        let n3 = store.createNote(body: "# 議事録\n牛乳の件を確認", scheduleWrite: false)

        // 新しい順: [n3, n2, n1]、現在 n3
        #expect(store.activeNoteID == n3.id)
        #expect(store.selectPreviousNote()?.id == n2.id)
        #expect(store.selectPreviousNote()?.id == n1.id)
        #expect(store.selectPreviousNote() == nil)
        #expect(store.selectNextNote()?.id == n2.id)

        // 検索: 題名にも本文にもヒット
        #expect(store.search(query: "設計").map(\.id) == [n2.id])
        #expect(store.search(query: "牛乳").map(\.id) == [n3.id, n1.id])
    }

    @Test func loadsOneThousandNotesQuickly() throws {
        let f = try Fixture()
        defer { f.cleanUp() }

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0 ..< 1000 {
            try writeNote(
                id: UUID(),
                body: "# メモ \(i)\n- [ ] 項目 \(i)",
                mtime: base.addingTimeInterval(Double(i)),
                in: f.dir
            )
        }

        let start = ContinuousClock.now
        let store = NoteStore(directory: f.dir, defaults: f.defaults)
        let elapsed = start.duration(to: .now)
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15

        #expect(store.notes.count == 1000)
        #expect(store.notes.first?.title == "メモ 999")
        #expect(store.notes.last?.title == "メモ 0")
        // 計画書の性能目標（1,000 件で 100ms 以内）に対して十分な余裕を見て監視する
        #expect(ms < 1000, "1000 notes load took \(ms)ms")
    }

    private func writeNote(id: UUID, body: String, mtime: Date, in dir: URL) throws {
        let url = dir.appendingPathComponent("\(id.uuidString).md")
        try Data(body.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
    }
}

// MARK: - MarkdownStyler

@Suite struct MarkdownStylerTests {
    private func substring(_ text: String, _ range: NSRange) -> String {
        (text as NSString).substring(with: range)
    }

    @Test func stylesEverySupportedKind() throws {
        let sample = """
        # 見出し1
        ## 見出し2
        **太字** と *斜体* と `code` と [Grove](https://example.com)
        - 箇条書き
        1. 番号付き
        - [ ] 未完了
        - [x] 完了
        > 引用の行
        ```swift
        let x = 1
        ```
        """

        let runs = MarkdownStyler.style(sample)

        let h1 = try #require(runs.first { $0.kind == .heading(level: 1) })
        #expect(substring(sample, h1.range) == "# 見出し1")
        #expect(h1.syntaxRanges.map { substring(sample, $0) } == ["# "])

        let h2 = try #require(runs.first { $0.kind == .heading(level: 2) })
        #expect(substring(sample, h2.range) == "## 見出し2")

        let bold = try #require(runs.first { $0.kind == .bold })
        #expect(substring(sample, bold.range) == "**太字**")
        #expect(bold.syntaxRanges.map { substring(sample, $0) } == ["**", "**"])

        let italic = try #require(runs.first { $0.kind == .italic })
        #expect(substring(sample, italic.range) == "*斜体*")
        #expect(italic.syntaxRanges.map { substring(sample, $0) } == ["*", "*"])

        let inlineCode = try #require(runs.first { $0.kind == .inlineCode })
        #expect(substring(sample, inlineCode.range) == "`code`")
        #expect(inlineCode.syntaxRanges.map { substring(sample, $0) } == ["`", "`"])

        let link = try #require(runs.first { $0.kind == .link })
        #expect(substring(sample, link.range) == "[Grove](https://example.com)")
        #expect(link.syntaxRanges.map { substring(sample, $0) } == ["[", "](https://example.com)"])
        #expect(MarkdownStyler.linkURL(for: link, in: sample)?.absoluteString == "https://example.com")

        let listMarkers = runs.filter { $0.kind == .listMarker }.map { substring(sample, $0.range) }
        #expect(listMarkers == ["-", "1.", "-", "-"])

        let unchecked = try #require(runs.first { $0.kind == .checkbox(checked: false) })
        #expect(substring(sample, unchecked.range) == "[ ]")

        let checked = try #require(runs.first { $0.kind == .checkbox(checked: true) })
        #expect(substring(sample, checked.range) == "[x]")

        let quote = try #require(runs.first { $0.kind == .quote })
        #expect(substring(sample, quote.range) == "> 引用の行")
        #expect(quote.syntaxRanges.map { substring(sample, $0) } == ["> "])

        let codeBlock = try #require(runs.first { $0.kind == .codeBlock })
        #expect(substring(sample, codeBlock.range) == "```swift\nlet x = 1\n```")
        #expect(codeBlock.syntaxRanges.map { substring(sample, $0) } == ["```swift", "```"])
    }

    @Test func handlesNestedBoldInsideListAndCheckbox() throws {
        let text = "- リストの **強調** テキスト\n- [ ] タスク内の **重要** 項目"
        let runs = MarkdownStyler.style(text)

        let markers = runs.filter { $0.kind == .listMarker }
        #expect(markers.count == 2)
        let checkboxes = runs.filter { $0.kind == .checkbox(checked: false) }
        #expect(checkboxes.count == 1)

        let bolds = runs.filter { $0.kind == .bold }.map { substring(text, $0.range) }
        #expect(bolds == ["**強調**", "**重要**"])
    }

    @Test func unterminatedMarkersProduceNoRun() {
        #expect(MarkdownStyler.style("**閉じない太字").isEmpty)
        #expect(MarkdownStyler.style("*閉じない斜体").isEmpty)
        #expect(MarkdownStyler.style("__閉じないアンダースコア").isEmpty)
        #expect(MarkdownStyler.style("_閉じない斜体").isEmpty)
        #expect(MarkdownStyler.style("`閉じないコード").isEmpty)
        #expect(MarkdownStyler.style("[ラベル](https://example.com").isEmpty)
        #expect(MarkdownStyler.style("[ラベルだけ]").isEmpty)
        #expect(MarkdownStyler.style("```swift\nlet x = 1").isEmpty)
        // 識別子中のアンダースコアは斜体にしない
        #expect(MarkdownStyler.style("snake_case_identifier").isEmpty)
        // 空白なしのハッシュタグは見出しにしない
        #expect(MarkdownStyler.style("#hashtag").isEmpty)
    }

    @Test func doesNotParseInlineMarkdownInsideInlineCodeOrCodeBlock() {
        let text = "`**not bold**` と\n```\n# not heading\n**not bold**\n```"
        let runs = MarkdownStyler.style(text)
        #expect(runs.map(\.kind) == [.inlineCode, .codeBlock])
    }

    @Test func stylesBareURLsWithoutTrailingPunctuation() throws {
        let text = "参照: https://example.com/docs。"
        let runs = MarkdownStyler.style(text)
        let link = try #require(runs.first { $0.kind == .link })
        #expect(substring(text, link.range) == "https://example.com/docs")
        #expect(link.syntaxRanges.isEmpty)
        #expect(MarkdownStyler.linkURL(for: link, in: text)?.absoluteString == "https://example.com/docs")
    }
}

// MARK: - MarkdownEditorLogic

@Suite struct MarkdownEditorLogicTests {
    private func apply(_ edit: MarkdownEditorLogic.TextEdit, to text: String) -> String {
        (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    @Test func togglesCheckboxAtClickOffset() throws {
        let text = "- [ ] 牛乳を買う\n- [x] メール返信"
        let edit1 = try #require(MarkdownEditorLogic.toggleCheckbox(in: text, at: 3))
        #expect(apply(edit1, to: text) == "- [x] 牛乳を買う\n- [x] メール返信")

        let secondBoxStart = (text as NSString).range(of: "[x]").location
        let edit2 = try #require(MarkdownEditorLogic.toggleCheckbox(in: text, at: secondBoxStart))
        #expect(apply(edit2, to: text) == "- [ ] 牛乳を買う\n- [ ] メール返信")

        // チェックボックス外なら nil
        #expect(MarkdownEditorLogic.toggleCheckbox(in: text, at: 0) == nil)
    }

    @Test func continuesAndClearsListsOnEnter() throws {
        // 箇条書き継続
        let bullet = "- 項目1"
        let bulletEdit = try #require(MarkdownEditorLogic.enterEdit(in: bullet, selectedRange: NSRange(location: (bullet as NSString).length, length: 0)))
        #expect(apply(bulletEdit, to: bullet) == "- 項目1\n- ")

        // アスタリスク箇条書き（インデント維持）
        let star = "  * ネスト"
        let starEdit = try #require(MarkdownEditorLogic.enterEdit(in: star, selectedRange: NSRange(location: (star as NSString).length, length: 0)))
        #expect(apply(starEdit, to: star) == "  * ネスト\n  * ")

        // 番号付きリストのインクリメント
        let numbered = "9. 九番目"
        let numEdit = try #require(MarkdownEditorLogic.enterEdit(in: numbered, selectedRange: NSRange(location: (numbered as NSString).length, length: 0)))
        #expect(apply(numEdit, to: numbered) == "9. 九番目\n10. ")

        // チェックボックス（完了済みでも次は未完了で継続）
        let task = "- [x] 終わったタスク"
        let taskEdit = try #require(MarkdownEditorLogic.enterEdit(in: task, selectedRange: NSRange(location: (task as NSString).length, length: 0)))
        #expect(apply(taskEdit, to: task) == "- [x] 終わったタスク\n- [ ] ")

        // 空のリスト項目で Enter すると行頭記号を消す
        let emptyBullet = "- "
        let clearBullet = try #require(MarkdownEditorLogic.enterEdit(in: emptyBullet, selectedRange: NSRange(location: 2, length: 0)))
        #expect(apply(clearBullet, to: emptyBullet) == "")

        let emptyTask = "  - [ ] "
        let clearTask = try #require(MarkdownEditorLogic.enterEdit(in: emptyTask, selectedRange: NSRange(location: 8, length: 0)))
        #expect(apply(clearTask, to: emptyTask) == "")

        let emptyNum = "3. "
        let clearNum = try #require(MarkdownEditorLogic.enterEdit(in: emptyNum, selectedRange: NSRange(location: 3, length: 0)))
        #expect(apply(clearNum, to: emptyNum) == "")

        // コードブロック内では補完しない
        let inCode = "```\n- item\n```"
        let itemEnd = (inCode as NSString).range(of: "- item").upperBound
        #expect(MarkdownEditorLogic.enterEdit(in: inCode, selectedRange: NSRange(location: itemEnd, length: 0)) == nil)
    }
}
