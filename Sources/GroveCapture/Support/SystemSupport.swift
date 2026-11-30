import AppKit
import AVFoundation

enum Permissions {
    /// 画面収録の許可。未許可なら案内を出して false を返す。
    @MainActor
    static func ensureScreenCapture() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        // 初回はシステムのダイアログを出す。2 回目以降は何も出ないので自前で案内する。
        if CGRequestScreenCaptureAccess() { return true }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "画面収録の許可が必要です"
        alert.informativeText = "システム設定 › プライバシーとセキュリティ › 画面収録とシステムオーディオ録音 で Grove Capture を許可し、アプリを再起動してください。"
        alert.addButton(withTitle: "システム設定を開く")
        alert.addButton(withTitle: "キャンセル")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        return false
    }

    static func ensureMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
}

@MainActor
enum Sounds {
    private static let shutter: NSSound? = {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        return NSSound(contentsOfFile: path, byReference: true)
    }()

    static func playShutter() {
        guard Preferences.playSound else { return }
        shutter?.stop()
        shutter?.play()
    }
}
