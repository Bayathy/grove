import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import GroveKit

@Suite struct SystemScreenshotShortcutsTests {
    @Test func nilOrEmptyDictionaryReturnsAllFiveDefaults() {
        let fromNil = SystemScreenshotShortcuts.parseEnabledShortcuts(from: nil)
        #expect(fromNil == SystemScreenshotShortcuts.definitions)
        #expect(fromNil.map(\.id) == [28, 29, 30, 31, 184])
        #expect(fromNil[0].key == HotKey(keyCode: kVK_ANSI_3, modifiers: [.command, .shift]))
        #expect(fromNil[1].key == HotKey(keyCode: kVK_ANSI_3, modifiers: [.control, .command, .shift]))
        #expect(fromNil[2].key == HotKey(keyCode: kVK_ANSI_4, modifiers: [.command, .shift]))
        #expect(fromNil[3].key == HotKey(keyCode: kVK_ANSI_4, modifiers: [.control, .command, .shift]))
        #expect(fromNil[4].key == HotKey(keyCode: kVK_ANSI_5, modifiers: [.command, .shift]))

        let fromEmpty = SystemScreenshotShortcuts.parseEnabledShortcuts(from: [:])
        #expect(fromEmpty == SystemScreenshotShortcuts.definitions)
    }

    @Test func excludesDisabledEntriesWhileKeepingUnspecifiedDefaults() {
        // plist 由来では Bool のほかに NSNumber(0) / Int(0) も渡り得るため両方確かめる
        let raw: [String: Any] = [
            "30": [
                "enabled": false,
                "value": [
                    "parameters": [52, kVK_ANSI_4, 1_179_648],
                    "type": "standard",
                ],
            ],
            "184": [
                "enabled": NSNumber(value: 0),
                "value": [
                    "parameters": [53, kVK_ANSI_5, 1_179_648],
                    "type": "standard",
                ],
            ],
        ]

        let parsed = SystemScreenshotShortcuts.parseEnabledShortcuts(from: raw)
        #expect(parsed.map(\.id) == [28, 29, 31])
    }

    @Test func usesStoredKeyWhenParametersAreRemapped() {
        // 1_179_648 = NSEvent.ModifierFlags([.command, .shift]).rawValue
        let raw: [String: Any] = [
            "30": [
                "enabled": NSNumber(value: 1),
                "value": [
                    "parameters": [54, kVK_ANSI_6, 1_179_648],
                    "type": "standard",
                ],
            ],
        ]

        let parsed = SystemScreenshotShortcuts.parseEnabledShortcuts(from: raw)
        let entry30 = parsed.first { $0.id == 30 }
        #expect(entry30?.key == HotKey(keyCode: kVK_ANSI_6, modifiers: [.command, .shift]))
        #expect(entry30?.title == "選択部分のピクチャをファイルとして保存")
    }

    @Test func excludesClearedKeyCode65535EvenWhenMarkedEnabled() {
        // システム設定でキー割り当てを空にすると parameters の keyCode が 65535 (0xFFFF) になる
        let raw: [String: Any] = [
            "28": [
                "enabled": 1,
                "value": [
                    "parameters": [65_535, 65_535, 0],
                    "type": "standard",
                ],
            ],
        ]

        let parsed = SystemScreenshotShortcuts.parseEnabledShortcuts(from: raw)
        #expect(parsed.map(\.id) == [29, 30, 31, 184])
    }

    @Test func matchesOnlyEnabledShortcutWithSameKeyCodeAndModifiers() {
        let raw: [String: Any] = [
            "30": [
                "enabled": false,
                "value": [
                    "parameters": [52, kVK_ANSI_4, 1_179_648],
                    "type": "standard",
                ],
            ],
            "184": [
                "enabled": true,
                "value": [
                    "parameters": [54, kVK_ANSI_6, 1_179_648],
                    "type": "standard",
                ],
            ],
        ]
        let enabled = SystemScreenshotShortcuts.parseEnabledShortcuts(from: raw)

        // 無効化された ⌘⇧4 (ID 30) には一致せず、有効な ⌃⌘⇧4 (ID 31) には一致する
        #expect(
            SystemScreenshotShortcuts.systemShortcut(
                matching: HotKey(keyCode: kVK_ANSI_4, modifiers: [.command, .shift]),
                in: enabled
            ) == nil
        )
        #expect(
            SystemScreenshotShortcuts.systemShortcut(
                matching: HotKey(keyCode: kVK_ANSI_4, modifiers: [.control, .command, .shift]),
                in: enabled
            ) == "選択部分のピクチャをクリップボードにコピー"
        )

        // キーを変更した ID 184 は変更後の ⌘⇧6 で一致し、既定の ⌘⇧5 では一致しない
        #expect(
            SystemScreenshotShortcuts.systemShortcut(
                matching: HotKey(keyCode: kVK_ANSI_5, modifiers: [.command, .shift]),
                in: enabled
            ) == nil
        )
        #expect(
            SystemScreenshotShortcuts.systemShortcut(
                matching: HotKey(keyCode: kVK_ANSI_6, modifiers: [.command, .shift]),
                in: enabled
            ) == "スクリーンショットと収録のオプション"
        )

        // 修飾キーが違う組み合わせは一致しない
        #expect(
            SystemScreenshotShortcuts.systemShortcut(
                matching: HotKey(keyCode: kVK_ANSI_3, modifiers: [.control, .option]),
                in: enabled
            ) == nil
        )
    }
}
