import CoreGraphics
import Foundation
import GroveSwitchCore
import Testing

@Suite struct MRUOrderTests {
    private func makeEntry(
        id: CGWindowID,
        pid: pid_t = 100,
        app: String = "App",
        bundleID: String? = "com.example.app",
        title: String = "Window",
        minimized: Bool = false,
        hidden: Bool = false,
        lastActivated: Date? = nil
    ) -> WindowEntry {
        WindowEntry(
            windowID: id,
            pid: pid,
            appName: app,
            bundleID: bundleID,
            title: title,
            isMinimized: minimized,
            isHidden: hidden,
            lastActivated: lastActivated
        )
    }

    @Test func sortsByLastActivatedDescendingThenZOrder() {
        let base = Date(timeIntervalSince1970: 1_000)
        let entries = [
            makeEntry(id: 1, title: "z0-unseen", lastActivated: nil),
            makeEntry(id: 2, title: "older", lastActivated: base),
            makeEntry(id: 3, title: "newest", lastActivated: base.addingTimeInterval(20)),
            makeEntry(id: 4, title: "tie-first", lastActivated: base.addingTimeInterval(10)),
            makeEntry(id: 5, title: "z4-unseen", lastActivated: nil),
            makeEntry(id: 6, title: "tie-second", lastActivated: base.addingTimeInterval(10)),
        ]

        let sorted = MRUOrder.sort(entries)
        #expect(sorted.map(\.windowID) == [3, 4, 6, 2, 1, 5])
    }

    @Test func excludesMatchingBundleIDsOnly() {
        let entries = [
            makeEntry(id: 1, bundleID: "com.apple.Safari"),
            makeEntry(id: 2, bundleID: "com.apple.finder"),
            makeEntry(id: 3, bundleID: nil),
            makeEntry(id: 4, bundleID: "com.apple.Terminal"),
        ]

        let filtered = MRUOrder.arrange(
            entries,
            excludedBundleIDs: ["com.apple.finder", "com.apple.Terminal"]
        )
        #expect(filtered.map(\.windowID) == [1, 3])
    }

    @Test func filtersToCurrentSpaceWhenEnabled() {
        let base = Date(timeIntervalSince1970: 2_000)
        let entries = [
            makeEntry(id: 10, lastActivated: base.addingTimeInterval(30)),
            makeEntry(id: 20, lastActivated: base.addingTimeInterval(20)),
            makeEntry(id: 30, lastActivated: base.addingTimeInterval(10)),
        ]

        let allSpaces = MRUOrder.arrange(
            entries,
            currentSpaceOnly: false,
            visibleWindowIDs: [20]
        )
        #expect(allSpaces.map(\.windowID) == [10, 20, 30])

        let currentSpace = MRUOrder.arrange(
            entries,
            currentSpaceOnly: true,
            visibleWindowIDs: [10, 30]
        )
        #expect(currentSpace.map(\.windowID) == [10, 30])
    }

    @Test func initialSelectionMatchesCommandTabConvention() {
        #expect(MRUOrder.initialSelection(count: 0) == nil)
        #expect(MRUOrder.initialSelection(count: 1) == 0)
        #expect(MRUOrder.initialSelection(count: 2) == 1)
        #expect(MRUOrder.initialSelection(count: 10) == 1)
    }

    @Test func displayTitleFallsBackToAppNameWhenEmpty() {
        let blank = makeEntry(id: 1, app: "Finder", title: "   ")
        let named = makeEntry(id: 2, app: "Finder", title: "ドキュメント")
        #expect(blank.displayTitle == "Finder")
        #expect(named.displayTitle == "ドキュメント")
        #expect(!blank.isDimmed)
        #expect(makeEntry(id: 3, minimized: true).isDimmed)
        #expect(makeEntry(id: 4, hidden: true).isDimmed)
    }
}

@Suite struct SwitcherStateTests {
    private func sampleEntries(_ count: Int) -> [WindowEntry] {
        (0..<count).map { idx in
            WindowEntry(
                windowID: CGWindowID(100 + idx),
                pid: pid_t(200 + idx),
                appName: "App\(idx)",
                bundleID: "com.example.app\(idx)",
                title: "Window \(idx)"
            )
        }
    }

    @Test func openSetsInitialSelection() {
        var empty = SwitcherState()
        #expect(empty.reduce(.open([])) == [])
        #expect(empty.isOpen)
        #expect(empty.selection == nil)

        var single = SwitcherState()
        #expect(single.reduce(.open(sampleEntries(1))) == [])
        #expect(single.isOpen)
        #expect(single.selection == 0)

        var multiple = SwitcherState()
        #expect(multiple.reduce(.open(sampleEntries(4))) == [])
        #expect(multiple.isOpen)
        #expect(multiple.selection == 1)
    }

    @Test func nextAndPreviousWrapAround() {
        var state = SwitcherState()
        state.reduce(.open(sampleEntries(3)))
        #expect(state.selection == 1)

        state.reduce(.next)
        #expect(state.selection == 2)
        state.reduce(.next)
        #expect(state.selection == 0)

        state.reduce(.previous)
        #expect(state.selection == 2)
        state.reduce(.previous)
        #expect(state.selection == 1)
    }

