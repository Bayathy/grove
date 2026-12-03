import Foundation
import GroveKit
import Testing

/// `GroveTool.all` とリポジトリ直下の `apps.tsv` がずれていないかを確かめる。
/// アプリを増やすときに片方だけ書き忘れるのを防ぐため、テストから `apps.tsv` を直接読む。
@Suite struct GroveToolTests {
    private static let repoRoot: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // GroveKitTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // repo root

    private struct TSVRow: Equatable {
        let executable: String
        let displayName: String
        let bundleID: String
        let shortName: String

        init(_ tool: GroveTool) {
            executable = tool.executable
            displayName = tool.displayName
            bundleID = tool.bundleID
            shortName = tool.shortName
        }

        init(executable: String, displayName: String, bundleID: String, shortName: String) {
            self.executable = executable
            self.displayName = displayName
            self.bundleID = bundleID
            self.shortName = shortName
        }
    }

    @Test func matchesAppsTSV() throws {
        let url = Self.repoRoot.appendingPathComponent("apps.tsv")
        let content = try String(contentsOf: url, encoding: .utf8)

        var rows: [TSVRow] = []
        var executables: Set<String> = []
        var bundleIDs: Set<String> = []
        var shortNames: Set<String> = []

        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let columns = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            #expect(columns.count == 5, "apps.tsv の行は 5 列である必要がある: \(rawLine)")
            guard columns.count == 5 else { continue }
            for column in columns {
                #expect(!column.trimmingCharacters(in: .whitespaces).isEmpty, "apps.tsv に空の列がある: \(rawLine)")
            }

            let executable = columns[0]
            let displayName = columns[1]
            let bundleID = columns[2]
            let shortName = columns[3]

            #expect(executables.insert(executable).inserted, "実行ファイル名が重複している: \(executable)")
            #expect(bundleIDs.insert(bundleID).inserted, "Bundle ID が重複している: \(bundleID)")
            #expect(shortNames.insert(shortName).inserted, "短縮名が重複している: \(shortName)")

            rows.append(TSVRow(executable: executable, displayName: displayName, bundleID: bundleID, shortName: shortName))
        }

