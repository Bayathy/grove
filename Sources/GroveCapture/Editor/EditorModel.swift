import AppKit
import GroveCaptureCore
import GroveKit
import SwiftUI
import UniformTypeIdentifiers

enum EditorTool: String, CaseIterable, Identifiable {
    case select, arrow, line, rectangle, ellipse, text, highlight, pixelate, step, crop

    var id: Self { self }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .highlight: "highlighter"
        case .pixelate: "checkerboard.rectangle"
        case .step: "1.circle"
        case .crop: "crop"
        }
    }

    var title: String {
        switch self {
        case .select: "選択"
        case .arrow: "矢印"
        case .line: "直線"
        case .rectangle: "矩形"
        case .ellipse: "楕円"
        case .text: "テキスト"
        case .highlight: "マーカー"
        case .pixelate: "モザイク"
        case .step: "番号"
        case .crop: "トリミング"
        }
    }

    /// 単キーのショートカット。
    var key: Character {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .line: "l"
        case .rectangle: "r"
        case .ellipse: "o"
        case .text: "t"
        case .highlight: "h"
        case .pixelate: "b"
        case .step: "n"
        case .crop: "c"
        }
    }

    var annotationKind: AnnotationKind? {
        switch self {
        case .arrow: .arrow
        case .line: .line
        case .rectangle: .rectangle
        case .ellipse: .ellipse
        case .text: .text
        case .highlight: .highlight
        case .pixelate: .pixelate
        case .step: .step
        case .select, .crop: nil
        }
    }
}

@MainActor @Observable
final class EditorModel {
    let captureID: CaptureItem.ID?
    /// 元画像（フル解像度）。書き出しにだけ使う。
    let source: CGImage
    /// 表示用の縮小版。プレビュー描画はこちらを使い、毎フレームの縮小コストを避ける。
    let previewSource: CGImage
    /// インスペクタの見本用サムネイル。
    let swatchImage: NSImage

    private(set) var document: ShotDocument
    var isStyled: Bool { didSet { applySpec() } }
    var styledSpec: BeautifySpec { didSet { applySpec(); Preferences.lastSpec = styledSpec } }

    var tool: EditorTool = .arrow { didSet { if tool != .select { selectedID = nil } } }
    var color: RGBA = EditorModel.palette[0] { didSet { applyToSelection { $0.color = color } } }
    var lineWidth: Double = 4 { didSet { applyToSelection { $0.lineWidth = lineWidth } } }
    var selectedID: Annotation.ID?
    /// 画面下に短く出す結果表示。
    var toast: String?

    private var undoStack: [Snapshot] = []
    private var redoBeforeLastAdd: [Snapshot] = []
    /// キャンバスで入力中のテキストを確定させる。書き出しの直前に呼ぶ（CanvasView が設定する）。
    @ObservationIgnored var commitPendingEdits: (() -> Void)?
    private var redoStack: [Snapshot] = []
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private struct Snapshot { var annotations: [Annotation]; var crop: CGRect? }

    static let palette: [RGBA] = [
        RGBA(hex: 0xFF3B30), RGBA(hex: 0xFF9500), RGBA(hex: 0xFFCC00),
        RGBA(hex: 0x34C759), RGBA(hex: 0x007AFF), RGBA(hex: 0xAF52DE),
        RGBA(hex: 0x1C1C1E), RGBA.white,
    ]
    static let widths: [Double] = [2, 4, 7]

