import CoreGraphics
import Foundation

/// ウィンドウ一覧の絞り込みと最近使った順（MRU）の並べ替え。
///
/// フォーカス履歴のあるウィンドウを新しい順に先頭へ並べ、まだ一度もフォーカスを見ていない
/// ウィンドウはその後に CGWindowList の z-order 順で並べる。
public enum MRUOrder {
    /// 除外アプリ・現在スペース絞り込みを適用したうえで MRU 順に並べる。
    public static func arrange(
        _ entries: [WindowEntry],
        excludedBundleIDs: Set<String> = [],
        currentSpaceOnly: Bool = false,
        visibleWindowIDs: Set<CGWindowID> = []
    ) -> [WindowEntry] {
        let filtered = filter(
            entries,
            excludedBundleIDs: excludedBundleIDs,
            currentSpaceOnly: currentSpaceOnly,
            visibleWindowIDs: visibleWindowIDs
        )
        return sort(filtered)
    }

    /// 除外アプリリストと「現在のスペースのみ」フィルタを適用する。元の z-order は保つ。
    public static func filter(
        _ entries: [WindowEntry],
        excludedBundleIDs: Set<String> = [],
        currentSpaceOnly: Bool = false,
        visibleWindowIDs: Set<CGWindowID> = []
    ) -> [WindowEntry] {
        entries.filter { entry in
            if let bundleID = entry.bundleID, excludedBundleIDs.contains(bundleID) {
                return false
            }
            if currentSpaceOnly && !visibleWindowIDs.contains(entry.windowID) {
                return false
            }
            return true
        }
    }

    /// `lastActivated` 降順、同じ時刻や未記録どうしは元の配列順（z-order 昇順）で並べる。
    public static func sort(_ entries: [WindowEntry]) -> [WindowEntry] {
        entries.enumerated()
            .sorted { lhs, rhs in
                switch (lhs.element.lastActivated, rhs.element.lastActivated) {
                case let (lDate?, rDate?):
                    if lDate != rDate { return lDate > rDate }
                    return lhs.offset < rhs.offset
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                case (.none, .none):
                    return lhs.offset < rhs.offset
                }
            }
            .map(\.element)
    }

    /// ⌘Tab と同じく、先頭が現在のウィンドウなので 2 枚以上あるときは直前のウィンドウ（index 1）を選ぶ。
    public static func initialSelection(count: Int) -> Int? {
        guard count > 0 else { return nil }
        return count >= 2 ? 1 : 0
    }
}
