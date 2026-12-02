import AppKit
import ApplicationServices
import GroveSwitchCore
import os

// AXUIElement から CGWindowID を取り出す私的 API。
// 公開 API には AX ウィンドウと CGWindowID を直接対応付ける手段がないため、AltTab と同じ方法を使う。
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// アクセシビリティと画面収録の許可状態を確認し、該当するシステム設定画面を開く。
enum SwitchPermission: String, Identifiable, Sendable {
    case accessibility
    case screenRecording

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: "アクセシビリティ"
        case .screenRecording: "画面収録"
        }
    }

    var systemImage: String {
        switch self {
        case .accessibility: "hand.raised"
        case .screenRecording: "rectangle.dashed.badge.record"
        }
    }

    var settingsURL: URL? {
        switch self {
        case .accessibility:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case .screenRecording:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        }
    }

    static func hasAccessibility() -> Bool {
        AXIsProcessTrusted()
    }

    static func hasScreenRecording() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func missingPermissions() -> [SwitchPermission] {
        var missing: [SwitchPermission] = []
        if !hasAccessibility() { missing.append(.accessibility) }
        if !hasScreenRecording() { missing.append(.screenRecording) }
        return missing
    }

    static func statusDictionary() -> [String: Bool] {
        [
            "accessibility": hasAccessibility(),
            "screenRecording": hasScreenRecording(),
        ]
    }

    @MainActor
    static func openSettings(for permission: SwitchPermission) {
        if let url = permission.settingsURL {
            NSWorkspace.shared.open(url)
        }
    }
}

/// ウィンドウ列挙の結果。`entries` は z-order 順、`visibleWindowIDs` は現在のスペースに表示中の ID 集合。
struct EnumeratedWindows: Sendable {
    let entries: [WindowEntry]
    let visibleWindowIDs: Set<CGWindowID>
    let allKnownWindowIDs: Set<CGWindowID>
}

/// CGWindowList（表示中ウィンドウの z-order）と AX（最小化・非表示・別スペースのウィンドウ）を
/// 突き合わせてウィンドウ一覧を組み立てる。
enum WindowEnumerator {
    /// 応答の遅いアプリに引きずられて 50 ms の表示予算を超えないよう、AX 呼び出しに短い上限を設ける。
    private static let axTimeoutSeconds: Float = 0.025
    private static let minimumWindowDimension: CGFloat = 50

    private struct RegularAppSnapshot: Sendable {
        let pid: pid_t
        let name: String
        let bundleID: String?
        let isHidden: Bool
    }

    private struct OnScreenInfo: Sendable {
        let windowID: CGWindowID
        let pid: pid_t
        let title: String
        let zIndex: Int
    }

    private struct AXWindowInfo: Sendable {
        let windowID: CGWindowID
        let pid: pid_t
        let appName: String
        let bundleID: String?
        let title: String
        let isMinimized: Bool
        let isHidden: Bool
    }

    /// 現在のウィンドウ一覧を z-order ベースで集める。
    @MainActor
    static func enumerate(mruDates: [CGWindowID: Date]) -> EnumeratedWindows {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let regularApps: [RegularAppSnapshot] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular,
                  app.processIdentifier != ownPID,
                  !app.isTerminated else { return nil }
            return RegularAppSnapshot(
                pid: app.processIdentifier,
                name: app.localizedName ?? app.bundleIdentifier ?? "App",
                bundleID: app.bundleIdentifier,
                isHidden: app.isHidden
            )
        }
        let appByPID = Dictionary(uniqueKeysWithValues: regularApps.map { ($0.pid, $0) })

        // 1) 現在スペースの表示中ウィンドウ（レイヤー 0）を z-order 順に取得する
        let onScreenList = readOnScreenWindows(appByPID: appByPID)
        let onScreenByID = Dictionary(uniqueKeysWithValues: onScreenList.map { ($0.windowID, $0) })
        let visibleWindowIDs = Set(onScreenByID.keys)

        // 2) 全ウィンドウの z-order 順位（別スペースや最小化のフォールバック順）を取得する
        let allZOrder = readAllWindowZOrder()

        // 3) 各通常アプリから AX でウィンドウ一覧（最小化・非表示・別スペース・正確な題名）を並列取得する
        let axWindows: [AXWindowInfo] = AXIsProcessTrusted()
            ? fetchAXWindowsConcurrently(apps: regularApps, visibleWindowIDs: visibleWindowIDs)
            : []

        var mergedByID: [CGWindowID: (entry: WindowEntry, zOrder: Int)] = [:]
        var fallbackOrder = (allZOrder.values.max() ?? onScreenList.count) + 1000