    init(captureID: CaptureItem.ID?, source: CGImage, pointScale: Double, document: ShotDocument? = nil) {
        self.captureID = captureID
        self.source = source
        // 表示上限（一般的な 5K 画面の幅）を超える分は縮小しておく
        self.previewSource = ImageEncoding.downsample(source, maxPixel: 2880)
        self.swatchImage = NSImage(cgImage: ImageEncoding.downsample(source, maxPixel: 120), size: .zero)
        if let document {
            // 編集済みの項目は、元画像と前回の編集内容から再開する
            self.styledSpec = document.spec.isPlain ? Preferences.lastSpec : document.spec
            self.isStyled = !document.spec.isPlain
            self.document = document
        } else {
            let spec = Preferences.lastSpec
            self.styledSpec = spec
            self.isStyled = true
            self.document = ShotDocument(
                pixelSize: CGSize(width: source.width, height: source.height),
                pointScale: pointScale, spec: spec
            )
        }
    }

    private func applySpec() {
        document.spec = isStyled ? styledSpec : .plain
    }

    // MARK: - Annotations

    private var snapshot: Snapshot { Snapshot(annotations: document.annotations, crop: document.crop) }

    private func restore(_ snapshot: Snapshot) {
        document.annotations = snapshot.annotations
        document.crop = snapshot.crop
        selectedID = nil
    }

    func checkpoint() {
        undoStack.append(snapshot)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func add(_ annotation: Annotation) {
        redoBeforeLastAdd = redoStack
        checkpoint()
        document.annotations.append(annotation)
    }

    /// ドラッグ中の連続更新用。チェックポイントは呼び出し側で一度だけ取る。
    func update(_ id: Annotation.ID, _ change: (inout Annotation) -> Void) {
        guard let i = document.annotations.firstIndex(where: { $0.id == id }) else { return }
        change(&document.annotations[i])
    }

    /// 直前に add した注釈を、取り消し履歴ごとなかったことにする（誤クリック対策）。
    func discardLastAdded(_ id: Annotation.ID) {
        guard document.annotations.last?.id == id else { return }
        document.annotations.removeLast()
        _ = undoStack.popLast()
        // add で消えたやり直し履歴も戻す
        redoStack = redoBeforeLastAdd
    }

    func deleteSelection() {
        guard let id = selectedID else { return }
        checkpoint()
        document.annotations.removeAll { $0.id == id }
        selectedID = nil
    }

    func annotation(_ id: Annotation.ID?) -> Annotation? {
        guard let id else { return nil }
        return document.annotations.first { $0.id == id }
    }

    private func applyToSelection(_ change: (inout Annotation) -> Void) {
        guard let id = selectedID, let current = annotation(id) else { return }
        var copy = current
        change(&copy)
        guard copy != current else { return }
        checkpoint()
        update(id, change)
    }

    func setCrop(_ rect: CGRect?) {
        checkpoint()
        document.crop = rect.map { $0.integral.intersection(CGRect(origin: .zero, size: document.pixelSize)) }
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        restore(last)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        restore(next)
    }

    // MARK: - Export

    /// フル解像度で書き出す。重いのでメインスレッド外で行う。
    func renderFull() async -> CGImage? {
        let document = document, source = source
        return await Task.detached(priority: .userInitiated) {
            Renderer.render(document: document, source: source, outputScale: 1)
        }.value
    }

    func pngData() async -> Data? {
        let scale = document.pointScale
        guard let image = await renderFull() else { return nil }
        return await Task.detached(priority: .userInitiated) { ImageEncoding.pngData(image, pointScale: scale) }.value
    }

    /// ドラッグアウト用。ドロップ先が要求した時点で遅延レンダリングする。
    func dragProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        let document = document, source = source
        provider.suggestedName = Preferences.fileName(kind: "Screenshot", ext: "png")
        provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, fileOptions: [], visibility: .all) { completion in
            Task.detached(priority: .userInitiated) {
                guard let image = Renderer.render(document: document, source: source, outputScale: 1),
                      let data = ImageEncoding.pngData(image, pointScale: document.pointScale) else {
                    completion(nil, false, CocoaError(.fileWriteUnknown))
                    return
                }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("GroveCapture-\(UUID().uuidString).png")
                do {
                    try data.write(to: url)
                    completion(url, false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return nil
        }
        return provider
    }
}
