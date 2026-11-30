import CoreGraphics
import CoreImage
import CoreText
import Foundation

/// 美化・注釈の合成。プレビューと書き出しで同じコードを通すことで、見た目の一致を保証する。
///
/// - `source` は「元画像全体」を任意の解像度に縮小したものでよい（プレビューでは縮小版を渡して高速化する）。
/// - `outputScale` は出力ピクセル / 元画像ピクセル。
public enum Renderer {
    // CIContext の生成は重いので共有する。CIContext はスレッドセーフ。
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    public static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    /// 完成画像を描画する。
    public static func render(document: ShotDocument, source: CGImage, outputScale: Double = 1) -> CGImage? {
        let layout = ShotLayout(document: document)
        guard let ctx = makeContext(size: layout.canvasSize, scale: outputScale) else { return nil }
        drawBase(document: document, layout: layout, source: source, in: ctx)
        drawAnnotations(document.annotations, document: document, layout: layout, source: source, in: ctx)
        return ctx.makeImage()
    }

    /// 背景・影・ウィンドウ・画像だけを描画する（注釈なし）。エディタはこれをキャッシュし、注釈だけを毎回描く。
    public static func renderBase(document: ShotDocument, source: CGImage, outputScale: Double) -> CGImage? {
        let layout = ShotLayout(document: document)
        guard let ctx = makeContext(size: layout.canvasSize, scale: outputScale) else { return nil }
        drawBase(document: document, layout: layout, source: source, in: ctx)
        return ctx.makeImage()
    }

    /// 左上原点・元画像ピクセル単位で描けるコンテキストを作る。
    static func makeContext(size: CGSize, scale: Double) -> CGContext? {
        let w = max(1, Int((size.width * scale).rounded()))
        let h = max(1, Int((size.height * scale).rounded()))
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        ctx.interpolationQuality = .high
        return ctx
    }

    // MARK: - Base

