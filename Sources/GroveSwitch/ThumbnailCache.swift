import AppKit
import GroveSwitchCore
import Observation
@preconcurrency import ScreenCaptureKit

/// ScreenCaptureKit で各ウィンドウの小さなサムネイルを並列取得し、windowID ごとにキャッシュする。
/// パネルを表示した直後にバックグラウンドで取り直し、届いたものからカードへ差し込む。
@MainActor @Observable
final class ThumbnailCache {
    /// 208x114pt のカード枠に対して 2x Retina 相当の上限ピクセル数。
    private static let maxPixelWidth: CGFloat = 416
    private static let maxPixelHeight: CGFloat = 256
    private static let maxConcurrentCaptures = 6

    private(set) var thumbnails: [CGWindowID: CGImage] = [:]
    @ObservationIgnored private var iconCache: [pid_t: NSImage] = [:]
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    func image(for windowID: CGWindowID) -> CGImage? {
        thumbnails[windowID]
    }

    func appIcon(for entry: WindowEntry) -> NSImage? {
        if let cached = iconCache[entry.pid] {
            return cached
        }
        if let runningIcon = NSRunningApplication(processIdentifier: entry.pid)?.icon {
            iconCache[entry.pid] = runningIcon
            return runningIcon
        }
        if let bundleID = entry.bundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            iconCache[entry.pid] = icon
            return icon
        }
        return nil
    }

    /// 表示中の一覧に合わせてキャッシュを整理し、全ウィンドウの最新サムネイルを並列に取得する。
    func refresh(entries: [WindowEntry]) {
        cancelRefresh()
        let validIDs = Set(entries.map(\.windowID))
        thumbnails = thumbnails.filter { validIDs.contains($0.key) }

        guard !entries.isEmpty, SwitchPermission.hasScreenRecording() else { return }

        let orderedIDs = entries.map(\.windowID)
        refreshTask = Task { [weak self] in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
                  !Task.isCancelled else {
                return
            }

            let scWindowsByID = Dictionary(uniqueKeysWithValues: content.windows.map { ($0.windowID, $0) })
            let jobs: [(CGWindowID, UncheckedSendable<(SCContentFilter, SCStreamConfiguration)>)] = orderedIDs.compactMap { wid in
                guard let scWindow = scWindowsByID[wid] else { return nil }
                let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                let sourceSize = filter.contentRect.size.width > 1 && filter.contentRect.size.height > 1
                    ? filter.contentRect.size
                    : scWindow.frame.size
                guard sourceSize.width > 1, sourceSize.height > 1 else { return nil }

                let scale = min(Self.maxPixelWidth / sourceSize.width, Self.maxPixelHeight / sourceSize.height, 2.0)
                let config = SCStreamConfiguration()
                config.width = max(1, Int((sourceSize.width * scale).rounded()))
                config.height = max(1, Int((sourceSize.height * scale).rounded()))
                config.showsCursor = false
                config.captureResolution = .nominal
                config.ignoreShadowsSingleWindow = true
                config.shouldBeOpaque = false
                return (wid, UncheckedSendable((filter, config)))
            }

            guard !jobs.isEmpty else { return }

            await withTaskGroup(of: (CGWindowID, UncheckedSendable<CGImage>?).self) { group in
                var nextIndex = 0
                let initial = min(Self.maxConcurrentCaptures, jobs.count)
                while nextIndex < initial {
                    let (wid, job) = jobs[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        let (filter, config) = job.value
                        guard let cgImage = try? await SCScreenshotManager.captureImage(
                            contentFilter: filter,
                            configuration: config
                        ) else {
                            return (wid, nil)
                        }
                        return (wid, UncheckedSendable(cgImage))
                    }
                }

                for await (wid, captured) in group {
                    if Task.isCancelled { break }
                    if let cgImage = captured?.value {
                        self?.thumbnails[wid] = cgImage
                    }
                    if nextIndex < jobs.count {
                        let (nextWID, nextJob) = jobs[nextIndex]
                        nextIndex += 1
                        group.addTask {
                            let (filter, config) = nextJob.value
                            guard let cgImage = try? await SCScreenshotManager.captureImage(
                                contentFilter: filter,
                                configuration: config
                            ) else {
                                return (nextWID, nil)
                            }
                            return (nextWID, UncheckedSendable(cgImage))
                        }
                    }
                }
            }
        }
    }

    func cancelRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    #if DEBUG
    /// セルフテスト用に固定のサムネイルとアイコンを差し込む。
    func seedForSelfTest(thumbnails: [CGWindowID: CGImage], icons: [pid_t: NSImage]) {
        cancelRefresh()
        self.thumbnails = thumbnails
        self.iconCache = icons
    }
    #endif
}

/// Sendable 注釈のない ScreenCaptureKit オブジェクトを作成後に変更せず並列タスクへ渡すための箱。
private struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
