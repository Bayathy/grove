import Foundation

/// Markdown 文字列に対する装飾範囲の 1 要素。
/// AppKit に依存せず UTF-16 ベースの `NSRange` だけを返し、属性への変換は UI 層で行う。
public struct MarkdownStyleRun: Equatable, Hashable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        case heading(level: Int)
        case bold
        case italic
        case inlineCode
        case codeBlock
        case link
        case listMarker
        case checkbox(checked: Bool)
        case quote
    }

    /// 装飾対象の全体範囲（UTF-16 / NSRange）。
    public let range: NSRange
    /// 記号を残しつつ薄く見せるための範囲（`#`、`**`、`` ` ``、`[`、`](url)`、`>` など）。
    public let syntaxRanges: [NSRange]
    public let kind: Kind

    public init(range: NSRange, syntaxRanges: [NSRange] = [], kind: Kind) {
        self.range = range
        self.syntaxRanges = syntaxRanges
        self.kind = kind
    }
}

/// Markdown 文字列を走査して `MarkdownStyleRun` の配列を返す純粋パーサ。
///
/// 閉じ記号が見つからないマーカー（未終端の `**`、`` ` ``、` ``` `、`[label](` など）は
/// 入力途中のちらつきを防ぐため装飾を一切付けない。
public enum MarkdownStyler {
    private struct Line {
        let start: Int
        let end: Int // 改行を含まない終端（UTF-16）
    }

    private enum ASCII {
        static let tab: UInt16 = 0x09
        static let lf: UInt16 = 0x0A
        static let cr: UInt16 = 0x0D
        static let space: UInt16 = 0x20
        static let hash: UInt16 = 0x23          // #
        static let openParen: UInt16 = 0x28     // (
        static let closeParen: UInt16 = 0x29    // )
        static let asterisk: UInt16 = 0x2A      // *
        static let plus: UInt16 = 0x2B          // +
        static let hyphen: UInt16 = 0x2D        // -
        static let period: UInt16 = 0x2E        // .
        static let zero: UInt16 = 0x30          // 0
        static let nine: UInt16 = 0x39          // 9
        static let greater: UInt16 = 0x3E       // >
        static let upperX: UInt16 = 0x58        // X
        static let openBracket: UInt16 = 0x5B   // [
        static let backslash: UInt16 = 0x5C     // \
        static let closeBracket: UInt16 = 0x5D  // ]
        static let underscore: UInt16 = 0x5F    // _
        static let backtick: UInt16 = 0x60      // `
        static let lowerX: UInt16 = 0x78        // x
    }

    public static func style(_ text: String) -> [MarkdownStyleRun] {
        let units = Array(text.utf16)
        guard !units.isEmpty else { return [] }

        let lines = splitLines(units)
        var runs: [MarkdownStyleRun] = []
        var lineIndex = 0

        while lineIndex < lines.count {
            let line = lines[lineIndex]

            // 1. フェンスコードブロック（```）
            if let fenceLen = openingFenceLength(units, line: line),
               let closingIndex = findClosingFence(units, lines: lines, from: lineIndex + 1, minLength: fenceLen) {
                let closingLine = lines[closingIndex]
                let blockRange = NSRange(location: line.start, length: closingLine.end - line.start)
                let openRange = NSRange(location: line.start, length: line.end - line.start)
                let closeRange = NSRange(location: closingLine.start, length: closingLine.end - closingLine.start)
                runs.append(MarkdownStyleRun(range: blockRange, syntaxRanges: [openRange, closeRange], kind: .codeBlock))
                lineIndex = closingIndex + 1
                continue
            }

            // 2. 見出し（# 〜 ###### + 空白）
            if let heading = parseHeading(units, line: line) {
                let lineRange = NSRange(location: line.start, length: line.end - line.start)
                let syntaxRange = NSRange(location: line.start, length: heading.contentStart - line.start)
                runs.append(MarkdownStyleRun(range: lineRange, syntaxRanges: [syntaxRange], kind: .heading(level: heading.level)))
                scanInline(units, start: heading.contentStart, end: line.end, allowBold: true, allowItalic: true, into: &runs)
                lineIndex += 1
                continue
            }

            // 3. 引用（>）
            if let quoteContentStart = parseQuote(units, line: line) {
                let lineRange = NSRange(location: line.start, length: line.end - line.start)
                let syntaxRange = NSRange(location: line.start, length: quoteContentStart - line.start)
                runs.append(MarkdownStyleRun(range: lineRange, syntaxRanges: [syntaxRange], kind: .quote))
                scanInline(units, start: quoteContentStart, end: line.end, allowBold: true, allowItalic: true, into: &runs)
                lineIndex += 1
                continue
            }

            // 4. リスト・チェックボックス
            if let list = parseList(units, line: line) {
                runs.append(MarkdownStyleRun(range: list.markerRange, syntaxRanges: [list.markerRange], kind: .listMarker))
                if let checkbox = list.checkbox {
                    runs.append(MarkdownStyleRun(range: checkbox.range, syntaxRanges: [], kind: .checkbox(checked: checkbox.checked)))
                }
                scanInline(units, start: list.contentStart, end: line.end, allowBold: true, allowItalic: true, into: &runs)
                lineIndex += 1
                continue
            }

            // 5. 通常行のインライン装飾
            scanInline(units, start: line.start, end: line.end, allowBold: true, allowItalic: true, into: &runs)
            lineIndex += 1
        }

        return runs
    }

