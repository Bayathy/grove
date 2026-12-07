import AppKit
import Carbon.HIToolbox
import Testing
@testable import GroveKit

/// キー名は TIS（キーボード配列）から読み、TIS はメインスレッドでしか呼べないので、メインアクターで動かす。
@MainActor @Suite struct HotKeyTests {
    private let action = HotKeyAction(id: "test", title: "テスト", defaultKey: HotKey(keyCode: kVK_ANSI_A, modifiers: [.control, .option]))

    /// テスト専用のドメイン。実機のアプリの設定には触れない。
    private func withDefaults(_ body: (UserDefaults) async throws -> Void) async rethrows {
        let name = "test.grove.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try await body(defaults)
    }

    @Test func displayOrdersModifiersLikeApple() {
        let key = HotKey(keyCode: kVK_Space, modifiers: [.command, .shift, .option, .control])
        #expect(key.display == "⌃⌥⇧⌘Space")
    }

    @Test func dropsIrrelevantModifiers() {
        let key = HotKey(keyCode: kVK_ANSI_A, modifiers: [.control, .capsLock, .function])
        #expect(key.modifiers == [.control])
    }

    @Test func requiresControlOrOptionOrCommandShift() {
        #expect(HotKey(keyCode: kVK_ANSI_A, modifiers: [.control, .option]).isValid)
        #expect(HotKey(keyCode: kVK_ANSI_A, modifiers: [.control]).isValid)
        #expect(HotKey(keyCode: kVK_ANSI_A, modifiers: [.option, .command]).isValid)
        #expect(HotKey(keyCode: kVK_ANSI_4, modifiers: [.command, .shift]).isValid)
        // ⌘ だけだと ⌘C や ⌘Q など各アプリの操作を奪い、⇧ だけや修飾なしは文字入力とぶつかる
        #expect(!HotKey(keyCode: kVK_ANSI_4, modifiers: [.command]).isValid)
        #expect(!HotKey(keyCode: kVK_ANSI_C, modifiers: [.command]).isValid)
        #expect(!HotKey(keyCode: kVK_ANSI_4, modifiers: [.shift]).isValid)
        #expect(!HotKey(keyCode: kVK_ANSI_A, modifiers: [.shift]).isValid)
        #expect(!HotKey(keyCode: kVK_ANSI_A, modifiers: []).isValid)
    }

