import AppKit
import Carbon.HIToolbox
import GroveKit

/// CGEventTap でトリガーキー（既定 ⌥Tab）の検出、スイッチャー表示中のキー横取り、
/// トリガー修飾キーを離した瞬間の確定をまとめて扱う。
///
/// Carbon の HotKeyCenter には登録せず、HotKeyStore からキーを読んで `hotKeysChanged` で追従する。
@MainActor
final class EventTapController {
    enum NavigationKey {
        case next
        case previous
        case left
        case right
        case up
        case down
        case commit
        case cancel
        case closeSelected
        case minimizeSelected
        case quitSelectedApp
    }

    var isSwitcherOpen: () -> Bool = { false }
    var isStickyMode: () -> Bool = { false }
    var onTriggerOpen: (_ modifiers: NSEvent.ModifierFlags, _ reverse: Bool, _ startedAt: ContinuousClock.Instant) -> Void = { _, _, _ in }
    var onNavigationKey: (NavigationKey) -> Void = { _ in }
    var onModifierReleasedCommit: () -> Void = {}
    var onTapAvailabilityChanged: () -> Void = {}

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var triggerKey: HotKey?
    private var activeTriggerModifiers: NSEvent.ModifierFlags = []
    private var distributedObserver: NSObjectProtocol?
    private var retryTimer: Timer?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        reloadTriggerKey()

        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: GroveShared.hotKeysChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reloadTriggerKey()
            }
        }
        HotKeyCenter.shared.addReloadObserver { [weak self] in
            self?.reloadTriggerKey()
        }

        ensureInstalled()
    }

    func stop() {
        guard started else { return }
        started = false
        stopRetryTimer()
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
            self.distributedObserver = nil
        }
        uninstallTap()
    }

    /// 起動後にアクセシビリティが許可されたときや取り消されたときに呼ぶ。
    func ensureInstalled() {
        guard started else { return }
        guard SwitchPermission.hasAccessibility() else {
            if eventTap != nil {
                uninstallTap()
                onTapAvailabilityChanged()
            }
            startRetryTimerIfNeeded()
            return
        }
        guard eventTap == nil else {
            stopRetryTimer()
            return
        }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.tapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            startRetryTimerIfNeeded()
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        stopRetryTimer()
        onTapAvailabilityChanged()
    }

    func reloadTriggerKey() {
        triggerKey = HotKeyStore.shared.key(for: .switchWindows, in: .switch)
    }

    private func uninstallTap() {
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    /// 権限が未付与のあいだだけ低頻度でチェックし、許可された瞬間にタップを有効化する。
    private func startRetryTimerIfNeeded() {
        guard retryTimer == nil else { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.ensureInstalled()
            }
        }
    }

    private func stopRetryTimer() {
        retryTimer?.invalidate()
        retryTimer = nil
    }

    /// イベントを処理し、横取りして下流アプリへ渡さない場合は true を返す。
    private func handleEvent(
        type: CGEventType,
        flags: CGEventFlags,
        keyCode: UInt32,
        isRepeat: Bool
    ) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap {
                if SwitchPermission.hasAccessibility() {
                    CGEvent.tapEnable(tap: eventTap, enable: true)
                } else {
                    uninstallTap()
                    startRetryTimerIfNeeded()
                    onTapAvailabilityChanged()
                }
            }
            return false
        }

        // 自アプリまたは他の Grove アプリが HotKeyRecorder で新しいキーを記録している間はイベントを一切横取りしない
        if HotKeyCenter.shared.isAnyAppRecording {
            return false
        }

        // 開く処理はメインキューで後から走るため、トリガーを押した瞬間から開いているとみなし、
        // パネルが出る前に押された Tab も横取りする。
        let open = isSwitcherOpen() || !activeTriggerModifiers.isEmpty
        let currentModifiers = Self.modifierFlags(from: flags)

        switch type {
        case .flagsChanged:
            if open, !isStickyMode(), !activeTriggerModifiers.isEmpty,
               !activeTriggerModifiers.isSubset(of: currentModifiers) {
                activeTriggerModifiers = []
                onModifierReleasedCommit()
            }
            // 修飾キーの解放を横取りすると他アプリ側でキーが押しっぱなしと誤認されるため必ず通す
            return false

        case .keyDown:
            if open {
                return handleOpenKeyDown(keyCode: keyCode, modifiers: currentModifiers, isRepeat: isRepeat)
            } else {
                return handleClosedKeyDown(keyCode: keyCode, modifiers: currentModifiers, isRepeat: isRepeat)
            }

        case .keyUp:
            if open, shouldSwallowKeyCodeWhileOpen(keyCode) {
                return true
            }
            return false

        default:
            return false
        }
    }

    private func handleClosedKeyDown(
        keyCode: UInt32,
        modifiers: NSEvent.ModifierFlags,
        isRepeat: Bool
    ) -> Bool {
        guard !isRepeat, let trigger = triggerKey, keyCode == trigger.keyCode else {
            return false
        }
        let required = trigger.modifiers
        guard !required.isEmpty else {
            return false
        }

        if modifiers == required {
            let startedAt = ContinuousClock.now
            activeTriggerModifiers = required
            onTriggerOpen(required, false, startedAt)
            return true
        }

        // 既定の ⌥Tab に対して ⌥⇧Tab で開いた場合は逆順で選択できるようにする
        if !required.contains(.shift), modifiers == required.union(.shift) {
            let startedAt = ContinuousClock.now
            activeTriggerModifiers = required
            onTriggerOpen(required, true, startedAt)
            return true
        }

        return false
    }

    private func handleOpenKeyDown(
        keyCode: UInt32,
        modifiers: NSEvent.ModifierFlags,
        isRepeat: Bool
    ) -> Bool {
        let triggerCode = triggerKey?.keyCode
        let triggerHasShift = triggerKey?.modifiers.contains(.shift) ?? false

        if keyCode == UInt32(kVK_Tab) || (triggerCode != nil && keyCode == triggerCode) {
            let reverse = modifiers.contains(.shift) && !triggerHasShift
            onNavigationKey(reverse ? .previous : .next)
            return true
        }

        switch Int(keyCode) {
        case kVK_LeftArrow:
            onNavigationKey(.left)
            return true
        case kVK_RightArrow:
            onNavigationKey(.right)
            return true
        case kVK_UpArrow:
            onNavigationKey(.up)
            return true
        case kVK_DownArrow:
            onNavigationKey(.down)
            return true
        case kVK_Escape:
            activeTriggerModifiers = []
            onNavigationKey(.cancel)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            activeTriggerModifiers = []
            onNavigationKey(.commit)
            return true
        case kVK_ANSI_W:
            // キーリピートで複数ウィンドウを一気に閉じないよう、最初の押下だけ実行する
            if !isRepeat { onNavigationKey(.closeSelected) }
            return true
        case kVK_ANSI_M:
            if !isRepeat { onNavigationKey(.minimizeSelected) }
            return true
        case kVK_ANSI_Q:
            if !isRepeat { onNavigationKey(.quitSelectedApp) }
            return true
        default:
            return false
        }
    }

    private func shouldSwallowKeyCodeWhileOpen(_ keyCode: UInt32) -> Bool {
        if let triggerCode = triggerKey?.keyCode, keyCode == triggerCode {
            return true
        }
        switch Int(keyCode) {
        case kVK_Tab, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
             kVK_Escape, kVK_Return, kVK_ANSI_KeypadEnter,
             kVK_ANSI_W, kVK_ANSI_M, kVK_ANSI_Q:
            return true
        default:
            return false
        }
    }

    private static func modifierFlags(from cgFlags: CGEventFlags) -> NSEvent.ModifierFlags {
        var result: NSEvent.ModifierFlags = []
        if cgFlags.contains(.maskControl) { result.insert(.control) }
        if cgFlags.contains(.maskAlternate) { result.insert(.option) }
        if cgFlags.contains(.maskShift) { result.insert(.shift) }
        if cgFlags.contains(.maskCommand) { result.insert(.command) }
        return result
    }

    private static let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let controller = Unmanaged<EventTapController>.fromOpaque(userInfo).takeUnretainedValue()
        let flags = event.flags
        let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        // メイン RunLoop に追加したソースからの呼び出しなのでメインアクター上にある
        let shouldSwallow = MainActor.assumeIsolated {
            controller.handleEvent(type: type, flags: flags, keyCode: keyCode, isRepeat: isRepeat)
        }
        return shouldSwallow ? nil : Unmanaged.passUnretained(event)
    }
}