    /// `.link` ランから遷移先の URL を取り出す。`http` / `https` / `mailto` だけを許可する。
    public static func linkURL(for run: MarkdownStyleRun, in text: String) -> URL? {
        guard run.kind == .link else { return nil }
        let ns = text as NSString
        guard run.range.location != NSNotFound, NSMaxRange(run.range) <= ns.length else { return nil }
        let raw = ns.substring(with: run.range)
        let candidate: String
        if raw.hasPrefix("["), raw.hasSuffix(")"), let sep = raw.range(of: "](") {
            candidate = String(raw[sep.upperBound ..< raw.index(before: raw.endIndex)])
        } else {
            candidate = raw
        }
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "mailto" else {
            return nil
        }
        return url
    }

    // MARK: - Block Parsing

    private static func splitLines(_ units: [UInt16]) -> [Line] {
        var lines: [Line] = []
        var lineStart = 0
        var i = 0
        while i < units.count {
            let u = units[i]
            if u == ASCII.lf {
                lines.append(Line(start: lineStart, end: i))
                i += 1
                lineStart = i
            } else if u == ASCII.cr {
                lines.append(Line(start: lineStart, end: i))
                i += (i + 1 < units.count && units[i + 1] == ASCII.lf) ? 2 : 1
                lineStart = i
            } else {
                i += 1
            }
        }
        lines.append(Line(start: lineStart, end: units.count))
        return lines
    }

    private static func skipLeadingSpaces(_ units: [UInt16], from start: Int, end: Int, maxCount: Int) -> Int {
        var i = start
        let limit = min(end, start + maxCount)
        while i < limit && units[i] == ASCII.space {
            i += 1
        }
        return i
    }

    private static func openingFenceLength(_ units: [UInt16], line: Line) -> Int? {
        var i = skipLeadingSpaces(units, from: line.start, end: line.end, maxCount: 3)
        let tickStart = i
        while i < line.end && units[i] == ASCII.backtick {
            i += 1
        }
        let count = i - tickStart
        guard count >= 3 else { return nil }
        // 情報文字列の中にバッククォートがある行はインラインコードとみなす（CommonMark 準拠）
        while i < line.end {
            if units[i] == ASCII.backtick { return nil }
            i += 1
        }
        return count
    }

    private static func findClosingFence(_ units: [UInt16], lines: [Line], from startIndex: Int, minLength: Int) -> Int? {
        guard startIndex < lines.count else { return nil }
        for idx in startIndex ..< lines.count {
            let line = lines[idx]
            var i = skipLeadingSpaces(units, from: line.start, end: line.end, maxCount: 3)
            let tickStart = i
            while i < line.end && units[i] == ASCII.backtick {
                i += 1
            }
            guard i - tickStart >= minLength else { continue }
            while i < line.end && (units[i] == ASCII.space || units[i] == ASCII.tab) {
                i += 1
            }
            if i == line.end {
                return idx
            }
        }
        return nil
    }

    private static func parseHeading(_ units: [UInt16], line: Line) -> (level: Int, contentStart: Int)? {
        var i = skipLeadingSpaces(units, from: line.start, end: line.end, maxCount: 3)
        let hashStart = i
        while i < line.end && units[i] == ASCII.hash {
            i += 1
        }
        let level = i - hashStart
        guard level >= 1 && level <= 6 else { return nil }
        // `#tag` のようなハッシュタグを見出しと誤認しないよう、後ろに空白を必須とする
        guard i < line.end && (units[i] == ASCII.space || units[i] == ASCII.tab) else { return nil }
        while i < line.end && (units[i] == ASCII.space || units[i] == ASCII.tab) {
            i += 1
        }
        return (level, i)
    }

