import AVFoundation
import Foundation
import Testing
@testable import GroveKit

@MainActor @Suite struct PermissionRequesterTests {
    @MainActor
    private final class Spy {
        var preflightScreenCapture = false
        var requestScreenCaptureResult = false
        var microphoneStatus: AVAuthorizationStatus = .notDetermined
        var requestMicrophoneResult = false
        var accessibilityTrusted = false
        var requestAccessibilityResult = false

        var screenCaptureRequests = 0
        var microphoneRequests = 0
        var accessibilityRequests = 0
        var activations = 0
        var openedURLs: [URL] = []
        var republishCount = 0

        func makeDriver(republish: (@MainActor () -> Void)? = nil) -> PermissionRequester.Driver {
            PermissionRequester.Driver(
                preflightScreenCapture: { self.preflightScreenCapture },
                requestScreenCaptureAccess: {
                    self.screenCaptureRequests += 1
                    return self.requestScreenCaptureResult
                },
                microphoneStatus: { self.microphoneStatus },
                requestMicrophoneAccess: {
                    self.microphoneRequests += 1
                    return self.requestMicrophoneResult
                },
                isAccessibilityTrusted: { self.accessibilityTrusted },
                requestAccessibilityWithPrompt: {
                    self.accessibilityRequests += 1
                    return self.requestAccessibilityResult
                },
                activateApp: { self.activations += 1 },
                openURL: { self.openedURLs.append($0) },
                republishStatus: {
                    self.republishCount += 1
                    republish?()
                }
            )
        }
    }

    @Test func providesSingleSourcePaneURLs() {
        #expect(
            PermissionRequester.settingsURL(for: PermissionRequester.screenRecordingKey)?.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        )
        #expect(
            PermissionRequester.settingsURL(for: PermissionRequester.accessibilityKey)?.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        )
        #expect(
            PermissionRequester.settingsURL(for: PermissionRequester.microphoneKey)?.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        )
        #expect(
            PermissionRequester.settingsURL(for: "unknown")?.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy"
        )
    }

    @Test func screenRecordingRequestsAndOpensPaneWhenDenied() async {
        let spy = Spy()
        let granted = await PermissionRequester.request(PermissionRequester.screenRecordingKey, driver: spy.makeDriver())
        #expect(!granted)
        #expect(spy.activations == 1)
        #expect(spy.screenCaptureRequests == 1)
        #expect(spy.openedURLs == [PermissionRequester.settingsURL(for: PermissionRequester.screenRecordingKey)!])
        #expect(spy.republishCount == 1)
    }

    @Test func screenRecordingSkipsPromptWhenAlreadyGranted() async {
        let spy = Spy()
        spy.preflightScreenCapture = true
        let granted = await PermissionRequester.request(PermissionRequester.screenRecordingKey, driver: spy.makeDriver())
        #expect(granted)
        #expect(spy.activations == 0)
        #expect(spy.screenCaptureRequests == 0)
        #expect(spy.openedURLs.isEmpty)
        #expect(spy.republishCount == 1)
    }

    @Test func screenRecordingCanSkipOpeningPaneForCustomAlert() {
        let spy = Spy()
        let granted = PermissionRequester.requestScreenCapture(
            openSettingsIfDenied: false,
            republish: true,
            driver: spy.makeDriver()
        )
        #expect(!granted)
        #expect(spy.screenCaptureRequests == 1)
        #expect(spy.openedURLs.isEmpty)
        #expect(spy.republishCount == 1)
    }

    @Test func microphonePromptsWhenNotDeterminedWithoutOpeningPane() async {
        let spy = Spy()
        spy.microphoneStatus = .notDetermined
        spy.requestMicrophoneResult = true

        let granted = await PermissionRequester.request(PermissionRequester.microphoneKey, driver: spy.makeDriver())
        #expect(granted)
        #expect(spy.activations == 1)
        #expect(spy.microphoneRequests == 1)
        #expect(spy.openedURLs.isEmpty)
        #expect(spy.republishCount == 1)
    }

    @Test func microphoneOpensPaneWhenDeniedOrRestricted() async {
        for status in [AVAuthorizationStatus.denied, .restricted] {
            let spy = Spy()
            spy.microphoneStatus = status

            let granted = await PermissionRequester.request(PermissionRequester.microphoneKey, driver: spy.makeDriver())
            #expect(!granted)
            #expect(spy.activations == 0)
            #expect(spy.microphoneRequests == 0)
            #expect(spy.openedURLs == [PermissionRequester.settingsURL(for: PermissionRequester.microphoneKey)!])
            #expect(spy.republishCount == 1)
        }
    }

    @Test func accessibilityPromptsAndOpensPaneWhenStillUntrusted() async {
        let spy = Spy()
        let granted = await PermissionRequester.request(PermissionRequester.accessibilityKey, driver: spy.makeDriver())
        #expect(!granted)
        #expect(spy.activations == 1)
        #expect(spy.accessibilityRequests == 1)
        #expect(spy.openedURLs == [PermissionRequester.settingsURL(for: PermissionRequester.accessibilityKey)!])
        #expect(spy.republishCount == 1)
    }

    @Test func unknownKeyDoesNothing() async {
        let spy = Spy()
        let granted = await PermissionRequester.request("unknown", driver: spy.makeDriver())
        #expect(!granted)
        #expect(spy.activations == 0)
        #expect(spy.openedURLs.isEmpty)
        #expect(spy.republishCount == 0)
    }

    @Test func republishesActiveToolStatusPublisherAfterRequest() async throws {
        let suiteName = "test.grove.perm.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var micGranted = false
        let store = HotKeyStore(defaults: defaults, notificationName: nil)
        let center = HotKeyCenter(
            store: store,
            tool: .capture,
            legacyDefaults: nil,
            notificationName: nil,
            recordingNotificationName: nil,
            registerOverride: { _, _ in true }
        )
        let publisher = ToolStatusPublisher(
            tool: .capture,
            defaults: defaults,
            hotKeyCenter: center,
            version: "0.3.0",
            changedNotification: nil,
            requestNotification: nil,
            permissions: { [PermissionRequester.microphoneKey: micGranted] }
        )
        publisher.start()
        #expect(ToolStatus.load(for: .capture, from: defaults)?.permissions == ["microphone": false])

        let driver = PermissionRequester.Driver(
            preflightScreenCapture: { false },
            requestScreenCaptureAccess: { false },
            microphoneStatus: { .notDetermined },
            requestMicrophoneAccess: {
                micGranted = true
                return true
            },
            isAccessibilityTrusted: { false },
            requestAccessibilityWithPrompt: { false },
            activateApp: {},
            openURL: { _ in },
            republishStatus: { ToolStatusPublisher.republishActive() }
        )

        let granted = await PermissionRequester.request(PermissionRequester.microphoneKey, driver: driver)
        #expect(granted)
        #expect(ToolStatus.load(for: .capture, from: defaults)?.permissions == ["microphone": true])
    }
}