        // まず AX で見えた実ウィンドウを取り込む
        for ax in axWindows {
            let onScreen = onScreenByID[ax.windowID]
            let resolvedTitle = ax.title.isEmpty ? (onScreen?.title ?? "") : ax.title
            let zOrder: Int
            if let onScreen {
                zOrder = onScreen.zIndex
            } else if let known = allZOrder[ax.windowID] {
                zOrder = onScreenList.count + known
            } else {
                fallbackOrder += 1
                zOrder = fallbackOrder
            }
            let entry = WindowEntry(
                windowID: ax.windowID,
                pid: ax.pid,
                appName: ax.appName,
                bundleID: ax.bundleID,
                title: resolvedTitle,
                isMinimized: ax.isMinimized,
                isHidden: ax.isHidden,
                lastActivated: mruDates[ax.windowID]
            )
            mergedByID[ax.windowID] = (entry, zOrder)
        }

        // AX がタイムアウト等で返さなかった表示中ウィンドウも取りこぼさないよう補う
        for onScreen in onScreenList where mergedByID[onScreen.windowID] == nil {
            guard let app = appByPID[onScreen.pid] else { continue }
            let entry = WindowEntry(
                windowID: onScreen.windowID,
                pid: onScreen.pid,
                appName: app.name,
                bundleID: app.bundleID,
                title: onScreen.title,
                isMinimized: false,
                isHidden: app.isHidden,
                lastActivated: mruDates[onScreen.windowID]
            )
            mergedByID[onScreen.windowID] = (entry, onScreen.zIndex)
        }

        let orderedEntries = mergedByID.values
            .sorted { $0.zOrder < $1.zOrder }
            .map(\.entry)

        let allKnownIDs = Set(allZOrder.keys).union(mergedByID.keys)
        return EnumeratedWindows(
            entries: orderedEntries,
            visibleWindowIDs: visibleWindowIDs,
            allKnownWindowIDs: allKnownIDs
        )
    }

    private static func readOnScreenWindows(appByPID: [pid_t: RegularAppSnapshot]) -> [OnScreenInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var results: [OnScreenInfo] = []
        var seen: Set<CGWindowID> = []
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  appByPID[pid] != nil,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let wid = info[kCGWindowNumber as String] as? CGWindowID,
                  seen.insert(wid).inserted,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= minimumWindowDimension,
                  bounds.height >= minimumWindowDimension else {
                continue
            }
            let title = (info[kCGWindowName as String] as? String) ?? ""
            results.append(OnScreenInfo(windowID: wid, pid: pid, title: title, zIndex: results.count))
        }
        return results
    }

    private static func readAllWindowZOrder() -> [CGWindowID: Int] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }
        var order: [CGWindowID: Int] = [:]
        for (index, info) in list.enumerated() {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let wid = info[kCGWindowNumber as String] as? CGWindowID,
                  order[wid] == nil else { continue }
            order[wid] = index
        }
        return order
    }

    /// 複数アプリへの AX IPC を並列に走らせ、合計時間ではなく最遅アプリ 1 本分で終わらせる。
    private static func fetchAXWindowsConcurrently(
        apps: [RegularAppSnapshot],
        visibleWindowIDs: Set<CGWindowID>
    ) -> [AXWindowInfo] {
        guard !apps.isEmpty else { return [] }
        if apps.count == 1 {
            return fetchAXWindows(for: apps[0], visibleWindowIDs: visibleWindowIDs)
        }

        let locked = OSAllocatedUnfairLock(initialState: [[AXWindowInfo]](repeating: [], count: apps.count))
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            let fetched = fetchAXWindows(for: apps[index], visibleWindowIDs: visibleWindowIDs)
            locked.withLock { $0[index] = fetched }
        }
        return locked.withLock { $0.flatMap { $0 } }
    }

    private static func fetchAXWindows(
        for app: RegularAppSnapshot,
        visibleWindowIDs: Set<CGWindowID>
    ) -> [AXWindowInfo] {
        let appElement = AXUIElementCreateApplication(app.pid)
        AXUIElementSetMessagingTimeout(appElement, axTimeoutSeconds)

        var rawWindows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &rawWindows) == .success,
              let axWindows = rawWindows as? [AXUIElement] else {
            return []
        }

        let attributes = [
            kAXTitleAttribute as CFString,
            kAXMinimizedAttribute as CFString,
            kAXRoleAttribute as CFString,
            kAXSubroleAttribute as CFString,
        ] as CFArray

        var results: [AXWindowInfo] = []
        results.reserveCapacity(axWindows.count)

        for winElement in axWindows {
            var wid: CGWindowID = 0
            guard _AXUIElementGetWindow(winElement, &wid) == .success, wid != 0 else { continue }

            // 1 ウィンドウあたり 1 回の IPC で題名・最小化・ロールをまとめて取る
            var valuesRef: CFArray?
            let multiResult = AXUIElementCopyMultipleAttributeValues(winElement, attributes, [], &valuesRef)
            let values = (multiResult == .success ? (valuesRef as? [AnyObject]) : nil) ?? []

            let title = (values.count > 0 ? values[0] as? String : nil) ?? ""
            let isMinimized = (values.count > 1 ? values[1] as? Bool : nil) ?? false
            let role = values.count > 2 ? values[2] as? String : nil
            let subrole = values.count > 3 ? values[3] as? String : nil

            if let role, role != kAXWindowRole { continue }

            let isStandardOrDialog = subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole
            if !isStandardOrDialog && !visibleWindowIDs.contains(wid) {
                continue
            }

            results.append(AXWindowInfo(
                windowID: wid,
                pid: app.pid,
                appName: app.name,
                bundleID: app.bundleID,
                title: title,
                isMinimized: isMinimized,
                isHidden: app.isHidden
            ))
        }
        return results
    }
}