    /// `ctx` は左上原点・元画像ピクセル単位に設定済みであること。
    public static func drawBase(document: ShotDocument, layout: ShotLayout, source: CGImage, in ctx: CGContext) {
        let spec = document.spec
        let canvas = CGRect(origin: .zero, size: layout.canvasSize)
        let content = croppedSource(source, document: document)

        // 背景
        switch spec.background {
        case .transparent:
            break
        case .solid(let color):
            ctx.setFillColor(color.cgColor)
            ctx.fill(canvas)
        case .gradient(let gradient):
            drawGradient(gradient, in: canvas, ctx: ctx)
        case .blurredImage:
            if let blurred = blurredBackground(from: content) {
                drawImage(blurred, in: aspectFill(CGSize(width: blurred.width, height: blurred.height), into: canvas), ctx: ctx)
                ctx.setFillColor(RGBA(0, 0, 0, 0.08).cgColor)
                ctx.fill(canvas)
            }
        }

        let windowPath = CGPath(
            roundedRect: layout.windowRect,
            cornerWidth: layout.cornerRadius, cornerHeight: layout.cornerRadius, transform: nil
        )

        ctx.saveGState()
        if spec.shadow > 0 {
            let ps = document.pointScale
            let strength = min(1, max(0, spec.shadow))
            // 左上原点に反転しているので、下方向の影は +y。CG の shadow offset は変換の影響を受けない（デバイス空間）ため符号に注意。
            let deviceScale = ctx.ctm.a
            ctx.setShadow(
                offset: CGSize(width: 0, height: -14 * ps * strength * deviceScale),
                blur: 44 * ps * strength * deviceScale,
                color: RGBA(0, 0, 0, 0.22 + 0.33 * strength).cgColor
            )
        }
        // 影は透明レイヤー全体（=アルファを持つ画像の形）に対して落とす
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.addPath(windowPath)
        ctx.clip()
        if spec.windowChrome {
            drawTitleBar(layout: layout, pointScale: document.pointScale, ctx: ctx)
        }
        if let content {
            drawImage(content, in: layout.imageRect, ctx: ctx)
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// トリミング領域だけを source から切り出す。source は元画像の縮小版でもよい。
    static func croppedSource(_ source: CGImage, document: ShotDocument) -> CGImage? {
        let visible = document.visibleRect
        let full = CGRect(origin: .zero, size: document.pixelSize)
        if visible == full { return source }
        let ratio = Double(source.width) / document.pixelSize.width
        let rect = CGRect(
            x: visible.minX * ratio, y: visible.minY * ratio,
            width: visible.width * ratio, height: visible.height * ratio
        ).integral
        return source.cropping(to: rect)
    }

    static func drawTitleBar(layout: ShotLayout, pointScale ps: Double, ctx: CGContext) {
        let bar = CGRect(x: layout.windowRect.minX, y: layout.windowRect.minY, width: layout.windowRect.width, height: layout.titleBarHeight)
        ctx.setFillColor(RGBA(hex: 0xECECEC).cgColor)
        ctx.fill(bar)
        ctx.setFillColor(RGBA(hex: 0xD8D8D8).cgColor)
        ctx.fill(CGRect(x: bar.minX, y: bar.maxY - ps * 0.5, width: bar.width, height: ps * 0.5))
        let colors: [UInt32] = [0xFF5F57, 0xFEBC2E, 0x28C840]
        let r = 6 * ps
        for (i, hex) in colors.enumerated() {
            let cx = bar.minX + 14 * ps + Double(i) * 20 * ps
            ctx.setFillColor(RGBA(hex: hex).cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - r, y: bar.midY - r, width: r * 2, height: r * 2))
        }
    }

    static func drawGradient(_ gradient: BackgroundGradient, in rect: CGRect, ctx: CGContext) {
        guard let cg = CGGradient(
            colorsSpace: colorSpace,
            colors: [gradient.from.cgColor, gradient.to.cgColor] as CFArray,
            locations: [0, 1]
        ) else { return }
        let rad = gradient.angle * .pi / 180
        let dx = cos(rad), dy = sin(rad)
        // 矩形の対角まで届くよう、角度方向の射影長の半分を使う
        let half = (abs(dx) * rect.width + abs(dy) * rect.height) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.drawLinearGradient(
            cg,
            start: CGPoint(x: c.x - dx * half, y: c.y - dy * half),
            end: CGPoint(x: c.x + dx * half, y: c.y + dy * half),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        ctx.restoreGState()
    }

    /// 解像度に依存しない見た目にするため、常に 64px 幅まで縮小してからぼかす。
    static func blurredBackground(from image: CGImage?) -> CGImage? {
        guard let image else { return nil }
        let targetW = 64
        let targetH = max(1, Int(Double(image.height) / Double(image.width) * Double(targetW)))
        guard let small = CGContext(
            data: nil, width: targetW, height: targetH, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        small.interpolationQuality = .medium
        small.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        guard let smallImage = small.makeImage() else { return nil }
        let input = CIImage(cgImage: smallImage)
        let blurred = input.clampedToExtent()
            .applyingGaussianBlur(sigma: 6)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.4])
            .cropped(to: input.extent)
        return ciContext.createCGImage(blurred, from: input.extent)
    }

    /// 左上原点のコンテキストに、画像を正立で描く。
    public static func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    static func aspectFill(_ size: CGSize, into rect: CGRect) -> CGRect {
        let scale = max(rect.width / size.width, rect.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    // MARK: - Annotations

    public static func drawAnnotations(
        _ annotations: [Annotation], document: ShotDocument, layout: ShotLayout, source: CGImage, in ctx: CGContext
    ) {
        guard !annotations.isEmpty else { return }
        ctx.saveGState()
        // トリミングで外した領域の注釈やモザイクが余白に出ないよう、画像の範囲で切る
        ctx.clip(to: layout.imageRect)
        ctx.concatenate(layout.canvasTransform(for: document))
        for annotation in annotations {
            draw(annotation, document: document, source: source, in: ctx)
        }
        ctx.restoreGState()
    }

    /// 注釈 1 つを描く。`ctx` は元画像ピクセル座標（左上原点）であること。
    public static func draw(_ a: Annotation, document: ShotDocument, source: CGImage, in ctx: CGContext) {
        let ps = document.pointScale
        let lw = a.lineWidth * ps
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.setLineWidth(lw)

        switch a.kind {
        case .arrow:
            guard a.points.count >= 2 else { return }
            drawArrow(from: a.points[0], to: a.points[a.points.count - 1], width: lw, pointScale: ps, ctx: ctx)
        case .line:
            guard a.points.count >= 2 else { return }
            ctx.move(to: a.points[0])
            ctx.addLine(to: a.points[a.points.count - 1])
            ctx.strokePath()
        case .rectangle:
            let r = a.rect
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: min(lw, r.width / 2), cornerHeight: min(lw, r.height / 2), transform: nil))
            ctx.strokePath()
        case .ellipse:
            ctx.strokeEllipse(in: a.rect)
        case .highlight:
            guard let first = a.points.first else { return }
            ctx.setBlendMode(.multiply)
            ctx.setLineWidth(lw * 4)
            ctx.setStrokeColor(a.color.withAlpha(0.55).cgColor)
            ctx.move(to: first)
            for p in a.points.dropFirst() { ctx.addLine(to: p) }
            if a.points.count == 1 { ctx.addLine(to: first) }
            ctx.strokePath()
        case .pixelate:
            drawPixelate(rect: a.rect, document: document, source: source, ctx: ctx)
        case .text:
            guard let origin = a.points.first else { return }
            drawText(a.text, at: origin, fontSize: AnnotationGeometry.fontSize(for: a, pointScale: ps), color: a.color, ctx: ctx)
        case .step:
            guard let center = a.points.first else { return }
            let radius = AnnotationGeometry.stepRadius(for: a, pointScale: ps)
            let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            ctx.setShadow(offset: CGSize(width: 0, height: -1 * ps * ctx.ctm.a), blur: 4 * ps * ctx.ctm.a, color: RGBA(0, 0, 0, 0.3).cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(RGBA.white.cgColor)
            ctx.setLineWidth(2 * ps)
            ctx.strokeEllipse(in: circle.insetBy(dx: ps, dy: ps))
            drawCenteredText("\(a.number)", center: center, fontSize: radius * 1.1, color: .white, ctx: ctx)
        }
    }

    static func drawArrow(from start: CGPoint, to end: CGPoint, width: Double, pointScale: Double, ctx: CGContext) {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return }
        let ux = dx / length, uy = dy / length
        let headLength = min(length, width * 3.2 + 8 * pointScale)
        let headHalfWidth = headLength * 0.62
        let base = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)
        // 軸は矢じりの中ほどまで引き、継ぎ目を隠す
        ctx.move(to: start)
        ctx.addLine(to: CGPoint(x: base.x + ux * headLength * 0.3, y: base.y + uy * headLength * 0.3))
        ctx.strokePath()
        ctx.move(to: end)
        ctx.addLine(to: CGPoint(x: base.x - uy * headHalfWidth, y: base.y + ux * headHalfWidth))
        ctx.addLine(to: CGPoint(x: base.x + ux * headLength * 0.18, y: base.y + uy * headLength * 0.18))
        ctx.addLine(to: CGPoint(x: base.x + uy * headHalfWidth, y: base.y - ux * headHalfWidth))
        ctx.closePath()
        ctx.setLineWidth(width * 0.5)
        ctx.drawPath(using: .fillStroke)
    }

