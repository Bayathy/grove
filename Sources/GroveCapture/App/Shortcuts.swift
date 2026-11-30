import Carbon.HIToolbox
import GroveKit

extension HotKeyCenter.Shortcut {
    static let captureText = Self(keyCode: kVK_ANSI_2, modifiers: [.option, .shift], display: "⌥⇧2")
    static let captureFullscreen = Self(keyCode: kVK_ANSI_3, modifiers: [.option, .shift], display: "⌥⇧3")
    static let captureArea = Self(keyCode: kVK_ANSI_4, modifiers: [.option, .shift], display: "⌥⇧4")
    static let captureWindow = Self(keyCode: kVK_ANSI_5, modifiers: [.option, .shift], display: "⌥⇧5")
    static let recordArea = Self(keyCode: kVK_ANSI_6, modifiers: [.option, .shift], display: "⌥⇧6")
}
