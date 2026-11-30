import CoreGraphics
import CoreText
import Foundation

/// 注釈の当たり判定と外接矩形。座標は元画像ピクセル。
public enum AnnotationGeometry {
    public static func fontSize(for a: Annotation, pointScale: Double) -> Double {
        max(12, a.lineWidth * 5) * pointScale
    }

    public static func stepRadius(for a: Annotation, pointScale: Double) -> Double {
        (a.lineWidth * 2 + 8) * pointScale
    }

    public static func bounds(of a: Annotation, pointScale ps: Double) -> CGRect {
        let pad = a.lineWidth * ps
        switch a.kind {
        case .text:
            guard let origin = a.points.first else { return .null }
            let size = fontSize(for: a, pointScale: ps)
            let lines = Renderer.lines(for: a.text.isEmpty ? " " : a.text, fontSize: size, color: a.color)
            let width = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
            let height = Double(lines.count) * size * 1.25
            return CGRect(x: origin.x, y: origin.y, width: width, height: height).insetBy(dx: -size * 0.1, dy: -size * 0.1)
        case .step:
            guard let c = a.points.first else { return .null }
            let r = stepRadius(for: a, pointScale: ps)
            return CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        case .highlight:
            return pointsBounds(a.points).insetBy(dx: -pad * 2, dy: -pad * 2)
        default:
            return pointsBounds(a.points).insetBy(dx: -pad, dy: -pad)
        }
    }

    /// `tolerance` は元画像ピクセル単位。
    public static func hitTest(_ a: Annotation, at p: CGPoint, pointScale ps: Double, tolerance: Double) -> Bool {
        let stroke = a.lineWidth * ps / 2 + tolerance
        switch a.kind {
        case .arrow, .line:
            guard a.points.count >= 2 else { return false }
            return distance(from: p, toSegment: a.points[0], a.points[a.points.count - 1]) <= stroke
        case .highlight:
            let width = a.lineWidth * ps * 2 + tolerance
            if a.points.count == 1 { return hypot(p.x - a.points[0].x, p.y - a.points[0].y) <= width }
            return zip(a.points, a.points.dropFirst()).contains { distance(from: p, toSegment: $0, $1) <= width }
        case .rectangle:
            let r = a.rect
            return r.insetBy(dx: -stroke, dy: -stroke).contains(p) && !r.insetBy(dx: stroke, dy: stroke).contains(p)
        case .ellipse:
            let r = a.rect
            guard r.width > 0, r.height > 0 else { return false }
            // 楕円の正規化半径で輪郭からの距離を近似する
            let nx = (p.x - r.midX) / (r.width / 2), ny = (p.y - r.midY) / (r.height / 2)
            let d = sqrt(nx * nx + ny * ny)
            let band = stroke / (min(r.width, r.height) / 2)
            return abs(d - 1) <= band
        case .pixelate, .text, .step:
            return bounds(of: a, pointScale: ps).insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        }
    }

    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    static func pointsBounds(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in points {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