    /// 縮小（平均化）→ 最近傍拡大でモザイクを作る。CIFilter を使わず解像度に依存しない。
    static func drawPixelate(rect: CGRect, document: ShotDocument, source: CGImage, ctx: CGContext) {
        let r = rect.intersection(CGRect(origin: .zero, size: document.pixelSize))
        guard r.width >= 1, r.height >= 1 else { return }
        let ratio = Double(source.width) / document.pixelSize.width
        let srcRect = CGRect(x: r.minX * ratio, y: r.minY * ratio, width: r.width * ratio, height: r.height * ratio).integral
        guard let region = source.cropping(to: srcRect) else { return }
        let block = 10 * document.pointScale
        let cols = max(1, Int((r.width / block).rounded(.up)))
        let rows = max(1, Int((r.height / block).rounded(.up)))
        guard let small = CGContext(
            data: nil, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        small.interpolationQuality = .medium
        small.draw(region, in: CGRect(x: 0, y: 0, width: cols, height: rows))
        guard let mosaic = small.makeImage() else { return }
        ctx.interpolationQuality = .none
        drawImage(mosaic, in: r, ctx: ctx)
    }

    static func font(size: Double, weight: Double = 0.4) -> CTFont {
        let traits: [CFString: Any] = [kCTFontWeightTrait: weight]
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontFamilyNameAttribute: "SF Pro Rounded" as CFString,
            kCTFontTraitsAttribute: traits,
        ] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        // SF Pro Rounded が無い環境ではシステムフォントに落とす
        if (CTFontCopyFamilyName(font) as String) != "SF Pro Rounded" {
            return CTFontCreateUIFontForLanguage(.system, size, nil) ?? font
        }
        return font
    }

    static func lines(for text: String, fontSize: Double, color: RGBA, strokeColor: RGBA? = nil) -> [CTLine] {
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size: fontSize),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
        if let strokeColor {
            // 正の値は「縁取りのみ」。単位はフォントサイズに対する %。
            attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = 28.0
            attributes[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = strokeColor.cgColor
        }
        return text.components(separatedBy: "\n").map {
            CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: attributes))
        }
    }

    /// 左上 `origin` からテキストを描く（複数行対応）。縁取りを先に描き、背景を問わず読めるようにする。
    static func drawText(_ text: String, at origin: CGPoint, fontSize: Double, color: RGBA, ctx: CGContext) {
        let lineHeight = fontSize * 1.25
        let outline = color.luminance > 0.6 ? RGBA(0, 0, 0, 0.55) : RGBA(1, 1, 1, 0.9)
        let strokes = lines(for: text, fontSize: fontSize, color: color, strokeColor: outline)
        let fills = lines(for: text, fontSize: fontSize, color: color)
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.setLineJoin(.round)
        for (i, (stroke, fill)) in zip(strokes, fills).enumerated() {
            var ascent: CGFloat = 0
            _ = CTLineGetTypographicBounds(fill, &ascent, nil, nil)
            let position = CGPoint(x: origin.x, y: origin.y + ascent + Double(i) * lineHeight)
            ctx.textPosition = position
            CTLineDraw(stroke, ctx)
            ctx.textPosition = position
            CTLineDraw(fill, ctx)
        }
        ctx.restoreGState()
    }

    static func drawCenteredText(_ text: String, center: CGPoint, fontSize: Double, color: RGBA, ctx: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size: fontSize, weight: 0.6),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: center.x - bounds.midX, y: center.y + bounds.midY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}

extension RGBA {
    var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
}