    private static func parseQuote(_ units: [UInt16], line: Line) -> Int? {
        var i = skipLeadingSpaces(units, from: line.start, end: line.end, maxCount: 3)
        guard i < line.end && units[i] == ASCII.greater else { return nil }
        i += 1
        if i < line.end && (units[i] == ASCII.space || units[i] == ASCII.tab) {
            i += 1
        }
        return i
    }

    private struct ParsedList {
        let markerRange: NSRange
        let checkbox: (range: NSRange, checked: Bool)?
        let contentStart: Int
    }

    private static func parseList(_ units: [UInt16], line: Line) -> ParsedList? {
        var i = line.start
        while i < line.end && (units[i] == ASCII.space || units[i] == ASCII.tab) {
            i += 1
        }
        guard i < line.end else { return nil }

        // 箇条書き（- / * / +）
        if units[i] == ASCII.hyphen || units[i] == ASCII.asterisk || units[i] == ASCII.plus {
            let afterBullet = i + 1
            guard afterBullet < line.end && (units[afterBullet] == ASCII.space || units[afterBullet] == ASCII.tab) else {
                return nil
            }
            let markerRange = NSRange(location: i, length: 1)
            let afterSpace = afterBullet + 1

            // チェックボックス（[ ] / [x] / [X]）
            if afterSpace + 2 < line.end,
               units[afterSpace] == ASCII.openBracket,
               units[afterSpace + 2] == ASCII.closeBracket {
                let inner = units[afterSpace + 1]
                let isValidState = inner == ASCII.space || inner == ASCII.lowerX || inner == ASCII.upperX
                let afterClose = afterSpace + 3
                let validFollowing = afterClose == line.end || units[afterClose] == ASCII.space || units[afterClose] == ASCII.tab
                if isValidState && validFollowing {
                    let checked = inner == ASCII.lowerX || inner == ASCII.upperX
                    let boxRange = NSRange(location: afterSpace, length: 3)
                    let contentStart = afterClose < line.end ? afterClose + 1 : afterClose
                    return ParsedList(markerRange: markerRange, checkbox: (boxRange, checked), contentStart: contentStart)
                }
            }
            return ParsedList(markerRange: markerRange, checkbox: nil, contentStart: afterSpace)
        }

        // 番号付きリスト（1. / 12. など）
        let digitStart = i
        while i < line.end && isASCIIDigit(units[i]) {
            i += 1
        }
        if i > digitStart && i + 1 < line.end && units[i] == ASCII.period && (units[i + 1] == ASCII.space || units[i + 1] == ASCII.tab) {
            let markerRange = NSRange(location: digitStart, length: (i + 1) - digitStart)
            return ParsedList(markerRange: markerRange, checkbox: nil, contentStart: i + 2)
        }

        return nil
    }

    // MARK: - Inline Parsing

