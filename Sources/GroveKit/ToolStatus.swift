import Foundation

/// 各ツールが共有スイートへ書き出す実行時の状態。ダッシュボードから版・許可・キー登録失敗を読み取る。
public struct ToolStatus: Codable, Equatable, Sendable {
    public var version: String
    public var permissions: [String: Bool]
    public var failedActionIDs: [String]
    public var updatedAt: Date

    public init(
        version: String,
        permissions: [String: Bool],
        failedActionIDs: [String],
        updatedAt: Date = .now
    ) {
        self.version = version
        self.permissions = permissions
        self.failedActionIDs = failedActionIDs
        self.updatedAt = updatedAt
    }

    public static func storageKey(for tool: GroveTool) -> String {
        "status.\(tool.bundleID)"
    }

    public static func load(for tool: GroveTool, from defaults: UserDefaults = GroveShared.makeDefaults()) -> ToolStatus? {
        guard let raw = defaults.string(forKey: storageKey(for: tool)) else { return nil }
        return try? JSONDecoder().decode(ToolStatus.self, from: Data(raw.utf8))
    }

    public func save(for tool: GroveTool, to defaults: UserDefaults = GroveShared.makeDefaults()) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self),
              let text = String(data: data, encoding: .utf8) else { return }
        defaults.set(text, forKey: Self.storageKey(for: tool))
    }
}

/// 実行中アプリの `ToolStatus` を共有スイートへ書き出し、分散通知で知らせる。
/// 起動時・ショートカット再登録時・他アプリからの要求（`statusRequest`）受信時に公開する。
@MainActor
public final class ToolStatusPublisher {
    private final class WeakBox {
        weak var value: ToolStatusPublisher?

        init(_ value: ToolStatusPublisher) {
            self.value = value
        }
    }

    /// 権限要求の直後に同一プロセス内の起動中パブリッシャへ再公開させるための弱参照一覧。
    private static var activePublishers: [WeakBox] = []

    private let tool: GroveTool?
    private let defaults: UserDefaults
    private let hotKeyCenter: HotKeyCenter
    private let version: String
    private let permissionsProvider: () -> [String: Bool]
    private let changedNotification: Notification.Name?
    private let requestNotification: Notification.Name?
    private let now: () -> Date
    private var requestObserverToken: NotificationObserverToken?
    private var started = false

    public init(
        tool: GroveTool? = .current,
        defaults: UserDefaults = GroveShared.makeDefaults(),
        hotKeyCenter: HotKeyCenter = .shared,
        version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0",
        changedNotification: Notification.Name? = GroveShared.statusChangedNotification,
        requestNotification: Notification.Name? = GroveShared.statusRequestNotification,
        now: @escaping () -> Date = { .now },
        permissions: @escaping () -> [String: Bool]
    ) {
        self.tool = tool
        self.defaults = defaults
        self.hotKeyCenter = hotKeyCenter
        self.version = version
        self.changedNotification = changedNotification
        self.requestNotification = requestNotification
        self.now = now
        self.permissionsProvider = permissions
    }

    /// 状態の公開と、再登録・外部要求の監視を始める。重複して呼んでも一度だけ登録する。
    public func start() {
        guard !started else { return }
        started = true
        Self.activePublishers.removeAll { $0.value == nil }
        Self.activePublishers.append(WeakBox(self))
        hotKeyCenter.addReloadObserver { [weak self] in
            self?.publish()
        }
        if let requestNotification {
            let center = DistributedNotificationCenter.default()
            let observer = center.addObserver(
                forName: requestNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.publish()
                }
            }
            requestObserverToken = NotificationObserverToken(center: center, observer: observer)
        }
        publish()
    }

    /// 同一プロセス内で起動中のすべてのパブリッシャに最新状態を再公開させる。
    public static func republishActive() {
        activePublishers.removeAll { $0.value == nil }
        for box in activePublishers {
            box.value?.publish()
        }
    }

    /// いまの状態を共有スイートへ書き込み、`statusChanged` を通知する。
    public func publish() {
        guard let tool else { return }
        let status = ToolStatus(
            version: version,
            permissions: permissionsProvider(),
            failedActionIDs: hotKeyCenter.failedActionIDs.sorted(),
            updatedAt: now()
        )
        status.save(for: tool, to: defaults)
        if let changedNotification {
            DistributedNotificationCenter.default().postNotificationName(
                changedNotification,
                object: tool.bundleID,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }
}
