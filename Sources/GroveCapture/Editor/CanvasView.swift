import AppKit
import GroveCaptureCore
import SwiftUI

/// 編集キャンバス。背景・影・画像の「土台」はキャッシュし、注釈だけを毎回描く。
/// 注釈のドラッグ中に重い影やぼかしを再計算しないための分割。
@MainActor
final class CanvasView: NSView {
    var model: EditorModel! {
        didSet { needsDisplay = true }
    }

    private var baseCache: (key: BaseKey, image: CGImage)?
    private struct BaseKey: Equatable {
        var spec: BeautifySpec
        var crop: CGRect?
        var pixelWidth: Int
    }

    private enum Drag {
        case creating(Annotation.ID)
        case moving(Annotation.ID, last: CGPoint)
        case cropping(start: CGPoint, current: CGPoint)
    }

    private var drag: Drag?
    private var textField: NSTextField?
    private var editingTextID: Annotation.ID?
    private var editingTextOrigin: CGPoint = .zero
    private let checkerboard = NSColor(patternImage: CanvasView.makeCheckerboard())

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }

    // MARK: - Geometry

    private var layout: ShotLayout { ShotLayout(document: model.document) }

    /// キャンバス（元画像ピクセル）→ ビューの倍率。小さい画像を引き伸ばさないよう 100%（=1 ポイント）で頭打ちにする。
    private var displayScale: CGFloat {
        let size = layout.canvasSize
        let available = bounds.insetBy(dx: 32, dy: 32).size
        let fit = min(available.width / size.width, available.height / size.height)
        return max(0.01, min(fit, 1 / model.document.pointScale))
    }

    private var displayRect: CGRect {
        let size = layout.canvasSize
        let s = displayScale
        let w = size.width * s, h = size.height * s
        return CGRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
    }

    /// ビュー座標 → 元画像ピクセル座標。
    private func imagePoint(_ viewPoint: CGPoint) -> CGPoint {
        let rect = displayRect, s = displayScale
        let canvas = CGPoint(x: (viewPoint.x - rect.minX) / s, y: (viewPoint.y - rect.minY) / s)
        return canvas.applying(layout.canvasTransform(for: model.document).inverted())
    }

    private func viewPoint(_ imagePoint: CGPoint) -> CGPoint {
        let rect = displayRect, s = displayScale
        let canvas = imagePoint.applying(layout.canvasTransform(for: model.document))
        return CGPoint(x: rect.minX + canvas.x * s, y: rect.minY + canvas.y * s)
    }

    private func viewRect(_ imageRect: CGRect) -> CGRect {
        let a = viewPoint(imageRect.origin), b = viewPoint(CGPoint(x: imageRect.maxX, y: imageRect.maxY))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let model, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let document = model.document
        let layout = self.layout
        let rect = displayRect
        let backing = window?.backingScaleFactor ?? 2

        if case .transparent = document.spec.background {
            checkerboard.setFill()
            NSBezierPath(rect: rect).fill()
        }

        // 土台は表示解像度で 1 回だけ描き、設定・トリミング・サイズが変わったときだけ作り直す
        let pixelWidth = Int((rect.width * backing).rounded())
        let key = BaseKey(spec: document.spec, crop: document.crop, pixelWidth: pixelWidth)
        if baseCache?.key != key {
            let outputScale = Double(pixelWidth) / layout.canvasSize.width
            if let image = Renderer.renderBase(document: document, source: model.previewSource, outputScale: outputScale) {
                baseCache = (key, image)
            }
        }
        if let base = baseCache?.image {
            ctx.interpolationQuality = .high
            Renderer.drawImage(base, in: rect, ctx: ctx)
        }

        // 注釈は元画像ピクセル座標で描く（書き出しと同じコード）
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: displayScale, y: displayScale)
        let visible = document.annotations.filter { $0.id != editingTextID }
        Renderer.drawAnnotations(visible, document: document, layout: layout, source: model.previewSource, in: ctx)
        ctx.restoreGState()

        drawSelection(ctx: ctx)
        drawCropOverlay(ctx: ctx)
    }

    private func drawSelection(ctx: CGContext) {
        guard let annotation = model.annotation(model.selectedID) else { return }
        let r = viewRect(AnnotationGeometry.bounds(of: annotation, pointScale: model.document.pointScale)).insetBy(dx: -4, dy: -4)
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [5, 3])
        ctx.stroke(r)
        ctx.restoreGState()
    }

    private func drawCropOverlay(ctx: CGContext) {
        let image = viewRect(model.document.visibleRect)
        if case let .cropping(start, current) = drag {
            let a = viewPoint(start), b = viewPoint(current)
            let crop = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).intersection(image)
            ctx.saveGState()
            let path = CGMutablePath()
            path.addRect(image)
            path.addRect(crop)
            ctx.addPath(path)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(crop)
            // 三分割線
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.4).cgColor)
            for i in 1...2 {
                let x = crop.minX + crop.width * CGFloat(i) / 3, y = crop.minY + crop.height * CGFloat(i) / 3
                ctx.strokeLineSegments(between: [CGPoint(x: x, y: crop.minY), CGPoint(x: x, y: crop.maxY), CGPoint(x: crop.minX, y: y), CGPoint(x: crop.maxX, y: y)])
            }
            ctx.restoreGState()
        } else if model.tool == .crop {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 4])
            ctx.stroke(image.insetBy(dx: -0.5, dy: -0.5))
            ctx.restoreGState()
        }
    }

    private static func makeCheckerboard() -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor(white: 0.92, alpha: 1).setFill()
            rect.fill()
            NSColor(white: 0.8, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 8, height: 8).fill()
            NSRect(x: 8, y: 8, width: 8, height: 8).fill()
            return true
        }
    }

    // MARK: - Mouse

    override func cursorUpdate(with event: NSEvent) { updateCursor(at: convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { updateCursor(at: convert(event.locationInWindow, from: nil)) }

    private func updateCursor(at p: CGPoint) {
        switch model.tool {
        case .select:
            (annotation(at: imagePoint(p)) != nil ? NSCursor.openHand : NSCursor.arrow).set()
        case .text:
            NSCursor.iBeam.set()
        default:
            NSCursor.crosshair.set()
        }
    }

    private func annotation(at p: CGPoint) -> Annotation? {
        let tolerance = 6 / displayScale
        return model.document.annotations.last {
            AnnotationGeometry.hitTest($0, at: p, pointScale: model.document.pointScale, tolerance: tolerance)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        commitTextEditing()
        let p = imagePoint(convert(event.locationInWindow, from: nil))
        let ps = model.document.pointScale

        switch model.tool {
        case .select:
            if let hit = annotation(at: p) {
                if event.clickCount == 2, hit.kind == .text {
                    beginTextEditing(existing: hit)
                    return
                }
                model.selectedID = hit.id
                model.checkpoint()
                drag = .moving(hit.id, last: p)
                NSCursor.closedHand.set()
            } else {
                model.selectedID = nil
            }
        case .crop:
            drag = .cropping(start: p, current: p)
        case .text:
            if let hit = annotation(at: p), hit.kind == .text {
                beginTextEditing(existing: hit)
            } else {
                // クリック位置が文字の中央に来るよう、行の高さの半分だけ上にずらす
                let size = max(12, model.lineWidth * 5) * ps
                beginTextEditing(at: CGPoint(x: p.x, y: p.y - size * 0.6))
            }
        case .step:
            model.add(Annotation(kind: .step, points: [p], color: model.color, lineWidth: model.lineWidth, number: model.document.nextStepNumber))
        default:
            guard let kind = model.tool.annotationKind else { return }
            // マーカーは点列なので 1 点から始める（単クリックは mouseUp で取り除く）
            let annotation = Annotation(kind: kind, points: kind == .highlight ? [p] : [p, p], color: model.color, lineWidth: model.lineWidth)
            model.add(annotation)
            drag = .creating(annotation.id)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        var p = imagePoint(convert(event.locationInWindow, from: nil))
        switch drag {
        case .creating(let id):
            guard let current = model.annotation(id) else { return }
            if current.kind == .highlight {
                model.update(id) { $0.points.append(p) }
            } else {
                if event.modifierFlags.contains(.shift), let start = current.points.first {
                    p = constrained(from: start, to: p, kind: current.kind)
                }
                model.update(id) { $0.points[$0.points.count - 1] = p }
            }
        case .moving(let id, let last):
            model.update(id) { $0 = $0.translated(by: CGVector(dx: p.x - last.x, dy: p.y - last.y)) }
            drag = .moving(id, last: p)
        case .cropping(let start, _):
            drag = .cropping(start: start, current: p)
        case nil:
            return
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = nil; needsDisplay = true }
        switch drag {
        case .creating(let id):
            // ほぼ動かなかった図形は取り消す（誤クリック対策）
            guard let a = model.annotation(id) else { return }
            let minSize = 3 * model.document.pointScale
            let tooSmall = a.kind == .highlight ? a.points.count < 2 : max(a.rect.width, a.rect.height) < minSize
            if tooSmall {
                model.discardLastAdded(id)
            }
        case .cropping(let start, let current):
            let rect = CGRect(x: min(start.x, current.x), y: min(start.y, current.y), width: abs(current.x - start.x), height: abs(current.y - start.y))
                .intersection(model.document.visibleRect)
            if rect.width >= 8, rect.height >= 8 {
                model.setCrop(rect)
                model.tool = .select
            }
        case .moving:
            updateCursor(at: convert(event.locationInWindow, from: nil))
        case nil:
            break
        }
    }

    /// Shift 押下時: 線は 45° 刻み、矩形・楕円は正方形・正円にする。
    private func constrained(from start: CGPoint, to p: CGPoint, kind: AnnotationKind) -> CGPoint {
        let dx = p.x - start.x, dy = p.y - start.y
        switch kind {
        case .arrow, .line:
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let length = hypot(dx, dy)
            return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
        case .rectangle, .ellipse, .pixelate:
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
        default:
            return p
        }
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 51 || event.keyCode == 117 { // Delete / Forward delete
            model.deleteSelection()
            needsDisplay = true
            return
        }
        if event.keyCode == 53 { // Esc
            if drag != nil { drag = nil } else { model.selectedID = nil }
            needsDisplay = true
            return
        }
        if flags.isEmpty, let char = event.charactersIgnoringModifiers?.lowercased().first,
           let tool = EditorTool.allCases.first(where: { $0.key == char }) {
            model.tool = tool
            return
        }
        // 矢印キーで選択中の注釈を 1pt（Shift で 10pt）動かす
        if let id = model.selectedID, [123, 124, 125, 126].contains(event.keyCode) {
            let step = (flags.contains(.shift) ? 10 : 1) * model.document.pointScale
            let d: CGVector = switch event.keyCode {
            case 123: CGVector(dx: -step, dy: 0)
            case 124: CGVector(dx: step, dy: 0)
            case 125: CGVector(dx: 0, dy: step)
            default: CGVector(dx: 0, dy: -step)
            }
            if !event.isARepeat { model.checkpoint() }
            model.update(id) { $0 = $0.translated(by: d) }
            needsDisplay = true
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - Text

    private func beginTextEditing(at origin: CGPoint, existing: Annotation? = nil) {
        let field = NSTextField(string: existing?.text ?? "")
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = false
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        let color = existing?.color ?? model.color
        let annotation = existing ?? Annotation(kind: .text, points: [origin], color: color, lineWidth: model.lineWidth)
        let fontSize = AnnotationGeometry.fontSize(for: annotation, pointScale: model.document.pointScale) * displayScale
        field.font = .systemFont(ofSize: fontSize, weight: .semibold)
        field.textColor = NSColor(cgColor: color.cgColor)
        field.placeholderString = "テキスト"
        field.target = self
        field.action = #selector(textFieldCommitted)
        let p = viewPoint(origin)
        field.frame = CGRect(x: p.x - 2, y: p.y, width: max(240, bounds.width - p.x - 16), height: fontSize * 1.4)
        addSubview(field)
        window?.makeFirstResponder(field)
        textField = field
        editingTextID = existing?.id
        editingTextOrigin = origin
        needsDisplay = true
    }

    private func beginTextEditing(existing: Annotation) {
        model.selectedID = nil
        beginTextEditing(at: existing.points.first ?? .zero, existing: existing)
    }

    @objc private func textFieldCommitted() {
        commitTextEditing()
        window?.makeFirstResponder(self)
    }

    func commitTextEditing() {
        guard let field = textField else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = editingTextID {
            if text.isEmpty {
                model.selectedID = id
                model.deleteSelection()
            } else if model.annotation(id)?.text != text {
                model.checkpoint()
                model.update(id) { $0.text = text }
            }
        } else if !text.isEmpty {
            model.add(Annotation(kind: .text, points: [editingTextOrigin], color: model.color, lineWidth: model.lineWidth, text: text))
        }
        field.removeFromSuperview()
        textField = nil
        editingTextID = nil
        needsDisplay = true
    }
}

/// SwiftUI から CanvasView を使うためのラッパー。描画に関わる値を引数で受け取り、変化時に再描画させる。
struct CanvasRepresentable: NSViewRepresentable {
    let model: EditorModel
    let document: ShotDocument
    let tool: EditorTool
    let selectedID: Annotation.ID?

    final class Coordinator {
        var lastTool: EditorTool?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> CanvasView {
        let view = CanvasView()
        view.model = model
        model.commitPendingEdits = { [weak view] in view?.commitTextEditing() }
        context.coordinator.lastTool = tool
        return view
    }

    func updateNSView(_ view: CanvasView, context: Context) {
        // ツールを切り替えたときだけ入力中のテキストを確定する（選択状態の変化では閉じない）
        if context.coordinator.lastTool != tool {
            context.coordinator.lastTool = tool
            view.commitTextEditing()
        }
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
    }
}
