import Foundation
import Observation

/// ファイル書き込みを直列化するアクター。同じメモへの非同期書き込みが順序逆転して古い内容で上書きするのを防ぐ。
private actor NoteFileWriter {
    typealias WriteHandler = @Sendable (Data, URL) throws -> Void

    private let writeHandler: WriteHandler

    init(writeHandler: @escaping WriteHandler) {
        self.writeHandler = writeHandler
    }

    func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeHandler(data, url)
    }

    func write(_ data: Data, to url: URL, modificationDate: Date) throws {
        try write(data, to: url)
        try? FileManager.default.setAttributes([.modificationDate: modificationDate], ofItemAtPath: url.path)
    }

    func remove(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// 1 ファイル 1 メモ（`<dir>/<uuid>.md`）の保存と一覧管理。
/// 索引ファイルは持たず、ディレクトリの走査と mtime を正とする。
@MainActor @Observable
public final class NoteStore {
    public static let lastOpenedNoteIDKey = "lastOpenedNoteID"
    public static let defaultDebounceDuration: Duration = .milliseconds(300)

    public let directory: URL
    public private(set) var notes: [Note] = []
    public private(set) var activeNoteID: UUID?

    public var activeNote: Note? {
        guard let activeNoteID else { return nil }
        return notes.first { $0.id == activeNoteID }
    }

    /// 削除直後の ⌘Z で戻せるメモが 1 件保持されているか。
    public var canUndoDelete: Bool { deletedNote != nil }

    public var canSelectPrevious: Bool {
        guard let index = activeIndex else { return false }
        return index + 1 < notes.count
    }

    public var canSelectNext: Bool {
        guard let index = activeIndex else { return false }
        return index > 0
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let debounceDuration: Duration
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let writeHandler: @Sendable (Data, URL) throws -> Void
    @ObservationIgnored private let writer: NoteFileWriter
    @ObservationIgnored private var deletedNote: Note?
    @ObservationIgnored private var pendingSaves: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var saveGeneration: [UUID: Int] = [:]
    @ObservationIgnored private var dirtyNoteIDs: Set<UUID> = []

    /// 既定の保存先。テストやセルフテストでは環境変数 `GROVE_NOTE_DIR` で差し替える。
    public static func defaultDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["GROVE_NOTE_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Grove Note/Notes", isDirectory: true)
    }

    public init(
        directory: URL = NoteStore.defaultDirectory(),
        defaults: UserDefaults = .standard,
        debounceDuration: Duration = NoteStore.defaultDebounceDuration,
        now: @escaping () -> Date = { .now },
        writeHandler: @escaping @Sendable (Data, URL) throws -> Void = { data, url in
            try data.write(to: url, options: .atomic)
        }
    ) {
        self.directory = directory
        self.defaults = defaults
        self.debounceDuration = debounceDuration
        self.now = now
        self.writeHandler = writeHandler
        self.writer = NoteFileWriter(writeHandler: writeHandler)
        reload()
    }

    public func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).md")
    }

    /// ディレクトリ内の `<uuid>.md` を mtime 降順で読み込み直し、前回開いていたメモを復元する。
    public func reload() {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let urls = (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        var loaded: [Note] = []
        loaded.reserveCapacity(urls.count)
        for url in urls where url.pathExtension.lowercased() == "md" {
            let stem = url.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: stem) else { continue }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            if values?.isRegularFile == false { continue }
            guard let data = try? Data(contentsOf: url),
                  let body = String(data: data, encoding: .utf8) else { continue }
            let mtime = values?.contentModificationDate ?? .distantPast
            loaded.append(Note(id: id, body: body, updatedAt: mtime))
        }

        notes = Self.sortedByRecency(loaded)
        restoreActiveNote()
    }

    /// パネル表示時に開くメモを必ず用意する。保存済みが 0 件なら未保存の空メモを 1 件作る。
    @discardableResult
    public func ensureActiveNote() -> Note {
        if let active = activeNote { return active }
        if let first = notes.first {
            selectNote(first.id)
            return first
        }
        // 初回起動で何も書かずに閉じた場合、空の .md ファイルを量産しないため初回だけ書き込みを遅らせる
        return createNote(body: "", scheduleWrite: false)
    }

    @discardableResult
    public func createNote(body: String = "", scheduleWrite: Bool = true) -> Note {
        deletedNote = nil
        let note = Note(id: UUID(), body: body, updatedAt: now())
        notes.insert(note, at: 0)
        notes = Self.sortedByRecency(notes)
        setActiveNoteID(note.id)
        if scheduleWrite || !body.isEmpty {
            scheduleSave(for: note.id, body: body)
        }
        return note
    }

    public func selectNote(_ id: UUID) {
        guard notes.contains(where: { $0.id == id }) else { return }
        setActiveNoteID(id)
    }

    /// ⌘[ に対応: 更新順で一つ前（古い方）のメモへ移る。
    @discardableResult
    public func selectPreviousNote() -> Note? {
        guard let index = activeIndex, index + 1 < notes.count else { return nil }
        let target = notes[index + 1]
        setActiveNoteID(target.id)
        return target
    }

    /// ⌘] に対応: 更新順で一つ次（新しい方）のメモへ移る。
    @discardableResult
    public func selectNextNote() -> Note? {
        guard let index = activeIndex, index > 0 else { return nil }
        let target = notes[index - 1]
        setActiveNoteID(target.id)
        return target
    }

    /// 本文を更新し、デバウンス付きで原子的に書き出す。内容が変わっていなければ何もしない。
    public func updateBody(_ body: String, for id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        guard notes[index].body != body else { return }
        // 別のメモを編集し始めたら、削除の取り消し枠は閉じて通常のテキスト Undo と混同しないようにする
        deletedNote = nil
        notes[index].body = body
        notes[index].updatedAt = now()
        notes = Self.sortedByRecency(notes)
        scheduleSave(for: id, body: body)
    }

    /// 開いているメモの本文を更新する。全削除直後などで開いているメモがない場合は新規作成して書く。
    public func updateActiveBody(_ body: String) {
        if let activeNoteID {
            updateBody(body, for: activeNoteID)
        } else if !body.isEmpty {
            createNote(body: body, scheduleWrite: true)
        }
    }

    /// メモを削除し、直後の ⌘Z で戻せるようメモリ内の取り消し枠へ移す。
    @discardableResult
    public func deleteNote(_ id: UUID) -> Note? {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return nil }
        cancelPendingSave(for: id)
        let removed = notes.remove(at: index)
        deletedNote = removed

        let url = fileURL(for: id)
        // 削除自体は同期的に行い、直後のディレクトリ走査やテストでも確実に消えている状態を保つ
        try? FileManager.default.removeItem(at: url)
        Task { await writer.remove(at: url) }

        if activeNoteID == id {
            if notes.isEmpty {
                setActiveNoteID(nil)
            } else {
                let nextIndex = min(index, notes.count - 1)
                setActiveNoteID(notes[nextIndex].id)
            }
        }
        return removed
    }

    @discardableResult
    public func deleteActiveNote() -> Note? {
        guard let activeNoteID else { return nil }
        return deleteNote(activeNoteID)
    }

    /// 直前に削除したメモを復元し、ファイルも元の更新日時で書き戻す。
    @discardableResult
    public func undoDelete() -> Note? {
        guard let restored = deletedNote else { return nil }
        deletedNote = nil
        notes.append(restored)
        notes = Self.sortedByRecency(notes)
        setActiveNoteID(restored.id)

        let url = fileURL(for: restored.id)
        let data = Data(restored.body.utf8)
        let mtime = restored.updatedAt
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try writeHandler(data, url)
            try? FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
        } catch {
            // 同期書き込みに失敗した場合はデバウンス経由で再試行できるようにする
            scheduleSave(for: restored.id, body: restored.body)
        }
        return restored
    }

    /// 題名と本文から部分一致で絞り込む。題名に一致するメモを先に、同じ組の中は更新順で並べる。
    public func search(query: String) -> [Note] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return notes }
        var titleMatches: [Note] = []
        var bodyMatches: [Note] = []
        for note in notes {
            if note.title.localizedCaseInsensitiveContains(trimmed) {
                titleMatches.append(note)
            } else if note.body.localizedCaseInsensitiveContains(trimmed) {
                bodyMatches.append(note)
            }
        }
        return titleMatches + bodyMatches
    }

    /// 書き込み待ちのメモをすべて即座に原子的に書き出す（アプリ終了時などに呼ぶ）。
    public func flushAllSaves() {
        let ids = Array(dirtyNoteIDs)
        for id in ids {
            flushSave(for: id)
        }
    }

    public func flushSave(for id: UUID) {
        guard dirtyNoteIDs.contains(id), let note = notes.first(where: { $0.id == id }) else { return }
        cancelPendingSave(for: id)
        let url = fileURL(for: id)
        let data = Data(note.body.utf8)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try writeHandler(data, url)
        } catch {
            // 終了間際などでも落とさない
        }
    }

    /// 進行中のデバウンス保存がすべて完了するまで待つ（テスト・セルフテスト用）。
    public func waitForPendingSaves() async {
        while !pendingSaves.isEmpty {
            let tasks = Array(pendingSaves.values)
            for task in tasks {
                await task.value
            }
        }
    }

    private var activeIndex: Int? {
        guard let activeNoteID else { return nil }
        return notes.firstIndex { $0.id == activeNoteID }
    }

    private func restoreActiveNote() {
        if let raw = defaults.string(forKey: Self.lastOpenedNoteIDKey),
           let id = UUID(uuidString: raw),
           notes.contains(where: { $0.id == id }) {
            activeNoteID = id
            return
        }
        activeNoteID = notes.first?.id
    }

    private func setActiveNoteID(_ id: UUID?) {
        activeNoteID = id
        if let id {
            defaults.set(id.uuidString, forKey: Self.lastOpenedNoteIDKey)
        } else {
            defaults.removeObject(forKey: Self.lastOpenedNoteIDKey)
        }
    }

    private func scheduleSave(for id: UUID, body: String) {
        pendingSaves[id]?.cancel()
        let generation = (saveGeneration[id] ?? 0) + 1
        saveGeneration[id] = generation
        dirtyNoteIDs.insert(id)

        let url = fileURL(for: id)
        let data = Data(body.utf8)
        let delay = debounceDuration
        let fileWriter = writer

        pendingSaves[id] = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            try? await fileWriter.write(data, to: url)
            guard let self else { return }
            if self.saveGeneration[id] == generation {
                self.dirtyNoteIDs.remove(id)
                self.pendingSaves.removeValue(forKey: id)
            }
        }
    }

    private func cancelPendingSave(for id: UUID) {
        pendingSaves[id]?.cancel()
        pendingSaves.removeValue(forKey: id)
        saveGeneration[id] = (saveGeneration[id] ?? 0) + 1
        dirtyNoteIDs.remove(id)
    }

    private static func sortedByRecency(_ items: [Note]) -> [Note] {
        items.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }
}
