// Grove アイコン（C · Overlap）を CoreGraphics で描き、PNG と .icns を書き出す。
// 使い方: swift design/icon/render.swift <出力ディレクトリ>
// 出力の grove-capture.iconset を iconutil -c icns で固めたものが Resources/AppIcon.icns
//
// ルール
// - 1024 の画面に macOS の標準テンプレート（824 角の白いプレート、角丸 185、影）を敷く
// - 図形は円・角丸四角・丸い線端の線だけ。重なりは乗算で色を混ぜる
// - 色は 5 色＋ Bark（墨）。どの製品にも Moss の図形を 1 つ入れて、家族であることを示す
// - 図形の座標はプレート内側を 4〜96 とする 100 単位のグリッドで書く
import AppKit

enum Palette {
    static let moss = NSColor(srgbRed: 0x4E / 255, green: 0x9F / 255, blue: 0x63 / 255, alpha: 1)
    static let sage = NSColor(srgbRed: 0xA3 / 255, green: 0xCF / 255, blue: 0x7E / 255, alpha: 1)
    static let sky = NSColor(srgbRed: 0x6A / 255, green: 0xA6 / 255, blue: 0xD8 / 255, alpha: 1)
    static let amber = NSColor(srgbRed: 0xF0 / 255, green: 0xB0 / 255, blue: 0x4F / 255, alpha: 1)
    static let coral = NSColor(srgbRed: 0xE7 / 255, green: 0x83 / 255, blue: 0x6A / 255, alpha: 1)
    static let bark = NSColor(srgbRed: 0x3A / 255, green: 0x31 / 255, blue: 0x29 / 255, alpha: 1)
}

/// 100 単位のグリッド上で描くための小さな筆。
struct Pen {
    let ctx: CGContext
    let scale: CGFloat // グリッド 1 単位あたりのピクセル

