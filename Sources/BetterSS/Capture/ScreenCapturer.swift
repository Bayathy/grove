import AppKit
@preconcurrency import ScreenCaptureKit

/// 範囲選択の前に撮っておく、ディスプレイ 1 枚分の静止画。
/// 先に静止画を撮ることで、オーバーレイ自身が写り込まず、ルーペに実ピクセルを出せる。
struct FrozenDisplay {
    let screen: NSScreen
    let image: CGImage
    var scale: Double { Double(image.width) / screen.frame.width }
}

/// ホバーでハイライトできるウィンドウ。frame は CoreGraphics のグローバル座標（主ディスプレイ左上原点）。
struct WindowCandidate: Equatable {
    let windowID: CGWindowID
    let frame: CGRect
    let title: String
}

enum CaptureError: LocalizedError {
    case noDisplay, windowNotFound
    var errorDescription: String? {
        switch self {
        case .noDisplay: "キャプチャできるディスプレイが見つかりません。"
        case .windowNotFound: "ウィンドウが見つかりません。"
        }
    }
}

enum ScreenCapturer {
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    static func shareableContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    /// 全ディスプレイを並列に撮影する。自アプリのウィンドウ（クイックアクセス等）は除外する。
    @MainActor
    static func freezeAllDisplays() async throws -> [FrozenDisplay] {
        let content = try await shareableContent()
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let screens = NSScreen.screens
        // SCContentFilter / SCStreamConfiguration は Sendable 注釈がないが、作成後に変更しないので箱に入れて並列タスクへ渡す
        let jobs: [(Int, Unchecked<(SCContentFilter, SCStreamConfiguration)>)] = screens.enumerated().compactMap { index, screen in
            guard let id = displayID(of: screen), let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.width = Int(Double(display.width) * screen.backingScaleFactor)
            config.height = Int(Double(display.height) * screen.backingScaleFactor)
            config.showsCursor = false
            config.captureResolution = .best
            return (index, Unchecked((filter, config)))
        }
        guard !jobs.isEmpty else { throw CaptureError.noDisplay }

        let images = try await withThrowingTaskGroup(of: (Int, Unchecked<CGImage>).self) { group in
            for (index, job) in jobs {
                group.addTask {
                    let (filter, config) = job.value
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    return (index, Unchecked(image))
                }
            }
            var result: [Int: CGImage] = [:]
            for try await (index, image) in group { result[index] = image.value }
            return result
        }
        return images.sorted { $0.key < $1.key }.map { FrozenDisplay(screen: screens[$0.key], image: $0.value) }
    }

    /// 単一ウィンドウを、背後を含めずに撮影する（角の透明部分を保持）。
    static func captureWindow(id: CGWindowID) async throws -> (CGImage, Double) {
        let content = try await shareableContent()
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowNotFound }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = Double(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width * scale)
        config.height = Int(filter.contentRect.height * scale)
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return (image, scale)
    }

    /// 前面から順に並んだ通常ウィンドウ（レイヤー 0）。CGWindowList は前後順を保証するので当たり判定に使う。
    static func visibleWindows() -> [WindowCandidate] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? pid_t) != ownPID,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let number = info[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 40, bounds.height >= 40 else { return nil }
            let title = (info[kCGWindowName as String] as? String) ?? (info[kCGWindowOwnerName as String] as? String) ?? ""
            return WindowCandidate(windowID: number, frame: bounds, title: title)
        }
    }

    /// CG グローバル座標（左上原点）→ AppKit グローバル座標（左下原点）。
    static func appKitRect(fromCG rect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Sendable 注釈のない、作成後に変更しない値を並行タスク間で受け渡すための箱。
struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