/// 選択したウィンドウへのフォーカス・閉じる・最小化・アプリ終了を AX と NSRunningApplication で実行する。
enum WindowFocuser {
    private static let actionTimeoutSeconds: Float = 0.25

    /// 対象ウィンドウへフォーカスを移す。同じアプリの別ウィンドウでも前面かつメインにする。
    @MainActor
    static func focus(windowID: CGWindowID, pid: pid_t) {
        let app = NSRunningApplication(processIdentifier: pid)
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, actionTimeoutSeconds)

        if app?.isHidden == true {
            app?.unhide()
            AXUIElementSetAttributeValue(appElement, kAXHiddenAttribute as CFString, kCFBooleanFalse)
        }

        let windowElement = findWindowElement(appElement: appElement, windowID: windowID)

        if let windowElement, isMinimized(windowElement) {
            AXUIElementSetAttributeValue(windowElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        // 先にアプリをアクティブにし、続けて対象ウィンドウを前面化・メイン化する
        app?.activate()
        AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)

        if let windowElement {
            AXUIElementPerformAction(windowElement, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(windowElement, kAXMainAttribute as CFString, kCFBooleanTrue)
        }
    }

    /// 対象ウィンドウの閉じるボタンを押す（W 操作）。
    @MainActor
    @discardableResult
    static func close(windowID: CGWindowID, pid: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, actionTimeoutSeconds)
        guard let windowElement = findWindowElement(appElement: appElement, windowID: windowID) else {
            return false
        }
        var closeButtonRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(windowElement, kAXCloseButtonAttribute as CFString, &closeButtonRef) == .success,
              let closeButton = closeButtonRef,
              CFGetTypeID(closeButton) == AXUIElementGetTypeID() else {
            return false
        }
        let buttonElement = closeButton as! AXUIElement
        return AXUIElementPerformAction(buttonElement, kAXPressAction as CFString) == .success
    }

    /// 対象ウィンドウを最小化する（M 操作）。
    @MainActor
    @discardableResult
    static func minimize(windowID: CGWindowID, pid: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, actionTimeoutSeconds)
        guard let windowElement = findWindowElement(appElement: appElement, windowID: windowID) else {
            return false
        }
        return AXUIElementSetAttributeValue(windowElement, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
    }

    /// 対象ウィンドウを持つアプリを終了する（Q 操作）。
    @MainActor
    @discardableResult
    static func terminate(pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.terminate() ?? false
    }

    /// 対象アプリの現在フォーカス中（なければメイン）のウィンドウ ID を返す。
    static func focusedWindowID(for pid: pid_t) -> CGWindowID? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.05)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, attribute as CFString, &ref) == .success,
               let value = ref,
               CFGetTypeID(value) == AXUIElementGetTypeID() {
                var wid: CGWindowID = 0
                if _AXUIElementGetWindow(value as! AXUIElement, &wid) == .success, wid != 0 {
                    return wid
                }
            }
        }
        return nil
    }

    private static func findWindowElement(appElement: AXUIElement, windowID: CGWindowID) -> AXUIElement? {
        var rawWindows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &rawWindows) == .success,
              let axWindows = rawWindows as? [AXUIElement] else {
            return nil
        }
        for element in axWindows {
            var wid: CGWindowID = 0
            if _AXUIElementGetWindow(element, &wid) == .success, wid == windowID {
                return element
            }
        }
        return nil
    }

    private static func isMinimized(_ element: AXUIElement) -> Bool {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &ref) == .success else {
            return false
        }
        return (ref as? Bool) ?? false
    }
}