    private static func scanInline(
        _ units: [UInt16],
        start: Int,
        end: Int,
        allowBold: Bool,
        allowItalic: Bool,
        into runs: inout [MarkdownStyleRun]
    ) {
        var i = start
        while i < end {
            let u = units[i]

            // バックスラッシュによるエスケープ（ASCII 記号の誤装飾を防ぐ）
            if u == ASCII.backslash, i + 1 < end, isASCIIPunctuation(units[i + 1]) {
                i += 2
                continue
            }

            // インラインコード（`...`）は最優先で解釈し、内部の ** や * を装飾しない
            if u == ASCII.backtick {
                var tickEnd = i
                while tickEnd < end && units[tickEnd] == ASCII.backtick {
                    tickEnd += 1
                }
                let tickCount = tickEnd - i
                if let closeStart = findClosingBackticks(units, from: tickEnd, end: end, count: tickCount),
                   closeStart > tickEnd {
                    let closeEnd = closeStart + tickCount
                    runs.append(MarkdownStyleRun(
                        range: NSRange(location: i, length: closeEnd - i),
                        syntaxRanges: [
                            NSRange(location: i, length: tickCount),
                            NSRange(location: closeStart, length: tickCount),
                        ],
                        kind: .inlineCode
                    ))
                    i = closeEnd
                    continue
                }
                i = tickEnd
                continue
            }

            // Markdown リンク（[label](url)）
            if u == ASCII.openBracket, let link = matchMarkdownLink(units, from: i, end: end) {
                runs.append(MarkdownStyleRun(
                    range: link.fullRange,
                    syntaxRanges: [link.openBracketRange, link.urlPartRange],
                    kind: .link
                ))
                i = NSMaxRange(link.fullRange)
                continue
            }

            // 素の URL（http:// または https://）。未終端の `[label](https://...` はリンク扱いしない
            if u == 0x68, let urlRange = matchBareURL(units, from: i, segmentStart: start, end: end) { // 'h'
                runs.append(MarkdownStyleRun(range: urlRange, syntaxRanges: [], kind: .link))
                i = NSMaxRange(urlRange)
                continue
            }

            // 太字 + 斜体（***...***）
            if allowBold && allowItalic && u == ASCII.asterisk && i + 2 < end
                && units[i + 1] == ASCII.asterisk && units[i + 2] == ASCII.asterisk {
                let innerStart = i + 3
                if innerStart < end && !isInlineSpace(units[innerStart]) && units[innerStart] != ASCII.asterisk,
                   let closeStart = findClosingTripleAsterisk(units, from: innerStart, end: end) {
                    let closeEnd = closeStart + 3
                    runs.append(MarkdownStyleRun(
                        range: NSRange(location: i, length: closeEnd - i),
                        syntaxRanges: [
                            NSRange(location: i, length: 2),
                            NSRange(location: closeStart + 1, length: 2),
                        ],
                        kind: .bold
                    ))
                    runs.append(MarkdownStyleRun(
                        range: NSRange(location: i + 2, length: (closeStart + 1) - (i + 2)),
                        syntaxRanges: [
                            NSRange(location: i + 2, length: 1),
                            NSRange(location: closeStart, length: 1),
                        ],
                        kind: .italic
                    ))
                    scanInline(units, start: innerStart, end: closeStart, allowBold: false, allowItalic: false, into: &runs)
                    i = closeEnd
                    continue
                }
            }

            // 太字（**...**）
            if allowBold && u == ASCII.asterisk && i + 1 < end && units[i + 1] == ASCII.asterisk {
                let innerStart = i + 2
                if innerStart < end && !isInlineSpace(units[innerStart]) && units[innerStart] != ASCII.asterisk,
                   let closeStart = findClosingDoubleDelimiter(units, from: innerStart, end: end, delimiter: ASCII.asterisk, requireWordBoundary: false) {
                    let closeEnd = closeStart + 2
                    runs.append(MarkdownStyleRun(
                        range: NSRange(location: i, length: closeEnd - i),
                        syntaxRanges: [
                            NSRange(location: i, length: 2),
                            NSRange(location: closeStart, length: 2),
                        ],
                        kind: .bold
                    ))
                    scanInline(units, start: innerStart, end: closeStart, allowBold: false, allowItalic: allowItalic, into: &runs)
                    i = closeEnd
                    continue
                }
                i += 2
                continue
            }

            // 太字（__...__、単語途中の snake__case は除外）
            if allowBold && u == ASCII.underscore && i + 1 < end && units[i + 1] == ASCII.underscore {
                let leftOK = i == start || !isASCIIWordChar(units[i - 1])
                let innerStart = i + 2
                if leftOK && innerStart < end && !isInlineSpace(units[innerStart]) && units[innerStart] != ASCII.underscore,
                   let closeStart = findClosingDoubleDelimiter(units, from: innerStart, end: end, delimiter: ASCII.underscore, requireWordBoundary: true) {
                    let closeEnd = closeStart + 2
                    runs.append(MarkdownStyleRun(
                        range: NSRange(location: i, length: closeEnd - i),
                        syntaxRanges: [
                            NSRange(location: i, length: 2),
                            NSRange(location: closeStart, length: 2),
                        ],
                        kind: .bold
                    ))
                    scanInline(units, start: innerStart, end: closeStart, allowBold: false, allowItalic: allowItalic, into: &runs)
                    i = closeEnd
                    continue
                }
                i += 2
                continue
            }

            // 斜体（*...*）
            if allowItalic && u == ASCII.asterisk && !(i + 1 < end && units[i + 1] == ASCII.asterisk) {
                let innerStart = i + 1
                if innerStart < end && !isInlineSpace(units[innerStart]) && units[innerStart] != ASCII.asterisk,
                   let closeStart = findClosingSingleDelimiter(units, from: innerStart, end: end, delimiter: ASCII.asterisk, requireWordBoundary: false) {
                    let closeEnd = closeStart + 1
                    runs.append(MarkdownStyleRun(
                        range: NSRange(location: i, length: closeEnd - i),
                        syntaxRanges: [
                            NSRange(location: i, length: 1),
                            NSRange(location: closeStart, length: 1),
                        ],
                        kind: .italic
                    ))
                    scanInline(units, start: innerStart, end: closeStart, allowBold: allowBold, allowItalic: false, into: &runs)
                    i = closeEnd
                    continue
                }
            }

            // 斜体（_..._、snake_case の途中は除外）
            if allowItalic && u == ASCII.underscore && !(i + 1 < end && units[i + 1] == ASCII.underscore) {
                let leftOK = i == start || !isASCIIWordChar(units[i - 1])
                let innerStart = i + 1
                if leftOK && innerStart < end && !isInlineSpace(units[innerStart]) && units[innerStart] != ASCII.underscore,
                   let closeStart = findClosingSingleDelimiter(units, from: innerStart, end: end, delimiter: ASCII.underscore, requireWordBoundary: true) {
                    let closeEnd = closeStart + 1
                    runs.append(MarkdownStyleRun(
                        range: NSRange(location: i, length: closeEnd - i),
                        syntaxRanges: [
                            NSRange(location: i, length: 1),
                            NSRange(location: closeStart, length: 1),
                        ],
                        kind: .italic
                    ))
                    scanInline(units, start: innerStart, end: closeStart, allowBold: allowBold, allowItalic: false, into: &runs)
                    i = closeEnd
                    continue
                }
            }

            i += 1
        }
    }

