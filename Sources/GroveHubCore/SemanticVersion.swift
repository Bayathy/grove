import Foundation

/// Grove のバージョン番号（例: `v0.3.0`、`0.2.1-rc.1`）。
/// 先頭の `v` / `V` を剥がし、ドット区切りの数値とプレリリース識別子を SemVer の順で比較する。
public struct SemanticVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public enum PrereleaseIdentifier: Comparable, Hashable, Sendable, CustomStringConvertible {
        case numeric(Int)
        case alphanumeric(String)

        public var description: String {
            switch self {
            case .numeric(let value): String(value)
            case .alphanumeric(let value): value
            }
        }

        public static func < (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.numeric(let a), .numeric(let b)):
                return a < b
            case (.numeric, .alphanumeric):
                // SemVer 2.0.0: 数値識別子は英数字識別子より前に並べる
                return true
            case (.alphanumeric, .numeric):
                return false
            case (.alphanumeric(let a), .alphanumeric(let b)):
                return a < b
            }
        }
    }

    public let numbers: [Int]
    public let prerelease: [PrereleaseIdentifier]

    public var isPrerelease: Bool { !prerelease.isEmpty }

    public var description: String {
        let core = numbers.map(String.init).joined(separator: ".")
        if prerelease.isEmpty { return core }
        return core + "-" + prerelease.map(\.description).joined(separator: ".")
    }

    /// 先頭の `v` / `V` を取り除いた文字列を返す。バージョン表記として読めない場合は nil。
    public static func stripLeadingV(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    public init?(parsing raw: String) {
        let stripped = Self.stripLeadingV(raw)
        guard !stripped.isEmpty else { return nil }

        // `+` 以降のビルドメタデータは順序比較に影響しないため取り除く
        let withoutBuild: Substring
        if let plusIndex = stripped.firstIndex(of: "+") {
            withoutBuild = stripped[..<plusIndex]
        } else {
            withoutBuild = stripped[...]
        }
        guard !withoutBuild.isEmpty else { return nil }

        let corePart: Substring
        let prereleasePart: Substring?
        if let dashIndex = withoutBuild.firstIndex(of: "-") {
            corePart = withoutBuild[..<dashIndex]
            let tail = withoutBuild[withoutBuild.index(after: dashIndex)...]
            guard !tail.isEmpty else { return nil }
            prereleasePart = tail
        } else {
            corePart = withoutBuild
            prereleasePart = nil
        }

        let rawNumbers = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard !rawNumbers.isEmpty else { return nil }
        var parsedNumbers: [Int] = []
        parsedNumbers.reserveCapacity(rawNumbers.count)
        for token in rawNumbers {
            guard !token.isEmpty,
                  token.allSatisfy(\.isASCII),
                  token.allSatisfy(\.isNumber),
                  let value = Int(token) else {
                return nil
            }
            parsedNumbers.append(value)
        }

        var parsedPrerelease: [PrereleaseIdentifier] = []
        if let prereleasePart {
            let tokens = prereleasePart.split(separator: ".", omittingEmptySubsequences: false)
            guard !tokens.isEmpty else { return nil }
            for token in tokens {
                guard !token.isEmpty else { return nil }
                if token.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(token) {
                    parsedPrerelease.append(.numeric(value))
                } else {
                    parsedPrerelease.append(.alphanumeric(String(token)))
                }
            }
        }

        self.numbers = parsedNumbers
        self.prerelease = parsedPrerelease
    }

    /// 末尾の 0 を除いた正規化数値列。`0.2` と `0.2.0` が `Equatable` / `Hashable` / `Comparable` で一貫するよう使う。
    private var normalizedNumbers: [Int] {
        var trimmed = numbers
        while trimmed.count > 1, trimmed.last == 0 {
            trimmed.removeLast()
        }
        return trimmed
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.normalizedNumbers == rhs.normalizedNumbers && lhs.prerelease == rhs.prerelease
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(normalizedNumbers)
        hasher.combine(prerelease)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        let count = max(lhs.numbers.count, rhs.numbers.count)
        for i in 0..<count {
            let a = i < lhs.numbers.count ? lhs.numbers[i] : 0
            let b = i < rhs.numbers.count ? rhs.numbers[i] : 0
            if a != b { return a < b }
        }

        // 数値部が同じなら、プレリリースは正式版より古い
        switch (lhs.prerelease.isEmpty, rhs.prerelease.isEmpty) {
        case (true, true):
            return false
        case (false, true):
            return true
        case (true, false):
            return false
        case (false, false):
            let minCount = min(lhs.prerelease.count, rhs.prerelease.count)
            for i in 0..<minCount {
                if lhs.prerelease[i] != rhs.prerelease[i] {
                    return lhs.prerelease[i] < rhs.prerelease[i]
                }
            }
            return lhs.prerelease.count < rhs.prerelease.count
        }
    }
}

/// ダッシュボード起動時の自動アップデート確認の頻度を制御する。
public enum UpdateSchedule {
    public static let defaultMinimumInterval: TimeInterval = 3600

    public static func shouldAutoCheck(
        lastCheckedAt: Date?,
        now: Date,
        minimumInterval: TimeInterval = defaultMinimumInterval
    ) -> Bool {
        guard let lastCheckedAt else { return true }
        return now.timeIntervalSince(lastCheckedAt) >= minimumInterval
    }
}
