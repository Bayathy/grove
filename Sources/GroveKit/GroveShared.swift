import Foundation

/// Grove の全アプリで共有する UserDefaults と分散通知の名前。
/// サンドボックス外のアプリなので App Group の entitlement は要らない。
/// macOS 15 以降は `group.` で始まるスイート名に確認ダイアログが出るため避ける。
public enum GroveShared {
    public static let suiteName = "dev.local.grove.shared"
    public static let hotKeysChangedNotification = Notification.Name("dev.local.grove.hotKeysChanged")
    public static let hotKeyRecordingChangedNotification = Notification.Name("dev.local.grove.hotKeyRecordingChanged")
    public static let statusChangedNotification = Notification.Name("dev.local.grove.statusChanged")
    public static let statusRequestNotification = Notification.Name("dev.local.grove.statusRequest")

    public static func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: suiteName) ?? .standard
    }
}

/// 通知センター（`DistributedNotificationCenter` を含む）の購読を、所有者の解放時に確実に解除するためのトークン。
/// `@MainActor` クラスの `deinit` は非隔離のため、解除処理だけを独立したオブジェクトへ切り出す。
final class NotificationObserverToken: @unchecked Sendable {
    private let center: NotificationCenter
    private let observer: NSObjectProtocol

    init(center: NotificationCenter, observer: NSObjectProtocol) {
        self.center = center
        self.observer = observer
    }

    deinit {
        center.removeObserver(observer)
    }
}
