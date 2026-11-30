import AppKit
import GroveCaptureCore
import GroveKit
import Observation

struct CaptureItem: Identifiable, Equatable {
    enum Kind: Equatable { case image, video, gif }

    let id = UUID()
    let kind: Kind
    /// キャッシュ領域の実ファイル。ドラッグアウトやコピーはこれを使う。
    var fileURL: URL
    let date: Date
    var thumbnail: NSImage
    let pixelSize: CGSize
    let pointScale: Double
    var savedURL: URL?
    /// 一度編集した項目の元画像。再編集はこちらと `document` から始め、装飾が二重にかからないようにする。
    var originalURL: URL?
    var document: ShotDocument?

    var kindLabel: String {
        switch kind {
        case .image: "Screenshot"
        case .video, .gif: "Recording"
        }
    }
}

/// 直近のキャプチャを保持し、ファイル I/O を担う。
/// 画像本体はメモリに抱えずキャッシュファイルに置き、サムネイルだけを持つ（5K 画像を 10 枚抱えると数百 MB になるため）。
@MainActor @Observable
final class CaptureStore {
    private(set) var items: [CaptureItem] = []
    private let maxItems = 10

    nonisolated static let cacheDirectory: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.local.grovecapture/Captures", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    nonisolated static let thumbnailMaxPixel = 640

    /// キャッシュ内のファイル名。保存時の名前は設定のパターンで別途付け直す。
    nonisolated static func cacheFileName(kind: String, ext: String, date: Date) -> String {
        FileNaming.name(pattern: "{type} {date} {time}", date: date, kind: kind, ext: ext)
    }

    init() {
        Task.detached(priority: .background) { Self.purgeOldCache() }
    }

    /// 画像をキャッシュに書き出して登録する。エンコードはメインスレッド外で行う。
    func addImage(_ image: CGImage, pointScale: Double, date: Date = .now) async -> CaptureItem? {
        let name = Self.cacheFileName(kind: "Screenshot", ext: "png", date: date)
        let url = FileNaming.uniqueURL(in: Self.cacheDirectory, fileName: name)
        guard let thumb = await Self.writePNG(image, pointScale: pointScale, to: url) else { return nil }
        let item = CaptureItem(
            kind: .image, fileURL: url, date: date,
            thumbnail: NSImage(cgImage: thumb, size: .zero),
            pixelSize: CGSize(width: image.width, height: image.height), pointScale: pointScale
        )
        insert(item)
        return item
    }

    func addMovie(_ kind: CaptureItem.Kind, at url: URL, thumbnail: CGImage?, pixelSize: CGSize, pointScale: Double, date: Date = .now) -> CaptureItem {
        let image = thumbnail.map { NSImage(cgImage: $0, size: .zero) } ?? NSImage(systemSymbolName: "video", accessibilityDescription: nil)!
        let item = CaptureItem(kind: kind, fileURL: url, date: date, thumbnail: image, pixelSize: pixelSize, pointScale: pointScale)
        insert(item)
        return item
    }

    /// エディタで編集した結果で既存の項目を置き換える。項目が履歴から押し出されていたら false。
    func replaceImage(of id: CaptureItem.ID, with image: CGImage, document: ShotDocument) async -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        let url = items[index].fileURL
        // 初回の編集では、上書き前に元画像を退避しておく
        if items[index].originalURL == nil {
            let original = url.deletingPathExtension().appendingPathExtension("orig.png")
            try? FileManager.default.removeItem(at: original)
            guard (try? FileManager.default.copyItem(at: url, to: original)) != nil else { return false }
            items[index].originalURL = original
        }
        guard let thumb = await Self.writePNG(image, pointScale: document.pointScale, to: url),
              let i = items.firstIndex(where: { $0.id == id }) else { return false }
        items[i].thumbnail = NSImage(cgImage: thumb, size: .zero)
        items[i].document = document
        // 保存済みファイルは編集前の内容なので、以後のドラッグや Finder 表示はキャッシュの最新版を使う
        items[i].savedURL = nil
        return true
    }

    /// PNG をメインスレッド外でエンコードして書き出し、成功したらサムネイルを返す。
    nonisolated private static func writePNG(_ image: CGImage, pointScale: Double, to url: URL) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard let data = ImageEncoding.pngData(image, pointScale: pointScale),
                  (try? data.write(to: url, options: .atomic)) != nil else { return nil }
            return ImageEncoding.downsample(image, maxPixel: thumbnailMaxPixel)
        }.value
    }

    private func insert(_ item: CaptureItem) {
        items.insert(item, at: 0)
        if items.count > maxItems { items.removeLast(items.count - maxItems) }
    }

    func item(_ id: CaptureItem.ID) -> CaptureItem? { items.first { $0.id == id } }

    // MARK: - Actions

    func copy(_ item: CaptureItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch item.kind {
        case .image:
            // 再エンコードせずにキャッシュの PNG をそのまま渡す
            if let data = try? Data(contentsOf: item.fileURL) {
                let pbItem = NSPasteboardItem()
                pbItem.setData(data, forType: .png)
                pb.writeObjects([pbItem])
            }
        case .gif:
            // GIF データとファイル URL の両方を載せ、貼り付け先が選べるようにする
            let pbItem = NSPasteboardItem()
            if let data = try? Data(contentsOf: item.fileURL) {
                pbItem.setData(data, forType: NSPasteboard.PasteboardType("com.compuserve.gif"))
            }
            pbItem.setString(item.fileURL.absoluteString, forType: .fileURL)
            pb.writeObjects([pbItem])
        case .video:
            pb.writeObjects([item.fileURL as NSURL])
        }
    }

    @discardableResult
    func save(_ item: CaptureItem) -> URL? {
        let name = Preferences.fileName(kind: item.kindLabel, ext: item.fileURL.pathExtension, date: item.date)
        let directory = Preferences.saveDirectory
        let dest = FileNaming.uniqueURL(in: directory, fileName: name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: item.fileURL, to: dest)
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].savedURL = dest }
        return dest
    }

    func remove(_ id: CaptureItem.ID) {
        items.removeAll { $0.id == id }
    }

    /// 3 日より古いキャッシュを消す。
    nonisolated private static func purgeOldCache() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let limit = Date.now.addingTimeInterval(-3 * 24 * 3600)
        for url in files {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now
            if date < limit { try? fm.removeItem(at: url) }
        }
    }
}
