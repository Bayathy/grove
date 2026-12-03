import AppKit
import GroveKit

enum Permissions {
    /// 画面収録の許可。未許可なら案内を出して false を返す。
    @MainActor
    static func ensureScreenCapture() -> Bool {
        // 初回はシステムのダイアログでアプリを一覧へ登録する。2 回目以降は何も出ないので案内を挟んでから設定を開く。
        if PermissionRequester.requestScreenCapture(openSettingsIfDenied: false) { return true }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "画面収録の許可が必要です"
        alert.informativeText = "システム設定 › プライバシーとセキュリティ › 画面収録とシステムオーディオ録音 で Grove Capture を許可し、アプリを再起動してください。"
        alert.addButton(withTitle: "システム設定を開く")
        alert.addButton(withTitle: "キャンセル")
        if alert.runModal() == .alertFirstButtonReturn {
            PermissionRequester.openSettings(for: PermissionRequester.screenRecordingKey)
        }
        return false
    }

    @MainActor
    static func ensureMicrophone() async -> Bool {
        // 録画開始時は拒否されていても設定画面へ飛ばさず、映像だけで録画を続ける
        await PermissionRequester.requestMicrophone(openSettingsIfDenied: false)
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
