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

    /// 他アプリからの記録終了通知が届かないままクラッシュしてもホットキーが死んだまま残らないようにする上限時間。
    public static let externalRecordingTimeout: TimeInterval = 30

    /// 登録に失敗した操作。別のアプリが同じキーを持っていると失敗することがある。
    public private(set) var failedActionIDs: Set<String> = []
    /// 設定が変わるたびに増やし、表示側（メニューや設定画面）に読み直させる。
    public private(set) var revision = 0
    /// 外部からの変更通知（`hotKeysChanged`）を受け取るたびに増やす。古い衝突メッセージの消去に使う。
    public private(set) var externalChangeCount = 0
    /// 別の Grove アプリがショートカットを記録中か。記録中は Carbon ホットキーを解除する。
    public private(set) var isExternalRecording = false
    /// キーを記録中の操作。記録は同時に一つだけ。
    public var recordingActionID: String? { recordingSession.activeTarget?.actionID }
    /// 自アプリまたは他の Grove アプリがショートカットを記録中か。
    /// Carbon ホットキーだけでなく、Grove Switch のイベントタップが全イベントを通す判定にも使う。
    public var isAnyAppRecording: Bool {
        if recordingActionID != nil { return true }
        guard isExternalRecording, let deadline = externalRecordingDeadline else { return false }
        return now() < deadline
    }

    public let store: HotKeyStore
    public let tool: GroveTool?

    @ObservationIgnored private let recordingSession: HotKeyRecordingSession
    @ObservationIgnored private let externalRecordingTimeoutSeconds: TimeInterval
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let scheduleTimeout: (TimeInterval, @escaping @MainActor () -> Void) -> (@MainActor () -> Void)
    @ObservationIgnored private var externalRecordingDeadline: Date?
    @ObservationIgnored private var cancelExternalRecordingTimeout: (@MainActor () -> Void)?
    @ObservationIgnored private var actions: [HotKeyAction] = []
    @ObservationIgnored private var handlers: [String: () -> Void] = [:]
    @ObservationIgnored private var registered: [UInt32: (ref: EventHotKeyRef, actionID: String)] = [:]
    @ObservationIgnored private var nextID: UInt32 = 1
    @ObservationIgnored private var eventHandler: EventHandlerRef?
    @ObservationIgnored private var reloadObservers: [() -> Void] = []
    @ObservationIgnored private var distributedObserverToken: NotificationObserverToken?
    @ObservationIgnored private var recordingObserverToken: NotificationObserverToken?
    /// テストで Carbon の実登録を差し替えるためのフック。nil なら通常の Carbon 登録を使う。
    @ObservationIgnored private let registerOverride: ((HotKey, String) -> Bool)?
    /// テストで Carbon の全解除を観測するためのフック。
    @ObservationIgnored private let unregisterAllOverride: (() -> Void)?

    init(
        store: HotKeyStore = .shared,
        tool: GroveTool? = .current,
        legacyDefaults: UserDefaults? = .standard,
        notificationName: Notification.Name? = GroveShared.hotKeysChangedNotification,
        recordingNotificationName: Notification.Name? = GroveShared.hotKeyRecordingChangedNotification,
        externalRecordingTimeout: TimeInterval = HotKeyCenter.externalRecordingTimeout,
        now: @escaping () -> Date = { .now },
        scheduleTimeout: ((TimeInterval, @escaping @MainActor () -> Void) -> (@MainActor () -> Void))? = nil,
        registerOverride: ((HotKey, String) -> Bool)? = nil,
        unregisterAllOverride: (() -> Void)? = nil
    ) {
        self.store = store
        self.tool = tool
        self.recordingSession = HotKeyRecordingSession(recordingNotificationName: recordingNotificationName)
        self.externalRecordingTimeoutSeconds = externalRecordingTimeout
        self.now = now
        self.scheduleTimeout = scheduleTimeout ?? Self.defaultScheduleTimeout
        self.registerOverride = registerOverride
        self.unregisterAllOverride = unregisterAllOverride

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
            let center = DistributedNotificationCenter.default()
            let observer = center.addObserver(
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
            self.distributedObserverToken = NotificationObserverToken(center: center, observer: observer)
        }

        if let recordingNotificationName {
            let center = DistributedNotificationCenter.default()
            let ownSessionID = recordingSession.sessionID
            let observer = center.addObserver(
                forName: recordingNotificationName,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                // Notification は非 Sendable のため、Sendable な値だけを取り出してから MainActor へ渡す
                let senderID = notification.object as? String
                let isRecording = notification.userInfo?["recording"] as? Bool
                MainActor.assumeIsolated {
                    guard let self, senderID != ownSessionID, let isRecording else { return }
                    self.handleExternalRecordingChanged(isRecording: isRecording)
                }
            }
            self.recordingObserverToken = NotificationObserverToken(center: center, observer: observer)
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
        unregisterAll()
        let target = HotKeyRecordingSession.Target(bundleID: tool?.bundleID ?? "", actionID: action.id)
        recordingSession.start(target, onKeyDown: onKeyDown) { [weak self] in
            self?.reload()
        }
    }

    public func stopRecording() {
        recordingSession.stop()
    }

    /// 他アプリからの記録開始・終了通知を反映する。
    /// 開始を受けたら Carbon ホットキーをすべて外し、終了通知が 30 秒来ない場合も自動で復帰させる。
    func handleExternalRecordingChanged(isRecording: Bool) {
        if isRecording {
            externalRecordingDeadline = now().addingTimeInterval(externalRecordingTimeoutSeconds)
            isExternalRecording = true
            unregisterAll()
            cancelExternalRecordingTimeout?()
            cancelExternalRecordingTimeout = scheduleTimeout(externalRecordingTimeoutSeconds) { [weak self] in
                self?.expireExternalRecordingIfNeeded()
            }
        } else {
            cancelExternalRecordingTimeout?()
            cancelExternalRecordingTimeout = nil
            let wasExternalRecording = isExternalRecording || externalRecordingDeadline != nil
            externalRecordingDeadline = nil
            isExternalRecording = false
            if wasExternalRecording {
                reload()
            }
        }
    }

    /// 30 秒の安全タイマー満了時に外部記録フラグを下ろし、ホットキーを再登録する。
    func expireExternalRecordingIfNeeded() {
        guard let deadline = externalRecordingDeadline, now() >= deadline else { return }
        cancelExternalRecordingTimeout?()
        cancelExternalRecordingTimeout = nil
        externalRecordingDeadline = nil
        isExternalRecording = false
        reload()
    }

    private static func defaultScheduleTimeout(
        after seconds: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void {
        let task = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(seconds))
            } catch {
                return
            }
            action()
        }
        return { task.cancel() }
    }

    private func reload() {
        unregisterAll()
        var failed: Set<String> = []
        if !isAnyAppRecording {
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
        if let unregisterAllOverride {
            unregisterAllOverride()
            return
        }
        for entry in registered.values { UnregisterEventHotKey(entry.ref) }
        registered.removeAll()
    }

    private func fire(_ id: UInt32) {
        guard let actionID = registered[id]?.actionID else { return }
        perform(actionID: actionID)
    }
}
