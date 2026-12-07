import CoreGraphics
import Foundation

/// スイッチャーの操作イベント。キー入力・マウス操作・一覧更新を純粋な値として受ける。
public enum SwitcherEvent: Equatable, Sendable {
    case open([WindowEntry])
    case next
    case previous
    case left
    case right
    case up(columns: Int)
    case down(columns: Int)
    case hover(Int)
    case commit
    case cancel
    case closeSelected
    case minimizeSelected
    case quitSelectedApp
    case entriesChanged([WindowEntry])
}

/// 状態遷移の結果として AppKit 側で実行すべき副作用。
public enum SwitcherEffect: Equatable, Sendable {
    case focus(CGWindowID)
    case close(CGWindowID)
    case minimize(CGWindowID)
    case terminate(pid_t)
}

/// ウィンドウスイッチャーの表示状態と選択位置の純粋なリデューサ。
public struct SwitcherState: Equatable, Sendable {
    public var isOpen: Bool
    public var selection: Int?
    public var entries: [WindowEntry]

    public init(isOpen: Bool = false, selection: Int? = nil, entries: [WindowEntry] = []) {
        self.isOpen = isOpen
        self.selection = selection
        self.entries = entries
    }

    public var selectedEntry: WindowEntry? {
        guard let selection, entries.indices.contains(selection) else { return nil }
        return entries[selection]
    }

    /// イベントを適用して状態を更新し、実行すべき副作用を返す。
    @discardableResult
    public mutating func reduce(_ event: SwitcherEvent) -> [SwitcherEffect] {
        switch event {
        case let .open(newEntries):
            isOpen = true
            entries = newEntries
            selection = MRUOrder.initialSelection(count: newEntries.count)
            return []

        case .next:
            guard isOpen, !entries.isEmpty else { return [] }
            if let current = selection, entries.indices.contains(current) {
                selection = (current + 1) % entries.count
            } else {
                selection = 0
            }
            return []

        case .previous:
            guard isOpen, !entries.isEmpty else { return [] }
            if let current = selection, entries.indices.contains(current) {
                selection = (current - 1 + entries.count) % entries.count
            } else {
                selection = entries.count - 1
            }
            return []

        case .left:
            guard isOpen, !entries.isEmpty else { return [] }
            if let current = selection, entries.indices.contains(current) {
                selection = max(0, current - 1)
            } else {
                selection = 0
            }
            return []

        case .right:
            guard isOpen, !entries.isEmpty else { return [] }
            if let current = selection, entries.indices.contains(current) {
                selection = min(entries.count - 1, current + 1)
            } else {
                selection = 0
            }
            return []

        case let .up(columns):
            guard isOpen, !entries.isEmpty else { return [] }
            let cols = max(1, columns)
            guard let current = selection, entries.indices.contains(current) else {
                selection = 0
                return []
            }
            if current >= cols {
                selection = current - cols
            }
            return []

        case let .down(columns):
            guard isOpen, !entries.isEmpty else { return [] }
            let cols = max(1, columns)
            guard let current = selection, entries.indices.contains(current) else {
                selection = 0
                return []
            }
            let currentRow = current / cols
            let lastRow = (entries.count - 1) / cols
            if currentRow < lastRow {
                // 最下行の枚数が列数より少ないときも、下の行の末尾カードへ移れるように丸める
                selection = min(current + cols, entries.count - 1)
            }
            return []

        case let .hover(index):
            guard isOpen, entries.indices.contains(index) else { return [] }
            selection = index
            return []

        case .commit:
            guard isOpen else { return [] }
            let target = selectedEntry?.windowID
            isOpen = false
            selection = nil
            entries = []
            if let target {
                return [.focus(target)]
            }
            return []

        case .cancel:
            guard isOpen else { return [] }
            isOpen = false
            selection = nil
            entries = []
            return []

        case .closeSelected:
            guard isOpen, let target = selectedEntry else { return [] }
            return [.close(target.windowID)]

        case .minimizeSelected:
            guard isOpen, let target = selectedEntry else { return [] }
            return [.minimize(target.windowID)]

        case .quitSelectedApp:
            guard isOpen, let target = selectedEntry else { return [] }
            return [.terminate(target.pid)]

        case let .entriesChanged(newEntries):
            guard isOpen else {
                entries = newEntries
                selection = nil
                return []
            }
            let previousWindowID = selectedEntry?.windowID
            let previousIndex = selection
            entries = newEntries
            guard !newEntries.isEmpty else {
                selection = nil
                return []
            }
            // 一覧の増減や並べ替えが起きても、同じウィンドウを指し続ける
            if let previousWindowID,
               let preserved = newEntries.firstIndex(where: { $0.windowID == previousWindowID }) {
                selection = preserved
            } else if let previousIndex {
                selection = min(previousIndex, newEntries.count - 1)
            } else {
                selection = MRUOrder.initialSelection(count: newEntries.count)
            }
            return []
        }
    }
}

/// パネルとグリッドの列数・寸法計算。リデューサの ↑↓ 移動と描画側で同じ列数を使うために共有する。
public enum SwitcherLayout {
    public static let cardWidth: CGFloat = 208
    public static let cardHeight: CGFloat = 158
    public static let gridSpacing: CGFloat = 12
    public static let panelPadding: CGFloat = 18
    public static let maxColumns = 6

    /// 画面の有効幅から、カードグリッドに並べる列数を決める。
    public static func columns(entryCount: Int, availableWidth: CGFloat) -> Int {
        guard entryCount > 0 else { return 1 }
        let usableWidth = max(cardWidth + panelPadding * 2, availableWidth * 0.84)
        let fitting = Int((usableWidth - panelPadding * 2 + gridSpacing) / (cardWidth + gridSpacing))
        let capped = max(1, min(maxColumns, fitting))
        return min(entryCount, capped)
    }

    public static func rows(entryCount: Int, columns: Int) -> Int {
        guard entryCount > 0 else { return 0 }
        let cols = max(1, columns)
        return (entryCount + cols - 1) / cols
    }

    /// エントリ数と画面サイズからパネルの外寸を決める。上限を超えるときは縦スクロールにする。
    public static func panelSize(entryCount: Int, availableSize: CGSize) -> CGSize {
        guard entryCount > 0 else {
            return CGSize(width: 300, height: 112)
        }
        let cols = columns(entryCount: entryCount, availableWidth: availableSize.width)
        let rowCount = rows(entryCount: entryCount, columns: cols)
        let width = panelPadding * 2 + CGFloat(cols) * cardWidth + CGFloat(max(0, cols - 1)) * gridSpacing
        let fullHeight = panelPadding * 2 + CGFloat(rowCount) * cardHeight + CGFloat(max(0, rowCount - 1)) * gridSpacing
        let maxHeight = max(cardHeight + panelPadding * 2, floor(availableSize.height * 0.78))
        return CGSize(width: width, height: min(fullHeight, maxHeight))
    }
}
