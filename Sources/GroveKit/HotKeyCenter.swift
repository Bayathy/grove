import AppKit
import Carbon.HIToolbox
import Observation

/// グローバルショートカット。Carbon の RegisterEventHotKey はアクセシビリティ権限が不要で、
/// 押下イベントだけを受け取るので、全キー監視（CGEventTap）より軽く安全。
///
/// 操作ごとのキーは UserDefaults に保存し、変更したら登録し直す。保存がなければ既定のキーを使う。
@MainActor @Observable
public final class HotKeyCenter {
    public static let shared = HotKeyCenter()

    /// 登録に失敗した操作。別のアプリが同じキーを持っていると失敗することがある。
    public private(set) var failedActionIDs: Set<String> = []
    /// 設定が変わるたびに増やし、表示側（メニューなど）に読み直させる。
    public private(set) var revision = 0
    /// キーを記録中の操作。記録は同時に一つだけ。
    public private(set) var recordingActionID: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var actions: [HotKeyAction] = []
    @ObservationIgnored private var handlers: [String: () -> Void] = [:]
    @ObservationIgnored private var registered: [UInt32: (ref: EventHotKeyRef, actionID: String)] = [:]
    @ObservationIgnored private var nextID: UInt32 = 1
    @ObservationIgnored private var eventHandler: EventHandlerRef?
    @ObservationIgnored private var recordingMonitor: Any?
    @ObservationIgnored private var recordingObservers: [NSObjectProtocol] = []

    /// 無効にした操作の保存値。
    nonisolated static let disabledMarker = "none"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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

    /// 操作とその処理を登録する。キーは保存値（なければ既定値）を使う。
    public func bind(_ action: HotKeyAction, handler: @escaping () -> Void) {
        if !actions.contains(action) { actions.append(action) }
        handlers[action.id] = handler
        reload()
    }

    /// 操作に割り当てたキー。無効にしていれば nil。
    public func key(for action: HotKeyAction) -> HotKey? {
        _ = revision
        return Self.storedKey(for: action, in: defaults)
    }

    /// キーを変える。nil で無効にする。
    public func setKey(_ key: HotKey?, for action: HotKeyAction) {
        Self.store(key, for: action, in: defaults)
        reload()
    }

    /// 既定のキーに戻す。既定のキーを別の操作が使っていれば戻さず、その操作を返す。
    @discardableResult
    public func resetToDefault(_ action: HotKeyAction) -> HotKeyAction? {
        if let other = conflict(for: action.defaultKey, excluding: action) { return other }
        defaults.removeObject(forKey: Self.defaultsKey(action))
        reload()
        return nil
    }

    /// 同じアプリの中で、このキーをすでに使っている別の操作。
    public func conflict(for key: HotKey, excluding action: HotKeyAction) -> HotKeyAction? {
        actions.first { $0 != action && self.key(for: $0) == key }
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
            recordingObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { HotKeyCenter.shared.stopRecording() }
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
                guard let key = Self.storedKey(for: action, in: defaults) else { continue }
                if !register(key, actionID: action.id) { failed.insert(action.id) }
            }
        }
        failedActionIDs = failed
        revision += 1
    }

    private func register(_ key: HotKey, actionID: String) -> Bool {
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
        handlers[actionID]?()
    }

    // MARK: - 保存

    nonisolated static func defaultsKey(_ action: HotKeyAction) -> String { "hotKey.\(action.id)" }

    nonisolated static func storedKey(for action: HotKeyAction, in defaults: UserDefaults) -> HotKey? {
        guard let raw = defaults.string(forKey: defaultsKey(action)) else { return action.defaultKey }
        if raw == disabledMarker { return nil }
        return (try? JSONDecoder().decode(HotKey.self, from: Data(raw.utf8))) ?? action.defaultKey
    }

    nonisolated static func store(_ key: HotKey?, for action: HotKeyAction, in defaults: UserDefaults) {
        guard let key else {
            defaults.set(disabledMarker, forKey: defaultsKey(action))
            return
        }
        if let data = try? JSONEncoder().encode(key), let text = String(data: data, encoding: .utf8) {
            defaults.set(text, forKey: defaultsKey(action))
        }
    }
}