    @Test func storageKeyFormatIncludesBundleIDAndActionID() async {
        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            let key = HotKey(keyCode: kVK_ANSI_S, modifiers: [.control, .option])

            #expect(HotKeyStore.storageKey(for: .captureArea, in: .capture) == "hotKey.dev.local.grovecapture.captureArea")
            #expect(HotKeyStore.storageKey(for: .clipboard, in: .clip) == "hotKey.dev.local.groveclip.clipboard")

            store.setKey(key, for: .captureArea, in: .capture)
            #expect(defaults.string(forKey: "hotKey.dev.local.grovecapture.captureArea") != nil)
            #expect(defaults.object(forKey: "hotKey.captureArea") == nil)
        }
    }

    @Test func usesDefaultWhenNothingStored() async {
        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            #expect(store.key(for: action, in: .capture) == action.defaultKey)
        }
    }

    @Test func storesAndRestoresKey() async {
        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            let key = HotKey(keyCode: kVK_ANSI_S, modifiers: [.command, .shift])
            store.setKey(key, for: action, in: .capture)
            #expect(store.key(for: action, in: .capture) == key)
        }
    }

    @Test func storesDisabledState() async {
        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            store.setKey(nil, for: action, in: .capture)
            #expect(defaults.string(forKey: HotKeyStore.storageKey(for: action, in: .capture)) == HotKeyStore.disabledMarker)
            #expect(store.key(for: action, in: .capture) == nil)
        }
    }

    @Test func fallsBackToDefaultOnBrokenValue() async {
        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            defaults.set("{broken", forKey: HotKeyStore.storageKey(for: action, in: .capture))
            #expect(store.key(for: action, in: .capture) == action.defaultKey)
        }
    }

    @Test func detectsCrossToolAndSameToolConflicts() async {
        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)

            // Capture が Clip の既定キー ⌃⌥V を選ぼうとすると、Clip との衝突を返す
            let cross = store.conflict(for: HotKeyAction.clipboard.defaultKey, excluding: .captureArea, in: .capture)
            #expect(cross?.tool == .clip)
            #expect(cross?.action == .clipboard)

            // 同じツール内の他操作との衝突も検出する
            let same = store.conflict(for: HotKeyAction.captureWindow.defaultKey, excluding: .captureArea, in: .capture)
            #expect(same?.tool == .capture)
            #expect(same?.action == .captureWindow)

            // 自分自身のキーは衝突とみなさない
            let own = store.conflict(for: HotKeyAction.captureArea.defaultKey, excluding: .captureArea, in: .capture)
            #expect(own == nil)

            // Clip 側でキーを変えると衝突先も追随する
            let customKey = HotKey(keyCode: kVK_ANSI_K, modifiers: [.control, .option])
            store.setKey(customKey, for: .clipboard, in: .clip)
            #expect(store.conflict(for: HotKeyAction.clipboard.defaultKey, excluding: .captureArea, in: .capture) == nil)
            let updated = store.conflict(for: customKey, excluding: .captureArea, in: .capture)
            #expect(updated?.tool == .clip)
            #expect(updated?.action == .clipboard)
        }
    }

    @Test func disabledKeysNeverConflict() async {
        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)

            store.setKey(nil, for: .clipboard, in: .clip)
            #expect(store.conflict(for: HotKeyAction.clipboard.defaultKey, excluding: .captureArea, in: .capture) == nil)

            store.setKey(nil, for: .captureWindow, in: .capture)
            #expect(store.conflict(for: HotKeyAction.captureWindow.defaultKey, excluding: .captureArea, in: .capture) == nil)
        }
    }

    @Test func resetToDefaultDetectsCrossToolConflict() async {
        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)

            store.setKey(nil, for: .captureArea, in: .capture)
            store.setKey(HotKeyAction.captureArea.defaultKey, for: .clipboard, in: .clip)

            let blocked = store.resetToDefault(.captureArea, in: .capture)
            #expect(blocked?.tool == .clip)
            #expect(blocked?.action == .clipboard)
            // 衝突している間は無効のまま残る
            #expect(store.key(for: .captureArea, in: .capture) == nil)

            store.setKey(nil, for: .clipboard, in: .clip)
            #expect(store.resetToDefault(.captureArea, in: .capture) == nil)
            #expect(store.key(for: .captureArea, in: .capture) == HotKeyAction.captureArea.defaultKey)
        }
    }

    @Test func migrationCopiesOnceDoesNotOverwriteAndIsIdempotent() async throws {
        try await withDefaults { shared in
            try await withDefaults { legacy in
                let store = HotKeyStore(defaults: shared, notificationName: nil)

                let areaKey = HotKey(keyCode: kVK_ANSI_1, modifiers: [.control, .option])
                let legacyFullKey = HotKey(keyCode: kVK_ANSI_2, modifiers: [.control, .option])
                let sharedFullKey = HotKey(keyCode: kVK_ANSI_3, modifiers: [.control, .option])

                legacy.set(String(data: try JSONEncoder().encode(areaKey), encoding: .utf8), forKey: "hotKey.captureArea")
                legacy.set(HotKeyStore.disabledMarker, forKey: "hotKey.captureWindow")
                legacy.set(String(data: try JSONEncoder().encode(legacyFullKey), encoding: .utf8), forKey: "hotKey.captureFullscreen")

                // 共有スイート側にすでに保存済みの操作は上書きしない
                store.setKey(sharedFullKey, for: .captureFullscreen, in: .capture)

                store.migrateIfNeeded(from: legacy, for: .capture)

                #expect(legacy.bool(forKey: HotKeyStore.migrationDoneKey))
                #expect(store.key(for: .captureArea, in: .capture) == areaKey)
                #expect(store.key(for: .captureWindow, in: .capture) == nil)
                #expect(store.key(for: .captureFullscreen, in: .capture) == sharedFullKey)
                #expect(store.key(for: .captureText, in: .capture) == HotKeyAction.captureText.defaultKey)

                // 共有側を既定に戻してからもう一度移行を呼んでも、旧値が復活しない（冪等）
                #expect(store.resetToDefault(.captureArea, in: .capture) == nil)
                store.migrateIfNeeded(from: legacy, for: .capture)
                #expect(store.key(for: .captureArea, in: .capture) == HotKeyAction.captureArea.defaultKey)
            }
        }
    }

    @Test func hotKeyCenterPerformRunsBoundHandlerAndIgnoresUnknown() async {
        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            let center = HotKeyCenter(
                store: store,
                tool: .capture,
                legacyDefaults: nil,
                notificationName: nil,
                recordingNotificationName: nil,
                registerOverride: { _, _ in true }
            )

            var count = 0
            center.bind(.captureArea) { count += 1 }

            #expect(center.perform(actionID: HotKeyAction.captureArea.id))
            #expect(count == 1)
            #expect(!center.perform(actionID: "unknownAction"))
            #expect(count == 1)
        }
    }

    @Test func hotKeyCenterReloadsOnDistributedNotification() async throws {
        await withDefaults { defaults in
            let notification = Notification.Name("test.grove.hotKeysChanged.\(UUID().uuidString)")
            let store = HotKeyStore(defaults: defaults, notificationName: notification)
            let center = HotKeyCenter(
                store: store,
                tool: .capture,
                legacyDefaults: nil,
                notificationName: notification,
                recordingNotificationName: nil,
                registerOverride: { _, _ in true }
            )
            center.bind(.captureArea) {}

            let revisionBefore = center.revision
            let externalBefore = center.externalChangeCount

            // 別アプリが共有スイートを書き換えた状況を再現する
            let customKey = HotKey(keyCode: kVK_ANSI_K, modifiers: [.control, .option])
            store.setKey(customKey, for: .captureArea, in: .capture)

            for _ in 0..<50 {
                if center.externalChangeCount > externalBefore { break }
                try? await Task.sleep(for: .milliseconds(20))
            }

            #expect(center.externalChangeCount > externalBefore)
            #expect(center.revision > revisionBefore)
            #expect(center.key(for: .captureArea) == customKey)
        }
    }

    @Test func externalRecordingSuspendsAndRestoresHotKeysViaDistributedNotification() async {
        await withDefaults { defaults in
            let recordingNotification = Notification.Name("test.grove.hotKeyRecordingChanged.\(UUID().uuidString)")
            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            var registeredIDs: Set<String> = []
            let center = HotKeyCenter(
                store: store,
                tool: .clip,
                legacyDefaults: nil,
                notificationName: nil,
                recordingNotificationName: recordingNotification,
                registerOverride: { _, actionID in
                    registeredIDs.insert(actionID)
                    return true
                },
                unregisterAllOverride: {
                    registeredIDs.removeAll()
                }
            )
            center.bind(.clipboard) {}
            #expect(registeredIDs == [HotKeyAction.clipboard.id])
            #expect(!center.isAnyAppRecording)

            // 別アプリ（例: Capture やダッシュボード）が記録を始めると Carbon ホットキーを外す
            let remoteSession = HotKeyRecordingSession(recordingNotificationName: recordingNotification)
            remoteSession.start(.init(tool: .capture, action: .captureArea), onKeyDown: { _ in })

            for _ in 0..<50 {
                if center.isExternalRecording { break }
                try? await Task.sleep(for: .milliseconds(20))
            }

            #expect(center.isExternalRecording)
            #expect(center.isAnyAppRecording)
            #expect(registeredIDs.isEmpty)

            // 記録が終わると自動で再登録する
            remoteSession.stop()

            for _ in 0..<50 {
                if !center.isExternalRecording { break }
                try? await Task.sleep(for: .milliseconds(20))
            }

            #expect(!center.isExternalRecording)
            #expect(!center.isAnyAppRecording)
            #expect(registeredIDs == [HotKeyAction.clipboard.id])
        }
    }

    @Test func externalRecordingTimeoutReRegistersWithInjectedClock() async {
        final class ScheduledTimeout {
            let delay: TimeInterval
            let action: @MainActor () -> Void
            var cancelled = false

            init(delay: TimeInterval, action: @escaping @MainActor () -> Void) {
                self.delay = delay
                self.action = action
            }
        }

        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            var currentTime = Date(timeIntervalSince1970: 1_700_000_000)
            var scheduled: [ScheduledTimeout] = []
            var registeredIDs: Set<String> = []

            let center = HotKeyCenter(
                store: store,
                tool: .clip,
                legacyDefaults: nil,
                notificationName: nil,
                recordingNotificationName: nil,
                externalRecordingTimeout: 30,
                now: { currentTime },
                scheduleTimeout: { delay, action in
                    let entry = ScheduledTimeout(delay: delay, action: action)
                    scheduled.append(entry)
                    return { entry.cancelled = true }
                },
                registerOverride: { _, actionID in
                    registeredIDs.insert(actionID)
                    return true
                },
                unregisterAllOverride: {
                    registeredIDs.removeAll()
                }
            )
            center.bind(.clipboard) {}
            #expect(registeredIDs == [HotKeyAction.clipboard.id])

            // 記録開始を受けて解除し、30 秒の安全タイマーを張る
            center.handleExternalRecordingChanged(isRecording: true)
            #expect(registeredIDs.isEmpty)
            #expect(center.isExternalRecording)
            #expect(center.isAnyAppRecording)
            #expect(scheduled.count == 1)
            #expect(scheduled[0].delay == 30)

            // 29 秒時点ではまだ期限前のため復帰しない
            currentTime = currentTime.addingTimeInterval(29)
            scheduled[0].action()
            #expect(center.isExternalRecording)
            #expect(center.isAnyAppRecording)
            #expect(registeredIDs.isEmpty)

            // 30 秒に達して終了通知が来なければ自動で再登録する（クラッシュ時の復帰）
            currentTime = currentTime.addingTimeInterval(1)
            scheduled[0].action()
            #expect(!center.isExternalRecording)
            #expect(!center.isAnyAppRecording)
            #expect(registeredIDs == [HotKeyAction.clipboard.id])

            // 続けて記録し直した場合は前のタイマーを取り消して期限を延長し、false 受信時はタイマーも止める
            center.handleExternalRecordingChanged(isRecording: true)
            #expect(scheduled.count == 2)
            #expect(registeredIDs.isEmpty)

            currentTime = currentTime.addingTimeInterval(20)
            center.handleExternalRecordingChanged(isRecording: true)
            #expect(scheduled.count == 3)
            #expect(scheduled[1].cancelled)
            #expect(!scheduled[2].cancelled)

            currentTime = currentTime.addingTimeInterval(15)
            #expect(center.isAnyAppRecording)
            #expect(registeredIDs.isEmpty)

            let revisionBeforeFalse = center.revision
            center.handleExternalRecordingChanged(isRecording: false)
            #expect(scheduled[2].cancelled)
            #expect(!center.isExternalRecording)
            #expect(!center.isAnyAppRecording)
            #expect(registeredIDs == [HotKeyAction.clipboard.id])
            #expect(center.revision == revisionBeforeFalse + 1)

            // 終了後に古いコールバックが走っても余分な再読み込みを起こさない
            currentTime = currentTime.addingTimeInterval(30)
            scheduled[2].action()
            #expect(center.revision == revisionBeforeFalse + 1)
        }
    }

    @Test func recorderConflictMessagesNameOtherAppOnlyWhenDifferentTool() {
        let sameMsg = HotKeyRecorder.conflictMessage(for: (.capture, .captureWindow), currentTool: .capture)
        #expect(sameMsg == "「ウィンドウをキャプチャ」と同じキーです")

        let crossMsg = HotKeyRecorder.conflictMessage(for: (.clip, .clipboard), currentTool: .capture)
        #expect(crossMsg == "Grove Clip の「クリップボード履歴」と同じキーです")

        let defaultKey = HotKeyAction.captureArea.defaultKey
        let sameReset = HotKeyRecorder.resetConflictMessage(defaultKey: defaultKey, conflict: (.capture, .captureWindow), currentTool: .capture)
        #expect(sameReset == "既定の \(defaultKey.display) は「ウィンドウをキャプチャ」が使っています")

        let crossReset = HotKeyRecorder.resetConflictMessage(defaultKey: defaultKey, conflict: (.clip, .clipboard), currentTool: .capture)
        #expect(crossReset == "既定の \(defaultKey.display) は Grove Clip の「クリップボード履歴」が使っています")
    }

    @Test func evaluatesKeyDownEventsConsistently() async {
        await withDefaults { defaults in
            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            let lookup: (HotKey) -> (tool: GroveTool, action: HotKeyAction)? = { key in
                store.conflict(for: key, excluding: .captureArea, in: .capture)
            }

            #expect(HotKeyRecorder.evaluateKeyDown(keyCode: kVK_Escape, modifiers: [], currentTool: .capture, conflict: lookup) == .cancelled)
            #expect(HotKeyRecorder.evaluateKeyDown(keyCode: kVK_Delete, modifiers: [], currentTool: .capture, conflict: lookup) == .cleared)
            #expect(
                HotKeyRecorder.evaluateKeyDown(keyCode: kVK_ANSI_C, modifiers: [.command], currentTool: .capture, conflict: lookup)
                    == .rejected("⌃ か ⌥、または ⌘⇧ と組み合わせてください")
            )
            #expect(
                HotKeyRecorder.evaluateKeyDown(keyCode: kVK_ANSI_4, modifiers: [.shift], currentTool: .capture, conflict: lookup)
                    == .rejected("⌃ か ⌥、または ⌘⇧ と組み合わせてください")
            )
            #expect(
                HotKeyRecorder.evaluateKeyDown(keyCode: kVK_ANSI_V, modifiers: [.control, .option], currentTool: .capture, conflict: lookup)
                    == .rejected("Grove Clip の「クリップボード履歴」と同じキーです")
            )
            let freeKey = HotKey(keyCode: kVK_ANSI_K, modifiers: [.control, .option])
            #expect(HotKeyRecorder.evaluateKeyDown(keyCode: kVK_ANSI_K, modifiers: [.control, .option], currentTool: .capture, conflict: lookup) == .accepted(freeKey))
            let commandShift4 = HotKey(keyCode: kVK_ANSI_4, modifiers: [.command, .shift])
            #expect(HotKeyRecorder.evaluateKeyDown(keyCode: kVK_ANSI_4, modifiers: [.command, .shift], currentTool: .capture, conflict: lookup) == .accepted(commandShift4))
        }
    }

    @Test func resolveNotePrioritizesMessageThenGroveConflictThenSystemShortcutThenFailed() {
        let systemKey = HotKey(keyCode: kVK_ANSI_4, modifiers: [.command, .shift])
        let enabledSystem = [
            SystemScreenshotShortcuts.Entry(id: 30, title: "選択部分のピクチャをファイルとして保存", key: systemKey),
        ]
        let groveConflict: (tool: GroveTool, action: HotKeyAction) = (.clip, .clipboard)

        // 1. 直前の操作メッセージが最優先
        #expect(
            HotKeyRecorder.resolveNote(
                message: "⌃ か ⌥、または ⌘⇧ と組み合わせてください",
                existingConflict: groveConflict,
                currentKey: systemKey,
                currentTool: .capture,
                enabledSystemShortcuts: enabledSystem,
                isFailed: true
            ) == HotKeyRecorderNote(text: "⌃ か ⌥、または ⌘⇧ と組み合わせてください", showsOpenSettings: false)
        )

        // 2. Grove 同士の衝突はシステムショートカットや登録失敗より優先
        #expect(
            HotKeyRecorder.resolveNote(
                message: nil,
                existingConflict: groveConflict,
                currentKey: systemKey,
                currentTool: .capture,
                enabledSystemShortcuts: enabledSystem,
                isFailed: true
            ) == HotKeyRecorderNote(text: "Grove Clip の「クリップボード履歴」と同じキーです", showsOpenSettings: false)
        )

        // 3. 有効なシステムスクリーンショットとの重複時は設定を開くボタン付きで案内し、登録失敗より優先
        #expect(
            HotKeyRecorder.resolveNote(
                message: nil,
                existingConflict: nil,
                currentKey: systemKey,
                currentTool: .capture,
                enabledSystemShortcuts: enabledSystem,
                isFailed: true
            ) == HotKeyRecorderNote(text: "macOS の「選択部分のピクチャをファイルとして保存」が優先されます", showsOpenSettings: true)
        )

        // 4. システム側が無効（または別キー）で登録失敗だけがある場合は失敗メッセージ
        #expect(
            HotKeyRecorder.resolveNote(
                message: nil,
                existingConflict: nil,
                currentKey: systemKey,
                currentTool: .capture,
                enabledSystemShortcuts: [],
                isFailed: true
            ) == HotKeyRecorderNote(text: "登録できませんでした", showsOpenSettings: false)
        )

        // 5. いずれにも該当しなければ注記なし
        #expect(
            HotKeyRecorder.resolveNote(
                message: nil,
                existingConflict: nil,
                currentKey: systemKey,
                currentTool: .capture,
                enabledSystemShortcuts: [],
                isFailed: false
            ) == nil
        )
    }

    @Test func letterKeyHasMenuShortcut() {
        let key = HotKey(keyCode: kVK_ANSI_A, modifiers: [.control, .option])
        #expect(key.display.hasPrefix("⌃⌥"))
        #expect(key.keyboardShortcut != nil)
    }

    @Test func specialKeysMapToMenuEquivalents() {
        #expect(HotKey(keyCode: kVK_Space, modifiers: [.control]).keyboardShortcut?.key == .space)
        #expect(HotKey(keyCode: kVK_Return, modifiers: [.control]).keyboardShortcut?.key == .return)
        #expect(HotKey(keyCode: kVK_F5, modifiers: [.control]).keyboardShortcut != nil)
        #expect(HotKey(keyCode: kVK_JIS_Eisu, modifiers: [.control]).keyboardShortcut == nil)
    }

    @Test func distinguishesKeypadAndJISKeys() {
        #expect(HotKey(keyCode: kVK_ANSI_Keypad1, modifiers: [.control]).display.hasPrefix("⌃テンキー"))
        #expect(HotKey(keyCode: kVK_ANSI_Keypad1, modifiers: [.control]).keyboardShortcut == nil)
        #expect(HotKey(keyCode: kVK_JIS_Kana, modifiers: [.option]).display == "⌥かな")
    }
}
