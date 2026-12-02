import AppKit
import ApplicationServices

/// アプリの切り替えとアプリ内でのフォーカスウィンドウ変化を通知で追い、各ウィンドウの最終利用時刻を保つ。
/// ポーリングを使わず通知駆動だけにすることで、待機中の CPU 負荷をほぼゼロに抑える。
@MainActor
final class MRUTracker {
    private struct ObserverRecord {
        let observer: AXObserver
        let appElement: AXUIElement
        let source: CFRunLoopSource
    }

    private var lastActivatedByWindowID: [CGWindowID: Date] = [:]
    private var observers: [pid_t: ObserverRecord] = [:]
    private var workspaceTokens: [NSObjectProtocol] = []
    private var started = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    func start() {
        guard !started else { return }
        started = true

        let center = NSWorkspace.shared.notificationCenter
        workspaceTokens.append(
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let pid = app?.processIdentifier
                let isRegular = app?.activationPolicy == .regular
                MainActor.assumeIsolated {
                    guard let self, let pid, isRegular, pid != self.ownPID else { return }
                    self.attachObserverIfNeeded(for: pid)
                    self.recordFrontmostWindow(of: pid)
                }
            }
        )
        workspaceTokens.append(
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let pid = app?.processIdentifier
                let isRegular = app?.activationPolicy == .regular
                MainActor.assumeIsolated {
                    guard let self, let pid, isRegular, pid != self.ownPID else { return }
                    self.attachObserverIfNeeded(for: pid)
                }
            }
        )
        workspaceTokens.append(
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let pid = app?.processIdentifier
                MainActor.assumeIsolated {
                    guard let self, let pid else { return }
                    self.detachObserver(for: pid)
                }
            }
        )

        refreshObserversIfNeeded()
        if let front = NSWorkspace.shared.frontmostApplication,
           front.activationPolicy == .regular,
           front.processIdentifier != ownPID {
            recordFrontmostWindow(of: front.processIdentifier)
        }
    }

    func stop() {
        guard started else { return }
        started = false
        let center = NSWorkspace.shared.notificationCenter
        for token in workspaceTokens { center.removeObserver(token) }
        workspaceTokens.removeAll()
        for pid in Array(observers.keys) {
            detachObserver(for: pid)
        }
    }

    /// 起動後にアクセシビリティ許可が付与された場合でも、実行中の全通常アプリに AXObserver を張り直す。
    func refreshObserversIfNeeded() {
        guard AXIsProcessTrusted() else { return }
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  app.processIdentifier != ownPID,
                  !app.isTerminated else { continue }
            attachObserverIfNeeded(for: app.processIdentifier)
        }
        if lastActivatedByWindowID.isEmpty,
           let front = NSWorkspace.shared.frontmostApplication,
           front.activationPolicy == .regular,
           front.processIdentifier != ownPID {
            recordFrontmostWindow(of: front.processIdentifier)
        }
    }

    func recordFocus(windowID: CGWindowID, at date: Date = .now) {
        guard windowID != 0 else { return }
        lastActivatedByWindowID[windowID] = date
    }

    func snapshot() -> [CGWindowID: Date] {
        lastActivatedByWindowID
    }

    /// すでに閉じたウィンドウの履歴を落とし、長時間稼働でも辞書が膨らまないようにする。
    func prune(keeping validWindowIDs: Set<CGWindowID>) {
        guard !validWindowIDs.isEmpty else { return }
        lastActivatedByWindowID = lastActivatedByWindowID.filter { validWindowIDs.contains($0.key) }
    }

    private func recordFrontmostWindow(of pid: pid_t) {
        guard AXIsProcessTrusted() else { return }
        if let wid = WindowFocuser.focusedWindowID(for: pid) {
            recordFocus(windowID: wid)
        }
    }

    private func attachObserverIfNeeded(for pid: pid_t) {
        guard AXIsProcessTrusted(), observers[pid] == nil else { return }
        var observerRef: AXObserver?
        let status = AXObserverCreate(pid, Self.axCallback, &observerRef)
        guard status == .success, let observer = observerRef else { return }

        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let addStatus = AXObserverAddNotification(
            observer,
            appElement,
            kAXFocusedWindowChangedNotification as CFString,
            refcon
        )
        guard addStatus == .success || addStatus == .notificationAlreadyRegistered else { return }

        let source = AXObserverGetRunLoopSource(observer)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        observers[pid] = ObserverRecord(observer: observer, appElement: appElement, source: source)
    }

    private func detachObserver(for pid: pid_t) {
        guard let record = observers.removeValue(forKey: pid) else { return }
        AXObserverRemoveNotification(record.observer, record.appElement, kAXFocusedWindowChangedNotification as CFString)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), record.source, .commonModes)
    }

    private func handleFocusedWindowNotification(pid: pid_t, directWindowID: CGWindowID?) {
        // 背面アプリが内部的にフォーカス通知を出しても、最前面アプリでなければ MRU 先頭を奪わない
        guard pid != 0,
              pid != ownPID,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            return
        }

        if let directWindowID {
            recordFocus(windowID: directWindowID)
        } else if let fallback = WindowFocuser.focusedWindowID(for: pid) {
            recordFocus(windowID: fallback)
        }
    }

    private static let axCallback: AXObserverCallback = { _, element, _, refcon in
        guard let refcon else { return }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        var wid: CGWindowID = 0
        let directID: CGWindowID? = (_AXUIElementGetWindow(element, &wid) == .success && wid != 0) ? wid : nil
        let tracker = Unmanaged<MRUTracker>.fromOpaque(refcon).takeUnretainedValue()
        // AXObserver の RunLoopSource はメインの RunLoop に載せているためメインスレッドで呼ばれる
        MainActor.assumeIsolated {
            tracker.handleFocusedWindowNotification(pid: pid, directWindowID: directID)
        }
    }
}
