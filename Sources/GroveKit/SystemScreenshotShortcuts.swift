import AppKit
import Carbon.HIToolbox
import Foundation

/// macOS 標準のスクリーンショット用ショートカット。
/// 有効なあいだは OS が先にキーを奪い、アプリのホットキーも記録中の keyDown も届かないため、
/// システム設定自体は書き換えずに現在の状態だけを読み取って案内と設定ペインへの誘導に使う。
public enum SystemScreenshotShortcuts {
    struct Entry: Equatable, Sendable {
        let id: Int
        let title: String
        let key: HotKey
    }

    private static let suiteName = "com.apple.symbolichotkeys"
    private static let dictionaryKey = "AppleSymbolicHotKeys"

    /// システム設定のキーボードペイン URL。
    /// `?Shortcuts` アンカーは macOS の版によって「修飾キー」シートを誤って開く不具合があるため、
    /// 「キーボードショートカット…」ボタンが並ぶキーボード設定トップを確実に開く。
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!

    /// macOS が持つ 5 つのスクリーンショット操作の既定値。
    /// `com.apple.symbolichotkeys` に項目がない ID は未変更（有効・既定キー）を意味する。
    static let definitions: [Entry] = [
        Entry(
            id: 28,
            title: "画面のピクチャをファイルとして保存",
            key: HotKey(keyCode: kVK_ANSI_3, modifiers: [.command, .shift])
        ),
        Entry(
            id: 29,
            title: "画面のピクチャをクリップボードにコピー",
            key: HotKey(keyCode: kVK_ANSI_3, modifiers: [.control, .command, .shift])
        ),
        Entry(
            id: 30,
            title: "選択部分のピクチャをファイルとして保存",
            key: HotKey(keyCode: kVK_ANSI_4, modifiers: [.command, .shift])
        ),
        Entry(
            id: 31,
            title: "選択部分のピクチャをクリップボードにコピー",
            key: HotKey(keyCode: kVK_ANSI_4, modifiers: [.control, .command, .shift])
        ),
        Entry(
            id: 184,
            title: "スクリーンショットと収録のオプション",
            key: HotKey(keyCode: kVK_ANSI_5, modifiers: [.command, .shift])
        ),
    ]

    /// `AppleSymbolicHotKeys` 辞書から現在有効なスクリーンショット用ショートカットを取り出す純粋関数。
    static func parseEnabledShortcuts(from rawHotKeys: [String: Any]?) -> [Entry] {
        definitions.compactMap { definition in
            guard let rawEntry = rawHotKeys?[String(definition.id)] as? [String: Any] else {
                return definition
            }
            let isEnabled = parseBool(rawEntry["enabled"]) ?? true
            guard isEnabled else { return nil }

            guard let value = rawEntry["value"] as? [String: Any],
                  let parameters = value["parameters"] as? [Any],
                  parameters.count >= 3,
                  let keyCode = parseInt(parameters[1]),
                  let modifierMask = parseInt(parameters[2]) else {
                return definition
            }
            // keyCode 65535 (0xFFFF) はシステム設定でキー割り当てが空にされた状態を表す
            guard keyCode >= 0, keyCode < Int(UInt16.max) else { return nil }
            let modifiers = NSEvent.ModifierFlags(rawValue: UInt(bitPattern: modifierMask))
            return Entry(id: definition.id, title: definition.title, key: HotKey(keyCode: keyCode, modifiers: modifiers))
        }
    }

    /// 現在の `com.apple.symbolichotkeys` から有効なスクリーンショット用ショートカット一覧を読み取る。
    static func enabledShortcuts() -> [Entry] {
        let raw = UserDefaults(suiteName: suiteName)?.dictionary(forKey: dictionaryKey)
        return parseEnabledShortcuts(from: raw)
    }

    /// スクリーンショット用ショートカットが一つでも有効か。
    public static var isAnyEnabled: Bool { !enabledShortcuts().isEmpty }

    /// 指定したキーと同じ keyCode・修飾キーを持つ有効なシステムショートカットの操作名を返す。
    static func systemShortcut(matching key: HotKey, in enabled: [Entry]) -> String? {
        enabled.first { $0.key == key }?.title
    }

    /// システム設定のキーボードペインを開く。
    @MainActor
    public static func openSettings() {
        NSWorkspace.shared.open(settingsURL)
    }

    private static func parseBool(_ raw: Any?) -> Bool? {
        if let bool = raw as? Bool { return bool }
        if let int = raw as? Int { return int != 0 }
        if let number = raw as? NSNumber { return number.boolValue }
        return nil
    }

    private static func parseInt(_ raw: Any) -> Int? {
        if let int = raw as? Int { return int }
        if let uint = raw as? UInt { return Int(exactly: uint) }
        if let number = raw as? NSNumber { return number.intValue }
        return nil
    }
}
