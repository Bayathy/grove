import AppKit
import ApplicationServices
import AVFoundation
import Foundation

/// 各ツールのプロセス内からシステム権限を要求し、許可されなければシステム設定の該当ペインを開く。
///
/// macOS はアプリ自身が一度アクセスを要求するまでシステム設定の一覧にそのアプリを表示しない。
/// 先に OS の要求 API を通して一覧へ載せてからペインを開くことで、トグル先が見つからない行き止まりを防ぐ。
public enum PermissionRequester {
    public static let screenRecordingKey = "screenRecording"
    public static let microphoneKey = "microphone"
    public static let accessibilityKey = "accessibility"

    /// 権限キーに対応するシステム設定のプライバシーペイン URL。
    public static func settingsURL(for key: String) -> URL? {
        let string: String
        switch key {
        case screenRecordingKey:
            string = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case accessibilityKey:
            string = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case microphoneKey:
            string = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        default:
            string = "x-apple.systempreferences:com.apple.preference.security?Privacy"
        }
        return URL(string: string)
    }

    /// 現在のプロセスが指定キーの権限を持っているか。
    public static func isGranted(_ key: String) -> Bool {
        switch key {
        case screenRecordingKey:
            CGPreflightScreenCaptureAccess()
        case microphoneKey:
            AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case accessibilityKey:
            AXIsProcessTrusted()
        default:
            false
        }
    }

    /// 権限キーに対応するシステム設定ペインを開く。
    @MainActor
    public static func openSettings(for key: String) {
        guard let url = settingsURL(for: key) else { return }
        NSWorkspace.shared.open(url)
    }

    /// 指定キー（`screenRecording` / `microphone` / `accessibility`）の権限を要求し、
    /// 許可されていなければシステム設定の該当ペインを開く。完了後に `ToolStatus` を再公開する。
    @MainActor
    @discardableResult
    public static func request(_ key: String) async -> Bool {
        await request(key, driver: .live)
    }

    /// 画面収録の権限を要求する。すでに許可済みなら何もせず true を返す。
    /// `openSettingsIfDenied` を false にすると、呼び出し側で案内ダイアログを出してから設定を開ける。
    @MainActor
    @discardableResult
    public static func requestScreenCapture(openSettingsIfDenied: Bool = true) -> Bool {
        requestScreenCapture(openSettingsIfDenied: openSettingsIfDenied, republish: true, driver: .live)
    }

    /// マイクの権限を要求する。未確認ならプロンプトを出し、拒否済みなら設定を開く（`openSettingsIfDenied` が true のとき）。
    @MainActor
    @discardableResult
    public static func requestMicrophone(openSettingsIfDenied: Bool = true) async -> Bool {
        await requestMicrophone(openSettingsIfDenied: openSettingsIfDenied, republish: true, driver: .live)
    }

    /// アクセシビリティの権限を要求する。未許可ならプロンプトを出し、まだ未許可なら設定を開く（`openSettingsIfDenied` が true のとき）。
    @MainActor
    @discardableResult
    public static func requestAccessibility(openSettingsIfDenied: Bool = true) -> Bool {
        requestAccessibility(openSettingsIfDenied: openSettingsIfDenied, republish: true, driver: .live)
    }

    // MARK: - Testable Core

    /// テスト時に OS の権限ダイアログやシステム設定の起動を差し替えるためのフック。
    struct Driver: Sendable {
        var preflightScreenCapture: @MainActor () -> Bool
        var requestScreenCaptureAccess: @MainActor () -> Bool
        var microphoneStatus: @MainActor () -> AVAuthorizationStatus
        var requestMicrophoneAccess: @MainActor () async -> Bool
        var isAccessibilityTrusted: @MainActor () -> Bool
        var requestAccessibilityWithPrompt: @MainActor () -> Bool
        var activateApp: @MainActor () -> Void
        var openURL: @MainActor (URL) -> Void
        var republishStatus: @MainActor () -> Void

        static let live = Driver(
            preflightScreenCapture: { CGPreflightScreenCaptureAccess() },
            requestScreenCaptureAccess: { CGRequestScreenCaptureAccess() },
            microphoneStatus: { AVCaptureDevice.authorizationStatus(for: .audio) },
            requestMicrophoneAccess: { await AVCaptureDevice.requestAccess(for: .audio) },
            isAccessibilityTrusted: { AXIsProcessTrusted() },
            requestAccessibilityWithPrompt: {
                // kAXTrustedCheckOptionPrompt は Swift 6 で非安全な可変グローバル扱いになるため、同値の文字列キーを使う
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                return AXIsProcessTrustedWithOptions(options)
            },
            activateApp: { NSApp?.activate() },
            openURL: { NSWorkspace.shared.open($0) },
            republishStatus: { ToolStatusPublisher.republishActive() }
        )
    }

    @MainActor
    @discardableResult
    static func request(_ key: String, driver: Driver) async -> Bool {
        let granted: Bool
        switch key {
        case screenRecordingKey:
            granted = requestScreenCapture(openSettingsIfDenied: true, republish: false, driver: driver)
        case microphoneKey:
            granted = await requestMicrophone(openSettingsIfDenied: true, republish: false, driver: driver)
        case accessibilityKey:
            granted = requestAccessibility(openSettingsIfDenied: true, republish: false, driver: driver)
        default:
            return false
        }
        driver.republishStatus()
        return granted
    }

    @MainActor
    @discardableResult
    static func requestScreenCapture(
        openSettingsIfDenied: Bool,
        republish: Bool,
        driver: Driver
    ) -> Bool {
        if driver.preflightScreenCapture() {
            return true
        }
        // システムの許可プロンプトを前面へ出すため、未許可の要求時だけ自アプリを前面化する
        driver.activateApp()
        let granted = driver.requestScreenCaptureAccess()
        if !granted, openSettingsIfDenied, let url = settingsURL(for: screenRecordingKey) {
            driver.openURL(url)
        }
        if republish {
            driver.republishStatus()
        }
        return granted
    }

    @MainActor
    @discardableResult
    static func requestMicrophone(
        openSettingsIfDenied: Bool,
        republish: Bool,
        driver: Driver
    ) async -> Bool {
        switch driver.microphoneStatus() {
        case .authorized:
            return true
        case .notDetermined:
            driver.activateApp()
            let granted = await driver.requestMicrophoneAccess()
            if republish {
                driver.republishStatus()
            }
            return granted
        case .denied, .restricted:
            if openSettingsIfDenied, let url = settingsURL(for: microphoneKey) {
                driver.openURL(url)
            }
            if republish {
                driver.republishStatus()
            }
            return false
        @unknown default:
            return false
        }
    }

    @MainActor
    @discardableResult
    static func requestAccessibility(
        openSettingsIfDenied: Bool,
        republish: Bool,
        driver: Driver
    ) -> Bool {
        if driver.isAccessibilityTrusted() {
            return true
        }
        driver.activateApp()
        let trusted = driver.requestAccessibilityWithPrompt()
        if !trusted, openSettingsIfDenied, let url = settingsURL(for: accessibilityKey) {
            driver.openURL(url)
        }
        if republish {
            driver.republishStatus()
        }
        return trusted
    }
}
