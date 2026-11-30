import Foundation

/// 保存ファイル名の生成。`{date}` `{time}` `{type}` を置換する。
public enum FileNaming {
    public static let defaultPattern = "Grove Capture {date} {time}"

    public static func name(
        pattern: String, date: Date, kind: String, ext: String,
        calendar: Calendar = .current, timeZone: TimeZone = .current
    ) -> String {
        var cal = calendar
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let dateString = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let timeString = String(format: "%02d.%02d.%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        let raw = (pattern.isEmpty ? defaultPattern : pattern)
            .replacingOccurrences(of: "{date}", with: dateString)
            .replacingOccurrences(of: "{time}", with: timeString)
            .replacingOccurrences(of: "{type}", with: kind)
        // パス区切りやコロンはファイル名として扱えないので置き換える
        let sanitized = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(sanitized.isEmpty ? "Grove Capture" : sanitized).\(ext)"
    }

    /// 同名ファイルがあれば ` 2` ` 3` … を付けて衝突を避ける。
    public static func uniqueURL(in directory: URL, fileName: String, exists: (URL) -> Bool = {
        FileManager.default.fileExists(atPath: $0.path)
    }) -> URL {
        let candidate = directory.appendingPathComponent(fileName)
        guard exists(candidate) else { return candidate }
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var n = 2
        while true {
            let url = directory.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            if !exists(url) { return url }
            n += 1
        }
    }
}
