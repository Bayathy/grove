import Carbon.HIToolbox
import GroveKit

/// Grove Capture のショートカット。既定は ⌃⌥ + 頭文字で、設定画面から変えられる。
extension HotKeyAction {
    static let captureArea = Self(id: "captureArea", title: "範囲をキャプチャ", defaultKey: HotKey(keyCode: kVK_ANSI_A, modifiers: [.control, .option]))
    static let captureWindow = Self(id: "captureWindow", title: "ウィンドウをキャプチャ", defaultKey: HotKey(keyCode: kVK_ANSI_W, modifiers: [.control, .option]))
    static let captureFullscreen = Self(id: "captureFullscreen", title: "全画面をキャプチャ", defaultKey: HotKey(keyCode: kVK_ANSI_F, modifiers: [.control, .option]))
    static let captureText = Self(id: "captureText", title: "テキストを読み取る", defaultKey: HotKey(keyCode: kVK_ANSI_T, modifiers: [.control, .option]))
    static let recordArea = Self(id: "recordArea", title: "録画の開始・停止", defaultKey: HotKey(keyCode: kVK_ANSI_R, modifiers: [.control, .option]))

    static let captureActions: [Self] = [.captureArea, .captureWindow, .captureFullscreen, .captureText, .recordArea]
}
