import AppKit
import Carbon.HIToolbox
import Observation

/// 実行中アプリのグローバルショートカット登録。Carbon の RegisterEventHotKey はアクセシビリティ権限が不要で、
/// 押下イベントだけを受け取るので、全キー監視（CGEventTap）より軽く安全。
///
/// キーの保存と衝突検出は共有スイートの `HotKeyStore` に任せ、他アプリからの変更通知を受けたら登録し直す。
@MainActor @Observable
public final class HotKeyCenter {
    public static let shared = HotKeyCenter()

    /// 登録に失敗した操作。別のアプリが同じキーを持っていると失敗することがある。
    public private(set) var failedActionIDs: Set<String> = []
    /// 設定が変わるたびに増やし、表示側（メニューや設定画面）に読み直させる。
    public private(set) var revision = 0
    /// 外部からの変更通知（`hotKeysChanged`）を受け取るたびに増やす。古い衝突メッセージの消去に使う。
    public private(set) var externalChangeCount = 0
    /// キーを記録中の操作。記録は同時に一つだけ。
    public private(set) var recordingActionID: String?

    public let store: HotKeyStore
    public let tool: GroveTool?

    @ObservationIgnored private var actions: [HotKeyAction] = []
    @ObservationIgnored private var handlers: [String: () -> Void] = [:]
    @ObservationIgnored private var registered: [UInt32: (ref: EventHotKeyRef, actionID: String)] = [:]
    @ObservationIgnored private var nextID: UInt32 = 1
    @ObservationIgnored private var eventHandler: EventHandlerRef?
    @ObservationIgnored private var recordingMonitor: Any?
    @ObservationIgnored private var recordingObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var reloadObservers: [() -> Void] = []
    @ObservationIgnored private var distributedObserverToken: DistributedObserverToken?
    /// テストで Carbon の実登録を差し替えるためのフック。nil なら通常の Carbon 登録を使う。
    @ObservationIgnored private let registerOverride: ((HotKey, String) -> Bool)?

    init(
        store: HotKeyStore = .shared,
        tool: GroveTool? = .current,
        legacyDefaults: UserDefaults? = .standard,
        notificationName: Notification.Name? = GroveShared.hotKeysChangedNotification,
        registerOverride: ((HotKey, String) -> Bool)? = nil
    ) {
        self.store = store
        self.tool = tool
        self.registerOverride = registerOverride

        if let tool, let legacyDefaults {
            store.migrateIfNeeded(from: legacyDefaults, for: tool)
        }

        if registerOverride == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hotKeyID = EventHotKeyID()
                GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
                )
                let id = hotKeyID.id
                // Carbon のイベントはメインスレッドで届く
                MainActor.assumeIsolated { HotKeyCenter.shared.fire(id) }
                return noErr
            }, 1, &spec, nil, &eventHandler)
        }

        if let notificationName {
            let observer = DistributedNotificationCenter.default().addObserver(
                forName: notificationName,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.externalChangeCount += 1
                    self.reload()
                }
            }
            self.distributedObserverToken = DistributedObserverToken(observer)
        }
    }

    /// 操作とその処理を登録する。キーは共有設定の保存値（なければ既定値）を使う。
    public func bind(_ action: HotKeyAction, handler: @escaping () -> Void) {
        if !actions.contains(action) { actions.append(action) }
        handlers[action.id] = handler
        reload()
    }

    /// 登録済みの操作を ID で実行する。URL スキームからの呼び出しに使い、未知の ID は無視する。
    @discardableResult
    public func perform(actionID: String) -> Bool {
        guard let handler = handlers[actionID] else { return false }
        handler()
        return true
    }

    /// 登録し直しが終わるたびに呼ばれるコールバックを追加する（状態の再公開などに使う）。
    public func addReloadObserver(_ observer: @escaping () -> Void) {
        reloadObservers.append(observer)
    }

    /// 操作に割り当てたキー。無効にしていれば nil。
    public func key(for action: HotKeyAction) -> HotKey? {
        _ = revision
        guard let tool else { return action.defaultKey }
        return store.key(for: action, in: tool)
    }

    /// キーを変える。nil で無効にする。
    public func setKey(_ key: HotKey?, for action: HotKeyAction) {
        guard let tool else { return }
        store.setKey(key, for: action, in: tool)
        reload()
    }

    /// 既定のキーに戻す。既定のキーを別の操作（他アプリを含む）が使っていれば戻さず、衝突先を返す。
    @discardableResult
    public func resetToDefault(_ action: HotKeyAction) -> (tool: GroveTool, action: HotKeyAction)? {
        guard let tool else { return nil }
        if let other = store.resetToDefault(action, in: tool) { return other }
        reload()
        return nil
    }

    /// 全ツールの中から、このキーをすでに使っている別の操作を探す。
    public func conflict(for key: HotKey, excluding action: HotKeyAction) -> (tool: GroveTool, action: HotKeyAction)? {
        guard let tool else { return nil }
        return store.conflict(for: key, excluding: action, in: tool)
    }

    /// キーの記録を始める。記録中は登録を外し、押したキーで操作が動かないようにする。
    /// ほかの操作を記録中ならそちらを止める。アプリやウィンドウが前面から外れたら記録をやめて登録を戻す。
    public func startRecording(_ action: HotKeyAction, onKeyDown: @escaping (NSEvent) -> Void) {
        stopRecording()
        recordingActionID = action.id
        unregisterAll()
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            onKeyDown(event)
            return nil
        }
        let center = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            recordingObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopRecording() }
            })
        }
    }

    public func stopRecording() {
        guard recordingActionID != nil else { return }
        if let recordingMonitor { NSEvent.removeMonitor(recordingMonitor) }
        recordingMonitor = nil
        recordingObservers.forEach(NotificationCenter.default.removeObserver)
        recordingObservers.removeAll()
        recordingActionID = nil
        reload()
    }

    private func reload() {
        unregisterAll()
        var failed: Set<String> = []
        if recordingActionID == nil {
            for action in actions where handlers[action.id] != nil {
                let key = tool.map { store.key(for: action, in: $0) } ?? action.defaultKey
                guard let key else { continue }
                if !register(key, actionID: action.id) { failed.insert(action.id) }
            }
        }
        failedActionIDs = failed
        revision += 1
        for observer in reloadObservers { observer() }
    }

    private func register(_ key: HotKey, actionID: String) -> Bool {
        if let registerOverride {
            return registerOverride(key, actionID)
        }
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4752_5643), id: id) // 'GRVC'
        let status = RegisterEventHotKey(key.keyCode, key.carbonModifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        registered[id] = (ref, actionID)
        return true
    }

    private func unregisterAll() {
        for entry in registered.values { UnregisterEventHotKey(entry.ref) }
        registered.removeAll()
    }

    private func fire(_ id: UInt32) {
        guard let actionID = registered[id]?.actionID else { return }
        perform(actionID: actionID)
    }
}