        #expect(!rows.isEmpty)
        #expect(GroveTool.all.map(TSVRow.init) == rows)
    }

    @Test func derivesURLSchemesAndCurrentIsNilInTests() {
        #expect(GroveTool.hub.urlScheme == "grove-hub")
        #expect(GroveTool.hub.actions.isEmpty)
        #expect(GroveTool.tools == [.capture, .clip, .note, .switch])
        #expect(!GroveTool.tools.contains(.hub))
        #expect(GroveTool.capture.urlScheme == "grove-capture")
        #expect(GroveTool.clip.urlScheme == "grove-clip")
        #expect(GroveTool.capture.settingsURL?.absoluteString == "grove-capture://action/settings")
        #expect(GroveTool.capture.actionID(from: GroveTool.capture.settingsURL!) == GroveTool.settingsActionID)
        #expect(GroveTool.current == nil)
        #expect(GroveShared.suiteName == "dev.local.grove.shared")
        #expect(!GroveShared.suiteName.hasPrefix("group."))
    }

    @Test func buildsAndParsesActionURLs() throws {
        let url = try #require(GroveTool.capture.actionURL(for: HotKeyAction.captureArea.id))
        #expect(url.absoluteString == "grove-capture://action/captureArea")
        #expect(GroveTool.capture.actionID(from: url) == "captureArea")
        #expect(GroveTool.clip.actionID(from: url) == nil)

        // スキーム名は大文字小文字を区別しない
        let upper = try #require(URL(string: "GROVE-CLIP://action/clipboard"))
        #expect(GroveTool.clip.actionID(from: upper) == "clipboard")

        #expect(GroveTool.capture.actionID(from: try #require(URL(string: "grove-capture://other/captureArea"))) == nil)
        #expect(GroveTool.capture.actionID(from: try #require(URL(string: "grove-capture://action/"))) == nil)
        #expect(GroveTool.capture.actionID(from: try #require(URL(string: "grove-capture://action/a/b"))) == nil)
    }

    @Test func buildsAndParsesRequestPermissionURLs() throws {
        let micURL = try #require(GroveTool.capture.requestPermissionURL(for: PermissionRequester.microphoneKey))
        #expect(micURL.absoluteString == "grove-capture://action/requestPermission?key=microphone")
        #expect(GroveTool.capture.actionID(from: micURL) == GroveTool.requestPermissionActionID)
        #expect(GroveTool.capture.requestedPermissionKey(from: micURL) == "microphone")
        #expect(GroveTool.clip.requestedPermissionKey(from: micURL) == nil)

        // スキーム名は大文字小文字を区別せず、他クエリが混ざっていても key を取り出せる
        let upper = try #require(URL(string: "GROVE-SWITCH://action/requestPermission?from=hub&key=accessibility"))
        #expect(GroveTool.switch.requestedPermissionKey(from: upper) == "accessibility")

        // key の欠落・空文字・別アクション・別ホストは弾く
        #expect(GroveTool.capture.requestPermissionURL(for: "") == nil)
        #expect(GroveTool.capture.requestedPermissionKey(from: try #require(URL(string: "grove-capture://action/requestPermission"))) == nil)
        #expect(GroveTool.capture.requestedPermissionKey(from: try #require(URL(string: "grove-capture://action/requestPermission?key="))) == nil)
        #expect(GroveTool.capture.requestedPermissionKey(from: try #require(URL(string: "grove-capture://action/requestPermission?other=microphone"))) == nil)
        #expect(GroveTool.capture.requestedPermissionKey(from: try #require(URL(string: "grove-capture://action/settings?key=microphone"))) == nil)
        #expect(GroveTool.capture.requestedPermissionKey(from: try #require(URL(string: "grove-capture://other/requestPermission?key=microphone"))) == nil)
    }

    @Test func defaultKeysAreUniqueAcrossAllTools() {
        #expect(GroveTool.capture.actions == [.captureArea, .captureWindow, .captureFullscreen, .captureText, .recordArea])
        #expect(GroveTool.capture.menuActions == [.openImageFile, .openCapturesFolder])
        #expect(GroveTool.clip.actions == [.clipboard])
        #expect(GroveTool.clip.menuActions.isEmpty)
        #expect(GroveTool.note.actions == [.noteToggle])
        #expect(GroveTool.note.menuActions == [.newNote])
        #expect(GroveTool.switch.actions == [.switchWindows])
        #expect(GroveTool.switch.menuActions.isEmpty)

        var seenKeys: Set<HotKey> = []
        for tool in GroveTool.all {
            var seenIDs: Set<String> = [GroveTool.settingsActionID, GroveTool.requestPermissionActionID]
            for action in tool.actions {
                #expect(seenIDs.insert(action.id).inserted, "操作 ID が重複している: \(tool.bundleID).\(action.id)")
                #expect(seenKeys.insert(action.defaultKey).inserted, "既定のキーが重複している: \(action.id)")
            }
            for menuAction in tool.menuActions {
                #expect(seenIDs.insert(menuAction.id).inserted, "メニュー操作 ID が重複または予約語と衝突している: \(tool.bundleID).\(menuAction.id)")
            }
        }
    }

    @MainActor @Test func handleActionURLsDispatchesExtraHandlers() throws {
        var openedImage = 0
        var openedFolder = 0
        var requestedPermissions: [String] = []
        let urls = [
            try #require(GroveTool.capture.actionURL(for: ToolMenuAction.openImageFile.id)),
            try #require(GroveTool.capture.actionURL(for: ToolMenuAction.openCapturesFolder.id)),
            try #require(GroveTool.capture.requestPermissionURL(for: PermissionRequester.microphoneKey)),
            try #require(URL(string: "grove-capture://action/requestPermission")),
        ]
        GroveTool.capture.handleActionURLs(
            urls,
            extraHandlers: [
                ToolMenuAction.openImageFile.id: { openedImage += 1 },
                ToolMenuAction.openCapturesFolder.id: { openedFolder += 1 },
            ],
            permissionHandler: { requestedPermissions.append($0) }
        )
        #expect(openedImage == 1)
        #expect(openedFolder == 1)
        #expect(requestedPermissions == [PermissionRequester.microphoneKey])
    }
}