    @Test func gridMovementHandlesBoundariesAndPartialLastRow() {
        // 5 枚・3 列: [0, 1, 2] / [3, 4]
        var state = SwitcherState()
        state.reduce(.open(sampleEntries(5)))
        #expect(state.selection == 1)

        state.reduce(.left)
        #expect(state.selection == 0)
        state.reduce(.left)
        #expect(state.selection == 0)

        state.reduce(.right)
        state.reduce(.right)
        #expect(state.selection == 2)

        // 右上の 2 から下へ移ると、2 行目の末尾（4）へ着地する
        state.reduce(.down(columns: 3))
        #expect(state.selection == 4)

        // 最下行でさらに下へ押しても動かない
        state.reduce(.down(columns: 3))
        #expect(state.selection == 4)

        // 末尾で右へ押しても動かない
        state.reduce(.right)
        #expect(state.selection == 4)

        // 4 から上へ戻ると 1
        state.reduce(.up(columns: 3))
        #expect(state.selection == 1)

        // 先頭行でさらに上へ押しても動かない
        state.reduce(.up(columns: 3))
        #expect(state.selection == 1)

        // 0 以下の列数を渡されても安全に 1 列として扱う
        state.reduce(.down(columns: 0))
        #expect(state.selection == 2)
    }

    @Test func hoverSelectsValidIndexOnly() {
        var state = SwitcherState()
        state.reduce(.open(sampleEntries(3)))

        state.reduce(.hover(2))
        #expect(state.selection == 2)

        state.reduce(.hover(-1))
        #expect(state.selection == 2)

        state.reduce(.hover(99))
        #expect(state.selection == 2)
    }

    @Test func commitAndCancelEmitExpectedEffectsAndResetState() {
        var state = SwitcherState()
        let entries = sampleEntries(3)
        state.reduce(.open(entries))
        state.reduce(.next) // index 2 -> windowID 102

        let commitEffects = state.reduce(.commit)
        #expect(commitEffects == [.focus(102)])
        #expect(!state.isOpen)
        #expect(state.selection == nil)
        #expect(state.entries.isEmpty)

        // 閉じた状態での操作は無視される
        #expect(state.reduce(.next) == [])
        #expect(state.reduce(.commit) == [])

        // 空のまま確定しても副作用なし
        state.reduce(.open([]))
        #expect(state.reduce(.commit) == [])
        #expect(!state.isOpen)

        // Esc 取り消しは副作用なしで閉じる
        state.reduce(.open(entries))
        #expect(state.reduce(.cancel) == [])
        #expect(!state.isOpen)
        #expect(state.selection == nil)
        #expect(state.entries.isEmpty)
    }

    @Test func closeMinimizeAndQuitEmitEffectsWithoutClosingSwitcher() {
        var state = SwitcherState()
        let entries = sampleEntries(3)
        state.reduce(.open(entries)) // selection = 1 -> windowID 101, pid 201

        #expect(state.reduce(.closeSelected) == [.close(101)])
        #expect(state.isOpen)
        #expect(state.selection == 1)

        #expect(state.reduce(.minimizeSelected) == [.minimize(101)])
        #expect(state.isOpen)

        #expect(state.reduce(.quitSelectedApp) == [.terminate(201)])
        #expect(state.isOpen)
    }

    @Test func selectionFollowsSameWindowIDAcrossEntriesChanged() {
        var state = SwitcherState()
        let entries = sampleEntries(4) // 100, 101, 102, 103
        state.reduce(.open(entries))
        state.reduce(.hover(2)) // windowID 102

        // 先頭へ別ウィンドウが増え、並びが変わっても windowID 102 を追い続ける
        let reordered = [entries[3], entries[2], entries[0]] // 103, 102, 100
        state.reduce(.entriesChanged(reordered))
        #expect(state.selection == 1)
        #expect(state.selectedEntry?.windowID == 102)

        // 選んでいた 102 が閉じられたときは、同じ位置（または末尾）に丸める
        state.reduce(.entriesChanged([entries[3], entries[0]])) // 103, 100
        #expect(state.selection == 1)
        #expect(state.selectedEntry?.windowID == 100)

        // 末尾の 100 がさらに消えたら index 0 に丸める
        state.reduce(.entriesChanged([entries[3]])) // 103
        #expect(state.selection == 0)
        #expect(state.selectedEntry?.windowID == 103)

        // 全消滅したら selection は nil
        state.reduce(.entriesChanged([]))
        #expect(state.selection == nil)
        #expect(state.isOpen)
    }

    @Test func layoutCalculatesColumnsAndPanelSize() {
        #expect(SwitcherLayout.columns(entryCount: 0, availableWidth: 1440) == 1)
        #expect(SwitcherLayout.columns(entryCount: 2, availableWidth: 1440) == 2)
        #expect(SwitcherLayout.columns(entryCount: 8, availableWidth: 1440) == 5)
        #expect(SwitcherLayout.rows(entryCount: 8, columns: 5) == 2)

        let many = SwitcherLayout.panelSize(entryCount: 30, availableSize: CGSize(width: 1440, height: 900))
        #expect(many.height <= floor(900 * 0.78))
    }
}
