import Carbon.HIToolbox
import Foundation
import Testing
@testable import GroveKit

@MainActor @Suite struct ToolStatusTests {
    private func withDefaults(_ body: (UserDefaults) async throws -> Void) async rethrows {
        let name = "test.grove.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try await body(defaults)
    }

    @Test func roundTripsThroughSharedDefaultsAsJSON() async throws {
        await withDefaults { defaults in
            let original = ToolStatus(
                version: "0.2.0",
                permissions: ["screenRecording": true],
                failedActionIDs: ["captureArea", "recordArea"],
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000.25)
            )

            #expect(ToolStatus.storageKey(for: .capture) == "status.dev.local.grovecapture")
            original.save(for: .capture, to: defaults)

            let raw = defaults.string(forKey: "status.dev.local.grovecapture")
            #expect(raw != nil)
            #expect(ToolStatus.load(for: .capture, from: defaults) == original)
            #expect(ToolStatus.load(for: .clip, from: defaults) == nil)
        }
    }

    @Test func publisherWritesAtLaunchAndAfterHotKeyCenterReload() async throws {
        try await withDefaults { defaults in
            var shouldFailCaptureArea = true
            var granted = false
            var currentDate = Date(timeIntervalSince1970: 1_700_000_000)

            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            let center = HotKeyCenter(
                store: store,
                tool: .capture,
                legacyDefaults: nil,
                notificationName: nil,
                recordingNotificationName: nil,
                registerOverride: { _, actionID in
                    !(shouldFailCaptureArea && actionID == HotKeyAction.captureArea.id)
                }
            )
            center.bind(.captureArea) {}
            center.bind(.captureWindow) {}

            let publisher = ToolStatusPublisher(
                tool: .capture,
                defaults: defaults,
                hotKeyCenter: center,
                version: "0.3.0",
                changedNotification: nil,
                requestNotification: nil,
                now: { currentDate },
                permissions: { ["screenRecording": granted] }
            )

            publisher.start()

            let initial = try #require(ToolStatus.load(for: .capture, from: defaults))
            #expect(initial.version == "0.3.0")
            #expect(initial.permissions == ["screenRecording": false])
            #expect(initial.failedActionIDs == ["captureArea"])
            #expect(initial.updatedAt == currentDate)

            // 再登録が走ると最新の許可・失敗一覧で上書きされる
            shouldFailCaptureArea = false
            granted = true
            currentDate = Date(timeIntervalSince1970: 1_700_000_060)
            center.setKey(HotKey(keyCode: kVK_ANSI_K, modifiers: [.control, .option]), for: .captureArea)

            let reloaded = try #require(ToolStatus.load(for: .capture, from: defaults))
            #expect(reloaded.permissions == ["screenRecording": true])
            #expect(reloaded.failedActionIDs.isEmpty)
            #expect(reloaded.updatedAt == currentDate)
        }
    }

    @Test func publisherRespondsToStatusRequestNotification() async throws {
        await withDefaults { defaults in
            let changedName = Notification.Name("test.grove.statusChanged.\(UUID().uuidString)")
            let requestName = Notification.Name("test.grove.statusRequest.\(UUID().uuidString)")

            var trusted = false
            let store = HotKeyStore(defaults: defaults, notificationName: nil)
            let center = HotKeyCenter(
                store: store,
                tool: .clip,
                legacyDefaults: nil,
                notificationName: nil,
                recordingNotificationName: nil,
                registerOverride: { _, _ in true }
            )
            let publisher = ToolStatusPublisher(
                tool: .clip,
                defaults: defaults,
                hotKeyCenter: center,
                version: "0.3.0",
                changedNotification: changedName,
                requestNotification: requestName,
                permissions: { ["accessibility": trusted] }
            )

            var changedCount = 0
            let observer = DistributedNotificationCenter.default().addObserver(
                forName: changedName,
                object: nil,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated { changedCount += 1 }
            }
            defer { DistributedNotificationCenter.default().removeObserver(observer) }

            publisher.start()
            #expect(ToolStatus.load(for: .clip, from: defaults)?.permissions == ["accessibility": false])

            trusted = true
            DistributedNotificationCenter.default().postNotificationName(
                requestName,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )

            for _ in 0..<50 {
                if ToolStatus.load(for: .clip, from: defaults)?.permissions == ["accessibility": true],
                   changedCount >= 2 {
                    break
                }
                try? await Task.sleep(for: .milliseconds(20))
            }

            #expect(ToolStatus.load(for: .clip, from: defaults)?.permissions == ["accessibility": true])
            #expect(changedCount >= 2)
        }
    }
}
