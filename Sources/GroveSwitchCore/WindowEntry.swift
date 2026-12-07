import CoreGraphics
import Foundation

/// スイッチャーに表示する 1 ウィンドウ分の情報。
public struct WindowEntry: Identifiable, Hashable, Sendable {
    public let windowID: CGWindowID
    public let pid: pid_t
    public let appName: String
    public let bundleID: String?
    public let title: String
    public let isMinimized: Bool
    public let isHidden: Bool
    public var lastActivated: Date?

    public var id: CGWindowID { windowID }

    /// 最小化またはアプリ非表示のとき、カード側で薄く見せるための判定。
    public var isDimmed: Bool { isMinimized || isHidden }

    /// ウィンドウ題名が空のときでも見分けられるよう、アプリ名へフォールバックする。
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? appName : trimmed
    }

    public init(
        windowID: CGWindowID,
        pid: pid_t,
        appName: String,
        bundleID: String?,
        title: String,
        isMinimized: Bool = false,
        isHidden: Bool = false,
        lastActivated: Date? = nil
    ) {
        self.windowID = windowID
        self.pid = pid
        self.appName = appName
        self.bundleID = bundleID
        self.title = title
        self.isMinimized = isMinimized
        self.isHidden = isHidden
        self.lastActivated = lastActivated
    }
}
