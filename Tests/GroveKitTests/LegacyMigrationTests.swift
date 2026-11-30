import Foundation
import Testing
@testable import GroveKit

/// アプリ側の Rules と同じ形。アプリのターゲットはテストから読めないので、ここで組み立てる。
private extension LegacyMigration.Rules {
    static let captureLike = Self(
        excludedKeys: ["clipboardRecording", "clipboardLimit"],
        renamedKeys: ["NSWindow Frame BetterSSEditor": "NSWindow Frame GroveCaptureEditor"],
        legacyDefaultValues: ["fileNamePattern": "BetterSS {date} {time}"],
        removesLegacyCaches: true
    )
    static let clipLike = Self(keys: ["clipboardRecording", "clipboardLimit"], directories: ["Clipboard"])
}

@Suite(.serialized) struct LegacyMigrationTests {
    /// 一時ディレクトリと、テスト専用の UserDefaults ドメインを用意する。
    private struct Fixture {
        let root: URL
        let newID = "test.grovecapture.migration.\(UUID().uuidString)"
        // 実機の dev.local.betterss を読み書きしないよう、旧ドメインもテスト専用の名前にする
        let legacyID = "test.betterss.migration.\(UUID().uuidString)"
        let defaults: UserDefaults
        var migration: LegacyMigration

        init(rules: LegacyMigration.Rules) throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defaults = UserDefaults(suiteName: newID)!
            migration = LegacyMigration(
                rules: rules, currentID: newID, defaults: defaults,
                applicationSupport: root.appendingPathComponent("Support", isDirectory: true),
                caches: root.appendingPathComponent("Caches", isDirectory: true)
            )
            migration.legacyID = legacyID
        }

        func cleanUp() {
            defaults.removePersistentDomain(forName: newID)
            defaults.removePersistentDomain(forName: legacyID)
            try? FileManager.default.removeItem(at: root)
        }

        func write(_ text: String, to path: String, in base: URL) throws {
            let url = base.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
    }

    @Test func copiesLegacySettingsWithoutOverwritingNewOnes() throws {
        let f = try Fixture(rules: .captureLike)
        defer { f.cleanUp() }
        f.defaults.setPersistentDomain([
            "fileNamePattern": "Shot {date}",
            "playSound": false,
            "NSWindow Frame BetterSSEditor": "0 0 800 600",
        ], forName: f.legacyID)
        f.defaults.set(true, forKey: "playSound")

        f.migration.runIfNeeded()

        #expect(f.defaults.string(forKey: "fileNamePattern") == "Shot {date}")
        #expect(f.defaults.bool(forKey: "playSound") == true)
        #expect(f.defaults.string(forKey: "NSWindow Frame GroveCaptureEditor") == "0 0 800 600")
        #expect(f.defaults.bool(forKey: LegacyMigration.doneKey))
    }

    @Test func dropsLegacyDefaultFileNamePattern() throws {
        let f = try Fixture(rules: .captureLike)
        defer { f.cleanUp() }
        f.defaults.setPersistentDomain(["fileNamePattern": "BetterSS {date} {time}"], forName: f.legacyID)

        f.migration.runIfNeeded()

        #expect(f.defaults.object(forKey: "fileNamePattern") == nil)
    }

    @Test func movesClipboardHistory() throws {
        let f = try Fixture(rules: .clipLike)
        defer { f.cleanUp() }
        let support = f.migration.applicationSupport
        try f.write("[1]", to: "\(f.legacyID)/Clipboard/history.json", in: support)
        try f.write("png", to: "\(f.legacyID)/Clipboard/images/a.png", in: support)
        // 新しいアプリが先に空のディレクトリだけ作っていた状態
        try FileManager.default.createDirectory(
            at: support.appendingPathComponent("\(f.newID)/Clipboard/images"), withIntermediateDirectories: true)

        f.migration.runIfNeeded()

        let newDir = support.appendingPathComponent("\(f.newID)/Clipboard")
        #expect(try String(contentsOf: newDir.appendingPathComponent("history.json"), encoding: .utf8) == "[1]")
        #expect(FileManager.default.fileExists(atPath: newDir.appendingPathComponent("images/a.png").path))
        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent(f.legacyID).path))
    }

    @Test func clipCopiesOnlyClipboardSettings() throws {
        let f = try Fixture(rules: .clipLike)
        defer { f.cleanUp() }
        f.defaults.setPersistentDomain(["clipboardLimit": 300, "fileNamePattern": "Shot"], forName: f.legacyID)

        f.migration.runIfNeeded()

        #expect(f.defaults.integer(forKey: "clipboardLimit") == 300)
        #expect(f.defaults.object(forKey: "fileNamePattern") == nil)
    }

    @Test func captureLeavesClipboardAndRemovesCaches() throws {
        let f = try Fixture(rules: .captureLike)
        defer { f.cleanUp() }
        let support = f.migration.applicationSupport
        f.defaults.setPersistentDomain(["clipboardLimit": 300], forName: f.legacyID)
        try f.write("[1]", to: "\(f.legacyID)/Clipboard/history.json", in: support)
        try f.write("old", to: "\(f.legacyID)/Captures/x.png", in: f.migration.caches)

        f.migration.runIfNeeded()

        // クリップボード履歴とその設定は Grove Clip のために残す
        #expect(f.defaults.object(forKey: "clipboardLimit") == nil)
        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent("\(f.legacyID)/Clipboard/history.json").path))
        #expect(!FileManager.default.fileExists(atPath: f.migration.caches.appendingPathComponent(f.legacyID).path))
    }

    @Test func keepsExistingNewHistory() throws {
        let f = try Fixture(rules: .clipLike)
        defer { f.cleanUp() }
        let support = f.migration.applicationSupport
        try f.write("old", to: "\(f.legacyID)/Clipboard/history.json", in: support)
        try f.write("new", to: "\(f.newID)/Clipboard/history.json", in: support)

        f.migration.runIfNeeded()

        let history = support.appendingPathComponent("\(f.newID)/Clipboard/history.json")
        #expect(try String(contentsOf: history, encoding: .utf8) == "new")
    }

    @Test func retriesAfterFailure() throws {
        let f = try Fixture(rules: .clipLike)
        defer { f.cleanUp() }
        let support = f.migration.applicationSupport
        try f.write("[1]", to: "\(f.legacyID)/Clipboard/history.json", in: support)
        // 新しい置き場所にファイルがあってディレクトリを作れない状態にして、移動を失敗させる
        try f.write("blocker", to: f.newID, in: support)

        f.migration.runIfNeeded()
        #expect(!f.defaults.bool(forKey: LegacyMigration.doneKey))
        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent("\(f.legacyID)/Clipboard/history.json").path))

        try FileManager.default.removeItem(at: support.appendingPathComponent(f.newID))
        f.migration.runIfNeeded()
        #expect(f.defaults.bool(forKey: LegacyMigration.doneKey))
        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent("\(f.newID)/Clipboard/history.json").path))
    }

    @Test func runsOnlyOnce() throws {
        let f = try Fixture(rules: .captureLike)
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: LegacyMigration.doneKey)
        f.defaults.setPersistentDomain(["fileNamePattern": "Shot"], forName: f.legacyID)

        f.migration.runIfNeeded()

        #expect(f.defaults.object(forKey: "fileNamePattern") == nil)
    }
}
