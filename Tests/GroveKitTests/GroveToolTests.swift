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

    @Test func matchesAppsTSV() throws {
        let url = Self.repoRoot.appendingPathComponent("apps.tsv")
        let content = try String(contentsOf: url, encoding: .utf8)

        var tools: [GroveTool] = []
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

            tools.append(GroveTool(executable: executable, displayName: displayName, bundleID: bundleID))
        }

        #expect(!tools.isEmpty)
        #expect(GroveTool.all == tools)
    }
}
