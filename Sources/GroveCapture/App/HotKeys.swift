import AppKit
import Carbon.HIToolbox

/// グローバルショートカット。Carbon の RegisterEventHotKey はアクセシビリティ権限が不要で、
/// 押下イベントだけを受け取るので、全キー監視（CGEventTap）より軽く安全。
@MainActor
final class HotKeyCenter {
    struct Shortcut {
        let keyCode: Int
        let modifiers: NSEvent.ModifierFlags
        let display: String
    }

    static let shared = HotKeyCenter()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
            )
            let id = hotKeyID.id
            // Carbon のイベントはメインスレッドで届く
            MainActor.assumeIsolated { HotKeyCenter.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }

    func register(_ shortcut: Shortcut, action: @escaping () -> Void) {
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4752_5643), id: id) // 'GRVC'
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode), carbonModifiers(shortcut.modifiers), hotKeyID,
            GetApplicationEventTarget(), 0, &ref
        )
        guard status == noErr, let ref else { return }
        refs.append(ref)
        handlers[id] = action
    }

    private func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }
}

extension HotKeyCenter.Shortcut {
    static let captureText = Self(keyCode: kVK_ANSI_2, modifiers: [.option, .shift], display: "⌥⇧2")
    static let captureFullscreen = Self(keyCode: kVK_ANSI_3, modifiers: [.option, .shift], display: "⌥⇧3")
    static let captureArea = Self(keyCode: kVK_ANSI_4, modifiers: [.option, .shift], display: "⌥⇧4")
    static let captureWindow = Self(keyCode: kVK_ANSI_5, modifiers: [.option, .shift], display: "⌥⇧5")
    static let recordArea = Self(keyCode: kVK_ANSI_6, modifiers: [.option, .shift], display: "⌥⇧6")
    static let clipboard = Self(keyCode: kVK_ANSI_V, modifiers: [.option, .shift], display: "⌥⇧V")
}
