import AppKit
import Carbon.HIToolbox
import Testing
@testable import GroveKit

/// キー名は TIS（キーボード配列）から読み、TIS はメインスレッドでしか呼べないので、メインアクターで動かす。
@MainActor @Suite struct HotKeyTests {
    private let action = HotKeyAction(id: "test", title: "テスト", defaultKey: HotKey(keyCode: kVK_ANSI_A, modifiers: [.control, .option]))

    /// テスト専用のドメイン。実機のアプリの設定には触れない。
    private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
        let name = "test.grove.hotkey.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    @Test func displayOrdersModifiersLikeApple() {
        let key = HotKey(keyCode: kVK_Space, modifiers: [.command, .shift, .option, .control])
        #expect(key.display == "⌃⌥⇧⌘Space")
    }

    @Test func dropsIrrelevantModifiers() {
        let key = HotKey(keyCode: kVK_ANSI_A, modifiers: [.control, .capsLock, .function])
        #expect(key.modifiers == [.control])
    }

    @Test func requiresControlOrOption() {
        #expect(HotKey(keyCode: kVK_ANSI_A, modifiers: [.control, .option]).isValid)
        #expect(HotKey(keyCode: kVK_ANSI_A, modifiers: [.option, .command]).isValid)
        // ⌘ だけだと ⌘C や ⌘Q など各アプリの操作を奪う
        #expect(!HotKey(keyCode: kVK_ANSI_C, modifiers: [.command]).isValid)
        #expect(!HotKey(keyCode: kVK_ANSI_A, modifiers: [.shift]).isValid)
        #expect(!HotKey(keyCode: kVK_ANSI_A, modifiers: []).isValid)
    }

    @Test func usesDefaultWhenNothingStored() {
        withDefaults { defaults in
            #expect(HotKeyCenter.storedKey(for: action, in: defaults) == action.defaultKey)
        }
    }

    @Test func storesAndRestoresKey() {
        withDefaults { defaults in
            let key = HotKey(keyCode: kVK_ANSI_S, modifiers: [.command, .shift])
            HotKeyCenter.store(key, for: action, in: defaults)
            #expect(HotKeyCenter.storedKey(for: action, in: defaults) == key)
        }
    }

    @Test func storesDisabledState() {
        withDefaults { defaults in
            HotKeyCenter.store(nil, for: action, in: defaults)
            #expect(HotKeyCenter.storedKey(for: action, in: defaults) == nil)
        }
    }

    @Test func fallsBackToDefaultOnBrokenValue() {
        withDefaults { defaults in
            defaults.set("{broken", forKey: HotKeyCenter.defaultsKey(action))
            #expect(HotKeyCenter.storedKey(for: action, in: defaults) == action.defaultKey)
        }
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