    func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ color: NSColor, alpha: CGFloat = 1, multiply: Bool = true) {
        fill(CGPath(ellipseIn: rect(cx - r, cy - r, 2 * r, 2 * r), transform: nil), color, alpha, multiply)
    }

    func roundRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, r: CGFloat, _ color: NSColor, alpha: CGFloat = 1, multiply: Bool = true) {
        fill(CGPath(roundedRect: rect(x, y, w, h), cornerWidth: r * scale, cornerHeight: r * scale, transform: nil), color, alpha, multiply)
    }

    /// 丸い線端の直線。
    func line(_ start: (CGFloat, CGFloat), _ end: (CGFloat, CGFloat), width: CGFloat, _ color: NSColor, alpha: CGFloat = 1, multiply: Bool = true) {
        let path = CGMutablePath()
        path.move(to: pt(start.0, start.1))
        path.addLine(to: pt(end.0, end.1))
        ctx.saveGState()
        if multiply { ctx.setBlendMode(.multiply) }
        ctx.addPath(path)
        ctx.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
        ctx.setLineWidth(width * scale)
        ctx.setLineCap(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// 角を丸めた L 字の線。start → before まで直線、corner を制御点に after まで曲げ、end まで直線。
    func bracket(_ start: (CGFloat, CGFloat), _ before: (CGFloat, CGFloat), corner: (CGFloat, CGFloat),
                 _ after: (CGFloat, CGFloat), _ end: (CGFloat, CGFloat), width: CGFloat, _ color: NSColor) {
        let path = CGMutablePath()
        path.move(to: pt(start.0, start.1))
        path.addLine(to: pt(before.0, before.1))
        path.addQuadCurve(to: pt(after.0, after.1), control: pt(corner.0, corner.1))
        path.addLine(to: pt(end.0, end.1))
        ctx.saveGState()
        ctx.setBlendMode(.multiply)
        ctx.addPath(path)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width * scale)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func fill(_ path: CGPath, _ color: NSColor, _ alpha: CGFloat, _ multiply: Bool) {
        ctx.saveGState()
        if multiply { ctx.setBlendMode(.multiply) }
        ctx.addPath(path)
        ctx.setFillColor(color.withAlphaComponent(alpha).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
    private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x * scale, y: y * scale, width: w * scale, height: h * scale)
    }
}

struct Icon {
    let name: String
    let draw: (Pen) -> Void
}

let icons: [Icon] = [
    // 本体: 三つの樹冠が重なる木立と地面
    Icon(name: "grove") { p in
        p.circle(35, 51, 17, Palette.sage, alpha: 0.85)
        p.circle(65, 51, 17, Palette.sky, alpha: 0.75)
        p.circle(50, 39, 19, Palette.moss, alpha: 0.75)
        p.roundRect(27, 71, 46, 6, r: 3, Palette.bark, multiply: false)
    },
    // Capture: Moss の撮影枠の角と、重なるレンズ
    Icon(name: "grove-capture") { p in
        let w: CGFloat = 7
        p.bracket((24, 40), (24, 31), corner: (24, 24), (31, 24), (40, 24), width: w, Palette.moss)
        p.bracket((60, 24), (69, 24), corner: (76, 24), (76, 31), (76, 40), width: w, Palette.moss)
        p.bracket((76, 60), (76, 69), corner: (76, 76), (69, 76), (60, 76), width: w, Palette.moss)
        p.bracket((40, 76), (31, 76), corner: (24, 76), (24, 69), (24, 60), width: w, Palette.moss)
        p.circle(50, 50, 13, Palette.sky, alpha: 0.85)
        p.circle(58, 43, 7, Palette.amber, alpha: 0.8)
    },
    // Clip: 重なる 2 枚のカードと、留め具の Moss
    Icon(name: "grove-clip") { p in
        p.roundRect(26, 32, 38, 46, r: 11, Palette.amber, alpha: 0.85)
        p.roundRect(38, 22, 38, 46, r: 11, Palette.coral, alpha: 0.7)
        p.circle(57, 22, 6.5, Palette.moss, alpha: 0.8)
    },
    // Note: Sage のページに Bark の 2 本の行線と、留め点の Moss
    Icon(name: "grove-note") { p in
        p.roundRect(25, 20, 50, 60, r: 12, Palette.sage, alpha: 0.85)
        p.line((36, 44), (64, 44), width: 6, Palette.bark, alpha: 0.85)
        p.line((36, 58), (55, 58), width: 6, Palette.bark, alpha: 0.85)
        p.circle(69, 25, 9, Palette.moss, alpha: 0.85)
    },
    // Switch: 斜めに重なる Sky と Amber の 2 枚のカードと、選択を示す Moss の円
    Icon(name: "grove-switch") { p in
        p.roundRect(20, 24, 48, 36, r: 10, Palette.sky, alpha: 0.85)
        p.roundRect(32, 40, 48, 36, r: 10, Palette.amber, alpha: 0.8)
        p.circle(70, 30, 8, Palette.moss, alpha: 0.85)
    },
]

/// macOS の標準テンプレートに沿って 1 枚描く。size はピクセル。
func render(_ icon: Icon, size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    let gctx = NSGraphicsContext(bitmapImageRep: rep)!
    let ctx = gctx.cgContext
    let s = CGFloat(size) / 1024

    // 上下を反転して、グリッドを上から下へ書けるようにする
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: 1, y: -1)

    let plate = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let platePath = CGPath(roundedRect: plate, cornerWidth: 185 * s, cornerHeight: 185 * s, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10 * s), blur: 20 * s, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    ctx.addPath(platePath)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(platePath)
    ctx.clip()
    // グリッドの 4〜96 をプレートに合わせる
    let unit = 824 * s / 92
    ctx.translateBy(x: plate.minX - 4 * unit, y: plate.minY - 4 * unit)
    icon.draw(Pen(ctx: ctx, scale: unit))
    ctx.restoreGState()

    ctx.addPath(platePath)
    ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.08).cgColor)
    ctx.setLineWidth(max(1, 2 * s))
    ctx.strokePath()
    return rep
}

func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".", isDirectory: true)
let fm = FileManager.default
try fm.createDirectory(at: out, withIntermediateDirectories: true)

for icon in icons {
    try writePNG(render(icon, size: 1024), to: out.appendingPathComponent("\(icon.name).png"))

    let iconset = out.appendingPathComponent("\(icon.name).iconset", isDirectory: true)
    try? fm.removeItem(at: iconset)
    try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        try writePNG(render(icon, size: base), to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
        try writePNG(render(icon, size: base * 2), to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
    }
    print("rendered \(icon.name)")
}
