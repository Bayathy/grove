import AppKit
import Carbon.HIToolbox
import SwiftUI

/// キーと修飾キーの組み合わせ。UserDefaults に JSON で保存する。
public struct HotKey: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    /// NSEvent.ModifierFlags の rawValue のうち ⌃⌥⇧⌘ だけを持つ。
    public var modifierFlags: UInt

    public static let relevantModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    public init(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = UInt32(keyCode)
        self.modifierFlags = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    public var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierFlags) }

    /// グローバルショートカットとして使えるか。⌃ か ⌥、または ⌘⇧ の両方を含む必要がある。
    /// ⌘⇧ + キーは文字入力にならず、⌘ だけは ⌘C や ⌘Q など各アプリの操作を奪い、⇧ だけや修飾なしは文字入力とぶつかる。
    public var isValid: Bool {
        !modifiers.intersection([.control, .option]).isEmpty || modifiers.isSuperset(of: [.command, .shift])
    }

    private typealias ModifierEntry = (flag: NSEvent.ModifierFlags, symbol: String, carbon: Int, swiftUI: SwiftUI.EventModifiers)

    /// 修飾キーごとの表記・Carbon・SwiftUI の対応。Apple の表記順（⌃⌥⇧⌘）に並べる。
    private static let modifierTable: [ModifierEntry] = [
        (.control, "⌃", controlKey, .control),
        (.option, "⌥", optionKey, .option),
        (.shift, "⇧", shiftKey, .shift),
        (.command, "⌘", cmdKey, .command),
    ]

    private var activeModifiers: [ModifierEntry] {
        Self.modifierTable.filter { modifiers.contains($0.flag) }
    }

    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        for entry in activeModifiers { result |= UInt32(entry.carbon) }
        return result
    }

    /// メニューや設定に出す表記。
    public var display: String {
        activeModifiers.map(\.symbol).joined() + Self.keyName(keyCode)
    }

    /// SwiftUI のメニューにキーを表示するための値。メニューで表せないキー（英数・かな、テンキーなど）は nil。
    public var keyboardShortcut: KeyboardShortcut? {
        guard let equivalent = keyEquivalent else { return nil }
        var flags: SwiftUI.EventModifiers = []
        for entry in activeModifiers { flags.insert(entry.swiftUI) }
        return KeyboardShortcut(equivalent, modifiers: flags)
    }

    private var keyEquivalent: KeyEquivalent? {
        if let special = Self.specialKeyEquivalents[keyCode] { return special }
        if let index = Self.functionKeys.firstIndex(of: Int(keyCode)),
           let scalar = UnicodeScalar(NSF1FunctionKey + index) {
            return KeyEquivalent(Character(scalar))
        }
        guard !Self.keypadKeys.contains(Int(keyCode)), Self.specialKeyNames[keyCode] == nil else { return nil }
        let name = Self.keyName(keyCode)
        guard name.count == 1, let character = name.lowercased().first else { return nil }
        return KeyEquivalent(character)
    }

    static let specialKeyEquivalents: [UInt32: KeyEquivalent] = [
        UInt32(kVK_Return): .return, UInt32(kVK_Tab): .tab, UInt32(kVK_Space): .space,
        UInt32(kVK_Delete): .delete, UInt32(kVK_ForwardDelete): .deleteForward, UInt32(kVK_Escape): .escape,
        UInt32(kVK_LeftArrow): .leftArrow, UInt32(kVK_RightArrow): .rightArrow, UInt32(kVK_UpArrow): .upArrow,
        UInt32(kVK_DownArrow): .downArrow, UInt32(kVK_Home): .home, UInt32(kVK_End): .end,
        UInt32(kVK_PageUp): .pageUp, UInt32(kVK_PageDown): .pageDown,
    ]

    static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    static let keypadKeys: Set<Int> = [
        kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4,
        kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9,
        kVK_ANSI_KeypadDecimal, kVK_ANSI_KeypadMultiply, kVK_ANSI_KeypadPlus, kVK_ANSI_KeypadClear,
        kVK_ANSI_KeypadDivide, kVK_ANSI_KeypadEnter, kVK_ANSI_KeypadMinus, kVK_ANSI_KeypadEquals,
        kVK_JIS_KeypadComma,
    ]

    static let specialKeyNames: [UInt32: String] = [
        UInt32(kVK_Return): "↩", UInt32(kVK_Tab): "⇥", UInt32(kVK_Space): "Space", UInt32(kVK_Delete): "⌫",
        UInt32(kVK_ForwardDelete): "⌦", UInt32(kVK_Escape): "⎋", UInt32(kVK_LeftArrow): "←",
        UInt32(kVK_RightArrow): "→", UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓",
        UInt32(kVK_Home): "↖", UInt32(kVK_End): "↘", UInt32(kVK_PageUp): "⇞", UInt32(kVK_PageDown): "⇟",
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3", UInt32(kVK_F4): "F4",
        UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6", UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8",
        UInt32(kVK_F9): "F9", UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
        UInt32(kVK_F13): "F13", UInt32(kVK_F14): "F14", UInt32(kVK_F15): "F15", UInt32(kVK_F16): "F16",
        UInt32(kVK_F17): "F17", UInt32(kVK_F18): "F18", UInt32(kVK_F19): "F19", UInt32(kVK_F20): "F20",
        UInt32(kVK_JIS_Eisu): "英数", UInt32(kVK_JIS_Kana): "かな", UInt32(kVK_Help): "Help",
    ]

    /// キーコードを、いまのキーボード配列（JIS / US など）で刻印どおりの文字にする。
    /// TIS を使うので、メインスレッドから呼ぶこと（画面の表示から呼ぶ前提）。
    static func keyName(_ keyCode: UInt32) -> String {
        if let special = specialKeyNames[keyCode] { return special }
        // テンキーはメイン行と同じ文字になるので、区別できるよう印を付ける
        if keypadKeys.contains(Int(keyCode)) { return "テンキー" + layoutCharacter(keyCode) }
        return layoutCharacter(keyCode)
    }

    private static func layoutCharacter(_ keyCode: UInt32) -> String {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "#\(keyCode)"
        }
        let layout = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = layout.withUnsafeBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(
                base, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState, chars.count, &length, &chars
            )
        }
        guard status == noErr, length > 0 else { return "#\(keyCode)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

/// ショートカットで呼び出す操作。キーの既定値と、設定画面に出す名前を持つ。
public struct HotKeyAction: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let defaultKey: HotKey

    public init(id: String, title: String, defaultKey: HotKey) {
        self.id = id
        self.title = title
        self.defaultKey = defaultKey
    }
}