    private static func findClosingBackticks(_ units: [UInt16], from start: Int, end: Int, count: Int) -> Int? {
        var i = start
        while i < end {
            if units[i] == ASCII.backtick {
                var runEnd = i
                while runEnd < end && units[runEnd] == ASCII.backtick {
                    runEnd += 1
                }
                if runEnd - i == count {
                    return i
                }
                i = runEnd
            } else {
                i += 1
            }
        }
        return nil
    }

    private struct MatchedLink {
        let fullRange: NSRange
        let openBracketRange: NSRange
        let urlPartRange: NSRange
    }

    private static func matchMarkdownLink(_ units: [UInt16], from start: Int, end: Int) -> MatchedLink? {
        var i = start + 1
        var closeBracket: Int?
        while i < end {
            if units[i] == ASCII.backslash, i + 1 < end {
                i += 2
                continue
            }
            if units[i] == ASCII.openBracket { return nil }
            if units[i] == ASCII.closeBracket {
                closeBracket = i
                break
            }
            i += 1
        }
        guard let closeB = closeBracket, closeB > start + 1 else { return nil }
        guard closeB + 1 < end && units[closeB + 1] == ASCII.openParen else { return nil }

        var j = closeB + 2
        var parenDepth = 0
        var closeParen: Int?
        while j < end {
            let u = units[j]
            if isInlineSpace(u) { return nil }
            if u == ASCII.openParen {
                parenDepth += 1
            } else if u == ASCII.closeParen {
                if parenDepth == 0 {
                    closeParen = j
                    break
                }
                parenDepth -= 1
            }
            j += 1
        }
        guard let closeP = closeParen, closeP > closeB + 2 else { return nil }
        return MatchedLink(
            fullRange: NSRange(location: start, length: (closeP + 1) - start),
            openBracketRange: NSRange(location: start, length: 1),
            urlPartRange: NSRange(location: closeB, length: (closeP + 1) - closeB)
        )
    }

    private static let httpPrefix: [UInt16] = Array("http://".utf16)
    private static let httpsPrefix: [UInt16] = Array("https://".utf16)

    private static func matchBareURL(_ units: [UInt16], from start: Int, segmentStart: Int, end: Int) -> NSRange? {
        if start > segmentStart {
            let prev = units[start - 1]
            if isASCIIWordChar(prev) { return nil }
            // `[label](https://...` のように閉じ括弧がない未終端リンクの途中は素の URL として拾わない
            if prev == ASCII.openParen && start >= segmentStart + 2 && units[start - 2] == ASCII.closeBracket {
                return nil
            }
        }
        let prefixLen: Int
        if hasPrefix(units, at: start, end: end, prefix: httpsPrefix) {
            prefixLen = httpsPrefix.count
        } else if hasPrefix(units, at: start, end: end, prefix: httpPrefix) {
            prefixLen = httpPrefix.count
        } else {
            return nil
        }
        var j = start + prefixLen
        while j < end && !isInlineSpace(units[j]) && units[j] != 0x3000 { // 全角スペースも区切り
            j += 1
        }
        // 文末の句読点や閉じ括弧は URL の一部に含めない
        while j > start + prefixLen && isTrailingURLPunctuation(units[j - 1]) {
            j -= 1
        }
        guard j > start + prefixLen else { return nil }
        return NSRange(location: start, length: j - start)
    }

