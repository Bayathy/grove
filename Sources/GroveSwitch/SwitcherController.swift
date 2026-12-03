import AppKit
import Carbon.HIToolbox
import GroveSwitchCore
import Observation
import SwiftUI

/// スイッチャーパネルの表示・状態遷移・副作用実行（フォーカス・閉じる・最小化・終了）を統括する。
@MainActor @Observable
final class SwitcherController: NSObject, NSWindowDelegate {
    private(set) var state = SwitcherState()
    private(set) var missingPermissions: [SwitchPermission] = []
    private(set) var isSticky = false
    private(set) var currentColumns = 1

    let preferences: SwitchPreferences
    let thumbnailCache: ThumbnailCache
    @ObservationIgnored let mruTracker: MRUTracker

    @ObservationIgnored private var panel: SwitcherPanel?
    @ObservationIgnored private var openMouseLocation: CGPoint = .zero
    @ObservationIgnored private var mouseMovedSinceOpen = false
    @ObservationIgnored private var refreshEntriesTask: Task<Void, Never>?

    var window: NSPanel? { panel }
    var isPanelOpen: Bool { state.isOpen || !missingPermissions.isEmpty }

    init(
        preferences: SwitchPreferences,
        mruTracker: MRUTracker,
        thumbnailCache: ThumbnailCache = ThumbnailCache()
    ) {
        self.preferences = preferences
        self.mruTracker = mruTracker
        self.thumbnailCache = thumbnailCache
        super.init()
    }

    /// 起動時にパネルと SwiftUI ホスティングビューを先行生成しておき、初回 ⌥Tab の表示を 50 ms 以内に収める。
    func prewarmPanel() {
        if panel == nil {
            panel = makePanel()
        }
    }

    /// トリガーキー（既定 ⌥Tab）からホールドモードで開く。修飾キーを離すと確定する。
    func openFromTrigger(reverse: Bool = false, startedAt: ContinuousClock.Instant = .now) {
        open(sticky: false, reverse: reverse, startedAt: startedAt)
    }

    /// URL スキームやメニューバーからスティッキーモードで開く。Enter・クリック・Esc まで開いたまま保つ。
    func openSticky(startedAt: ContinuousClock.Instant = .now) {
        open(sticky: true, reverse: false, startedAt: startedAt)
    }

    private func open(sticky: Bool, reverse: Bool, startedAt: ContinuousClock.Instant) {
        let missing = SwitchPermission.missingPermissions()
        if !missing.isEmpty {
            showMissingPermissions(missing, startedAt: startedAt)
            return
        }

        missingPermissions = []
        isSticky = sticky
        mruTracker.refreshObserversIfNeeded()

        let enumerated = WindowEnumerator.enumerate(mruDates: mruTracker.snapshot())
        mruTracker.prune(keeping: enumerated.allKnownWindowIDs)

        let arranged = MRUOrder.arrange(
            enumerated.entries,
            excludedBundleIDs: preferences.excludedSet,
            currentSpaceOnly: preferences.currentSpaceOnly,
            visibleWindowIDs: enumerated.visibleWindowIDs
        )

        let screen = pointerScreen()
        currentColumns = SwitcherLayout.columns(
            entryCount: arranged.count,
            availableWidth: screen.visibleFrame.width
        )

        state.reduce(.open(arranged))
        if reverse, arranged.count >= 2 {
            // ⌥⇧Tab で開いたときは末尾のウィンドウを選ぶ（index 1 → 0 → count - 1）
            state.reduce(.previous)
            state.reduce(.previous)
        }

        openMouseLocation = NSEvent.mouseLocation
        mouseMovedSinceOpen = false

        let size = SwitcherLayout.panelSize(entryCount: arranged.count, availableSize: screen.visibleFrame.size)
        presentPanel(size: size, on: screen)
        logOpenLatency(since: startedAt)

        // パネルを先に出してからサムネイルを並列取得し、届いたものから差し替える
        thumbnailCache.refresh(entries: arranged)
    }