/// 各ツールの操作定義。他アプリとの衝突検出やダッシュボードからの呼び出しのため GroveKit に集約する。
/// 既定は ⌃⌥ + 頭文字で、設定画面から変えられる。
public extension HotKeyAction {
    static let captureArea = Self(id: "captureArea", title: "範囲をキャプチャ", defaultKey: HotKey(keyCode: kVK_ANSI_A, modifiers: [.control, .option]))
    static let captureWindow = Self(id: "captureWindow", title: "ウィンドウをキャプチャ", defaultKey: HotKey(keyCode: kVK_ANSI_W, modifiers: [.control, .option]))
    static let captureFullscreen = Self(id: "captureFullscreen", title: "全画面をキャプチャ", defaultKey: HotKey(keyCode: kVK_ANSI_F, modifiers: [.control, .option]))
    static let captureText = Self(id: "captureText", title: "テキストを読み取る", defaultKey: HotKey(keyCode: kVK_ANSI_T, modifiers: [.control, .option]))
    static let recordArea = Self(id: "recordArea", title: "録画の開始・停止", defaultKey: HotKey(keyCode: kVK_ANSI_R, modifiers: [.control, .option]))

    static let clipboard = Self(id: "clipboard", title: "クリップボード履歴", defaultKey: HotKey(keyCode: kVK_ANSI_V, modifiers: [.control, .option]))

    static let noteToggle = Self(id: "noteToggle", title: "メモを開く・閉じる", defaultKey: HotKey(keyCode: kVK_ANSI_N, modifiers: [.control, .option]))

    static let switchWindows = Self(id: "switchWindows", title: "ウィンドウを切り替える", defaultKey: HotKey(keyCode: kVK_Tab, modifiers: [.option]))
}