    private static func hasPrefix(_ units: [UInt16], at start: Int, end: Int, prefix: [UInt16]) -> Bool {
        guard start + prefix.count <= end else { return false }
        for offset in 0 ..< prefix.count {
            if units[start + offset] != prefix[offset] { return false }
        }
        return true
    }

    private static func isTrailingURLPunctuation(_ u: UInt16) -> Bool {
        switch u {
        case 0x2E, 0x2C, 0x3B, 0x3A, 0x21, 0x3F, 0x29, 0x5D, 0x3E, // . , ; : ! ? ) ] >
             0x3001, 0x3002, 0x300D, 0x300F, 0xFF09:                // 、 。 」 』 ）
            true
        default:
            false
        }
    }

    private static func findClosingTripleAsterisk(_ units: [UInt16], from start: Int, end: Int) -> Int? {
        var i = start
        while i + 2 < end {
            if units[i] == ASCII.backslash, i + 1 < end {
                i += 2
                continue
            }
            if units[i] == ASCII.backtick {
                i = skipInlineCode(units, from: i, end: end)
                continue
            }
            if units[i] == ASCII.asterisk && units[i + 1] == ASCII.asterisk && units[i + 2] == ASCII.asterisk,
               i > start && !isInlineSpace(units[i - 1]) {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findClosingDoubleDelimiter(
        _ units: [UInt16],
        from start: Int,
        end: Int,
        delimiter: UInt16,
        requireWordBoundary: Bool
    ) -> Int? {
        var i = start
        while i + 1 < end {
            if units[i] == ASCII.backslash, i + 1 < end {
                i += 2
                continue
            }
            if units[i] == ASCII.backtick {
                i = skipInlineCode(units, from: i, end: end)
                continue
            }
            if units[i] == delimiter && units[i + 1] == delimiter && i > start && !isInlineSpace(units[i - 1]) {
                let after = i + 2
                if !requireWordBoundary || after == end || !isASCIIWordChar(units[after]) {
                    return i
                }
            }
            i += 1
        }
        return nil
    }

    private static func findClosingSingleDelimiter(
        _ units: [UInt16],
        from start: Int,
        end: Int,
        delimiter: UInt16,
        requireWordBoundary: Bool
    ) -> Int? {
        var i = start
        while i < end {
            if units[i] == ASCII.backslash, i + 1 < end {
                i += 2
                continue
            }
            if units[i] == ASCII.backtick {
                i = skipInlineCode(units, from: i, end: end)
                continue
            }
            if units[i] == delimiter {
                // 二重記号（** / __）は太字用なので読み飛ばす
                if i + 1 < end && units[i + 1] == delimiter {
                    i += 2
                    continue
                }
                if i > start && !isInlineSpace(units[i - 1]) {
                    let after = i + 1
                    if !requireWordBoundary || after == end || !isASCIIWordChar(units[after]) {
                        return i
                    }
                }
            }
            i += 1
        }
        return nil
    }

    private static func skipInlineCode(_ units: [UInt16], from start: Int, end: Int) -> Int {
        var tickEnd = start
        while tickEnd < end && units[tickEnd] == ASCII.backtick {
            tickEnd += 1
        }
        let count = tickEnd - start
        if let close = findClosingBackticks(units, from: tickEnd, end: end, count: count) {
            return close + count
        }
        return tickEnd
    }

    private static func isInlineSpace(_ u: UInt16) -> Bool {
        u == ASCII.space || u == ASCII.tab
    }

    private static func isASCIIDigit(_ u: UInt16) -> Bool {
        u >= ASCII.zero && u <= ASCII.nine
    }

    private static func isASCIIWordChar(_ u: UInt16) -> Bool {
        (u >= 0x30 && u <= 0x39) || (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u == ASCII.underscore
    }

    private static func isASCIIPunctuation(_ u: UInt16) -> Bool {
        (u >= 0x21 && u <= 0x2F) || (u >= 0x3A && u <= 0x40) || (u >= 0x5B && u <= 0x60) || (u >= 0x7B && u <= 0x7E)
    }
}