    private func showMissingPermissions(_ missing: [SwitchPermission], startedAt: ContinuousClock.Instant) {
        refreshEntriesTask?.cancel()
        thumbnailCache.cancelRefresh()
        if state.isOpen {
            state.reduce(.cancel)
        }
        missingPermissions = missing
        // 許可不足パネルはボタンをクリックできるよう修飾キー解放で閉じない
        isSticky = true

        let screen = pointerScreen()
        let height = CGFloat(64 + missing.count * 52)
        presentPanel(size: CGSize(width: 348, height: height), on: screen)
        logOpenLatency(since: startedAt)
    }

    func handleNavigation(_ key: EventTapController.NavigationKey) {
        if !missingPermissions.isEmpty {
            if key == .cancel {
                dismissPanel()
            }
            return
        }
        guard state.isOpen else { return }

        switch key {
        case .next:
            dispatch(.next)
        case .previous:
            dispatch(.previous)
        case .left:
            dispatch(.left)
        case .right:
            dispatch(.right)
        case .up:
            dispatch(.up(columns: currentColumns))
        case .down:
            dispatch(.down(columns: currentColumns))
        case .commit:
            dispatch(.commit)
        case .cancel:
            dispatch(.cancel)
        case .closeSelected:
            dispatch(.closeSelected)
        case .minimizeSelected:
            dispatch(.minimizeSelected)
        case .quitSelectedApp:
            dispatch(.quitSelectedApp)
        }
    }

    func commit() {
        guard state.isOpen else { return }
        dispatch(.commit)
    }

    func cancel() {
        if !missingPermissions.isEmpty {
            dismissPanel()
            return
        }
        guard state.isOpen else { return }
        dispatch(.cancel)
    }

    func handleHover(index: Int) {
        guard state.isOpen else { return }
        if !mouseMovedSinceOpen {
            // パネルを開いた瞬間にカーソルが偶然カード上にあっただけで選択が飛ばないよう、移動を待つ
            let current = NSEvent.mouseLocation
            let dx = current.x - openMouseLocation.x
            let dy = current.y - openMouseLocation.y
            guard dx * dx + dy * dy >= 16 else { return }
            mouseMovedSinceOpen = true
        }
        dispatch(.hover(index))
    }

    func handleClick(index: Int) {
        guard state.isOpen else { return }
        dispatch(.hover(index))
        dispatch(.commit)
    }

    func openPermissionSettings(_ permission: SwitchPermission) {
        dismissPanel()
        Task {
            await SwitchPermission.request(permission)
        }
    }

    @discardableResult
    func dispatch(_ event: SwitcherEvent) -> [SwitcherEffect] {
        // commit で entries が空になる前に pid を引けるよう控えておく
        let pidByWindowID = Dictionary(uniqueKeysWithValues: state.entries.map { ($0.windowID, $0.pid) })
        let effects = state.reduce(event)

        if !state.isOpen {
            hidePanelOnly()
        }

        for effect in effects {
            execute(effect, pidByWindowID: pidByWindowID)
        }
        return effects
    }

    private func execute(_ effect: SwitcherEffect, pidByWindowID: [CGWindowID: pid_t]) {
        switch effect {
        case let .focus(windowID):
            guard let pid = pidByWindowID[windowID] else { return }
            WindowFocuser.focus(windowID: windowID, pid: pid)
            mruTracker.recordFocus(windowID: windowID)

        case let .close(windowID):
            guard let pid = pidByWindowID[windowID] else { return }
            if WindowFocuser.close(windowID: windowID, pid: pid) {
                scheduleEntriesRefresh(delayMs: 120)
            }

        case let .minimize(windowID):
            guard let pid = pidByWindowID[windowID] else { return }
            if WindowFocuser.minimize(windowID: windowID, pid: pid) {
                scheduleEntriesRefresh(delayMs: 120)
            }

        case let .terminate(pid):
            if WindowFocuser.terminate(pid: pid) {
                scheduleEntriesRefresh(delayMs: 220)
            }
        }
    }

