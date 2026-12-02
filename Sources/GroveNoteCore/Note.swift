import Foundation

/// 1 件のメモを表すデータ。ファイルシステム上の `<id>.md` と 1 対 1 で対応する。
public struct Note: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var body: String
    public var updatedAt: Date

    public static let untitled = "新規メモ"

    public init(id: UUID = UUID(), body: String = "", updatedAt: Date = .now) {
        self.id = id
        self.body = body
        self.updatedAt = updatedAt
    }

    /// 本文の最初の空でない行から先頭の `#` と空白を取り除いた題名。空なら「新規メモ」。
    public var title: String {
        Self.extractTitle(from: body)
    }

    /// 一覧や検索結果の補足行に使う、題名行の次に見つかった空でない行。
    public var snippet: String {
        Self.extractSnippet(from: body)
    }

    public static func extractTitle(from body: String) -> String {
        for rawLine in body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            var stripped = trimmed[...]
            while stripped.first == "#" {
                stripped = stripped.dropFirst()
            }
            let title = stripped.trimmingCharacters(in: .whitespaces)
            if !title.isEmpty {
                return title
            }
        }
        return untitled
    }

    public static func extractSnippet(from body: String) -> String {
        var foundTitle = false
        for rawLine in body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if !foundTitle {
                var stripped = trimmed[...]
                while stripped.first == "#" {
                    stripped = stripped.dropFirst()
                }
                if !stripped.trimmingCharacters(in: .whitespaces).isEmpty {
                    foundTitle = true
                }
                continue
            }
            return trimmed
        }
        return ""
    }
}
