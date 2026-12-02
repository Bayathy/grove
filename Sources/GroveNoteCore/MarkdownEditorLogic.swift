import Foundation

/// Markdown 編集時の純粋なテキスト変換（チェックボックスの切り替え、リスト行の Enter 補完・解除）。
/// UI 層は返された範囲と置換文字列を `NSTextStorage` へ適用するだけで Undo にも自然に乗る。
public enum MarkdownEditorLogic {
    public struct TextEdit: Equatable, Sendable {
        public let range: NSRange
        public let replacement: String
        public let selectedLocation: Int

        public init(range: NSRange, replacement: String, selectedLocation: Int) {
            self.range = range
            self.replacement = replacement
            self.selectedLocation = selectedLocation
        }
    }

    /// 指定した UTF-16 文字位置がチェックボックス（`[ ]` / `[x]`）の上にあれば、反転させる置換を返す。
    public static func toggleCheckbox(in text: String, at utf16Index: Int) -> TextEdit? {
        let runs = MarkdownStyler.style(text)
        return toggleCheckbox(in: runs, at: utf16Index)
    }

    public static func toggleCheckbox(in runs: [MarkdownStyleRun], at utf16Index: Int) -> TextEdit? {
        for run in runs {
            guard case let .checkbox(checked) = run.kind else { continue }
            if utf16Index >= run.range.location && utf16Index < NSMaxRange(run.range) {
                let replacement = checked ? "[ ]" : "[x]"
                return TextEdit(
                    range: run.range,
                    replacement: replacement,
                    selectedLocation: NSMaxRange(run.range)
                )
            }
        }
        return nil
    }

    /// リスト行で Enter を押したときの継続・解除を計算する。通常の改行に任せるべき場合は nil。
    public static func enterEdit(in text: String, selectedRange: NSRange) -> TextEdit? {
        guard selectedRange.length == 0 else { return nil }
        let ns = text as NSString
        let cursor = selectedRange.location
        guard cursor >= 0 && cursor <= ns.length else { return nil }

        // フェンスコードブロック内ではリスト補完を行わない
        let runs = MarkdownStyler.style(text)
        for run in runs where run.kind == .codeBlock {
            if cursor >= run.range.location && cursor <= NSMaxRange(run.range) {
                return nil
            }
        }

        let rawLineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
        // 行末の改行を除いた行本体を取り出す
        var lineEnd = NSMaxRange(rawLineRange)
        while lineEnd > rawLineRange.location {
            let ch = ns.character(at: lineEnd - 1)
            if ch == 0x0A || ch == 0x0D {
                lineEnd -= 1
            } else {
                break
            }
        }
        let lineRange = NSRange(location: rawLineRange.location, length: lineEnd - rawLineRange.location)
        let lineText = ns.substring(with: lineRange)
        let cursorInLine = cursor - lineRange.location

        guard let parsed = parseListLine(lineText) else { return nil }
        // カーソルが行頭記号より前にあるなら通常の改行に任せる
        guard cursorInLine >= parsed.markerEndUTF16 else { return nil }

        let rest = (lineText as NSString).substring(from: parsed.markerEndUTF16)
        if rest.trimmingCharacters(in: .whitespaces).isEmpty {
            // 空のリスト項目で Enter → 行頭記号ごと消してリストを抜ける
            return TextEdit(range: lineRange, replacement: "", selectedLocation: lineRange.location)
        }

        let insertion = "\n" + parsed.nextPrefix
        return TextEdit(
            range: NSRange(location: cursor, length: 0),
            replacement: insertion,
            selectedLocation: cursor + (insertion as NSString).length
        )
    }

    private struct ListLineMatch {
        let markerEndUTF16: Int
        let nextPrefix: String
    }

    private static func parseListLine(_ line: String) -> ListLineMatch? {
        let units = Array(line.utf16)
        var i = 0
        while i < units.count && (units[i] == 0x20 || units[i] == 0x09) {
            i += 1
        }
        guard i < units.count else { return nil }
        let indent = (line as NSString).substring(to: i)

        // 箇条書き（- / * / +）またはチェックボックス
        if units[i] == 0x2D || units[i] == 0x2A || units[i] == 0x2B {
            guard i + 1 < units.count && (units[i + 1] == 0x20 || units[i + 1] == 0x09) else { return nil }
            let bullet = (line as NSString).substring(with: NSRange(location: i, length: 1))
            let afterSpace = i + 2

            if afterSpace + 2 < units.count,
               units[afterSpace] == 0x5B, // [
               units[afterSpace + 2] == 0x5D, // ]
               (units[afterSpace + 1] == 0x20 || units[afterSpace + 1] == 0x78 || units[afterSpace + 1] == 0x58) {
                let afterClose = afterSpace + 3
                if afterClose == units.count {
                    return ListLineMatch(markerEndUTF16: afterClose, nextPrefix: "\(indent)\(bullet) [ ] ")
                }
                if units[afterClose] == 0x20 || units[afterClose] == 0x09 {
                    return ListLineMatch(markerEndUTF16: afterClose + 1, nextPrefix: "\(indent)\(bullet) [ ] ")
                }
            }

            return ListLineMatch(markerEndUTF16: afterSpace, nextPrefix: "\(indent)\(bullet) ")
        }

        // 番号付きリスト（1. / 12. など）
        let digitStart = i
        while i < units.count && units[i] >= 0x30 && units[i] <= 0x39 {
            i += 1
        }
        if i > digitStart && i + 1 < units.count && units[i] == 0x2E && (units[i + 1] == 0x20 || units[i + 1] == 0x09) {
            let numberText = (line as NSString).substring(with: NSRange(location: digitStart, length: i - digitStart))
            guard let number = Int(numberText) else { return nil }
            return ListLineMatch(markerEndUTF16: i + 2, nextPrefix: "\(indent)\(number + 1). ")
        }

        return nil
    }
}