    private func scheduleEntriesRefresh(delayMs: Int) {
        refreshEntriesTask?.cancel()
        refreshEntriesTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self, self.state.isOpen else { return }
            let enumerated = WindowEnumerator.enumerate(mruDates: self.mruTracker.snapshot())
            let arranged = MRUOrder.arrange(
                enumerated.entries,
                excludedBundleIDs: self.preferences.excludedSet,
                currentSpaceOnly: self.preferences.currentSpaceOnly,
                visibleWindowIDs: enumerated.visibleWindowIDs
            )
            let screen = self.pointerScreen()
            self.currentColumns = SwitcherLayout.columns(
                entryCount: arranged.count,
                availableWidth: screen.visibleFrame.width
            )
            self.dispatch(.entriesChanged(arranged))
            let size = SwitcherLayout.panelSize(entryCount: arranged.count, availableSize: screen.visibleFrame.size)
            self.positionPanel(size: size, on: screen)
            self.thumbnailCache.refresh(entries: arranged)
        }
    }

    private func dismissPanel() {
        missingPermissions = []
        isSticky = false
        if state.isOpen {
            state.reduce(.cancel)
        }
        hidePanelOnly()
    }

    private func hidePanelOnly() {
        refreshEntriesTask?.cancel()
        refreshEntriesTask = nil
        thumbnailCache.cancelRefresh()
        isSticky = false
        panel?.orderOut(nil)
    }

    // MARK: - Panel Construction & Layout

    private func presentPanel(size: CGSize, on screen: NSScreen) {
        let panel = panel ?? makePanel()
        self.panel = panel
        positionPanel(size: size, on: screen)
        panel.makeKeyAndOrderFront(nil)
    }

    private func positionPanel(size: CGSize, on screen: NSScreen) {
        guard let panel else { return }
        let visible = screen.visibleFrame
        let origin = CGPoint(
            x: round(visible.midX - size.width / 2),
            y: round(visible.midY - size.height / 2)
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func makePanel() -> SwitcherPanel {
        let panel = SwitcherPanel(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 220),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // 他のフローティングパネル（Grove Note など）やフルスクリーン空間よりも前面に出す
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self
        panel.escapeHandler = { [weak self] in
            self?.cancel()
        }
        panel.contentView = NSHostingView(rootView: SwitcherPanelView(controller: self))
        return panel
    }

    private func pointerScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    private func logOpenLatency(since startedAt: ContinuousClock.Instant) {
        let elapsed = startedAt.duration(to: .now)
        let ms = Double(elapsed.components.seconds) * 1000
            + Double(elapsed.components.attoseconds) / 1e15
        print(String(format: "switch-open-ms=%.2f", ms))
        fflush(stdout)
    }

    func windowDidResignKey(_ notification: Notification) {
        // パネルの外側をクリックしたときに静かに閉じる
        if isPanelOpen {
            dismissPanel()
        }
    }

    #if DEBUG
    /// セルフテスト用: OS 権限を要さず固定エントリと合成サムネイルでパネルを開く。
    func openForSelfTest(
        entries: [WindowEntry],
        thumbnails: [CGWindowID: CGImage],
        icons: [pid_t: NSImage]
    ) {
        let startedAt = ContinuousClock.now
        missingPermissions = []
        isSticky = true
        thumbnailCache.seedForSelfTest(thumbnails: thumbnails, icons: icons)

        let screen = pointerScreen()
        currentColumns = SwitcherLayout.columns(
            entryCount: entries.count,
            availableWidth: screen.visibleFrame.width
        )
        state.reduce(.open(entries))

        let size = SwitcherLayout.panelSize(entryCount: entries.count, availableSize: screen.visibleFrame.size)
        presentPanel(size: size, on: screen)
        logOpenLatency(since: startedAt)
    }

    func closeForSelfTest() {
        dismissPanel()
    }
    #endif
}

/// 非アクティブのままキー・ホバー・クリックを受けられるフローティングパネル。
final class SwitcherPanel: NSPanel {
    var escapeHandler: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        escapeHandler?()
    }
}
