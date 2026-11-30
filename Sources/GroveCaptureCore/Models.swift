import CoreGraphics
import Foundation

/// sRGB の RGBA 色。Codable で保存でき、CGColor に変換できる。
public struct RGBA: Codable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            Double((hex >> 16) & 0xFF) / 255,
            Double((hex >> 8) & 0xFF) / 255,
            Double(hex & 0xFF) / 255,
            alpha
        )
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public func withAlpha(_ alpha: Double) -> RGBA { RGBA(r, g, b, alpha) }

    public static let white = RGBA(1, 1, 1)
    public static let black = RGBA(0, 0, 0)
    public static let clear = RGBA(0, 0, 0, 0)
}

public struct BackgroundGradient: Codable, Hashable, Sendable {
    public var from: RGBA
    public var to: RGBA
    /// 度。0 で左→右、90 で上→下。
    public var angle: Double

    public init(_ from: RGBA, _ to: RGBA, angle: Double = 135) {
        self.from = from; self.to = to; self.angle = angle
    }

    public static let presets: [BackgroundGradient] = [
        BackgroundGradient(RGBA(hex: 0xFF9A8B), RGBA(hex: 0xFF6A88)),
        BackgroundGradient(RGBA(hex: 0x8EC5FC), RGBA(hex: 0xE0C3FC)),
        BackgroundGradient(RGBA(hex: 0x4158D0), RGBA(hex: 0xC850C0)),
        BackgroundGradient(RGBA(hex: 0x0BA360), RGBA(hex: 0x3CBA92)),
        BackgroundGradient(RGBA(hex: 0xF6D365), RGBA(hex: 0xFDA085)),
        BackgroundGradient(RGBA(hex: 0x30CFD0), RGBA(hex: 0x330867)),
        BackgroundGradient(RGBA(hex: 0x232526), RGBA(hex: 0x414345)),
        BackgroundGradient(RGBA(hex: 0xE0EAFC), RGBA(hex: 0xCFDEF3)),
    ]
}

public enum Background: Codable, Hashable, Sendable {
    case transparent
    case solid(RGBA)
    case gradient(BackgroundGradient)
    /// スクリーンショット自身を拡大・ぼかしした背景。
    case blurredImage
}

public enum AspectRatio: Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case auto
    case wide16x9
    case standard4x3
    case square
    case portrait4x5
    case portrait9x16

    public var id: Self { self }

    /// 幅 / 高さ。auto は nil。
    public var value: Double? {
        switch self {
        case .auto: nil
        case .wide16x9: 16.0 / 9.0
        case .standard4x3: 4.0 / 3.0
        case .square: 1
        case .portrait4x5: 4.0 / 5.0
        case .portrait9x16: 9.0 / 16.0
        }
    }

    public var label: String {
        switch self {
        case .auto: "自動"
        case .wide16x9: "16:9"
        case .standard4x3: "4:3"
        case .square: "1:1"
        case .portrait4x5: "4:5"
        case .portrait9x16: "9:16"
        }
    }
}

/// スクリーンショットの見た目を整える設定。長さはすべて「ポイント」で、
/// 描画時に `ShotDocument.pointScale`（Retina なら 2）を掛けてピクセルにする。
public struct BeautifySpec: Codable, Hashable, Sendable {
    public var background: Background
    public var padding: Double
    public var cornerRadius: Double
    /// 0...1
    public var shadow: Double
    public var aspect: AspectRatio
    public var windowChrome: Bool

    public init(
        background: Background = .gradient(BackgroundGradient.presets[1]),
        padding: Double = 48,
        cornerRadius: Double = 10,
        shadow: Double = 0.5,
        aspect: AspectRatio = .auto,
        windowChrome: Bool = false
    ) {
        self.background = background
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.shadow = shadow
        self.aspect = aspect
        self.windowChrome = windowChrome
    }

    /// 背景なし・加工なし（元画像そのまま）。
    public static let plain = BeautifySpec(
        background: .transparent, padding: 0, cornerRadius: 0, shadow: 0, aspect: .auto, windowChrome: false
    )

    public var isPlain: Bool {
        background == .transparent && padding == 0 && cornerRadius == 0 && shadow == 0 && aspect == .auto && !windowChrome
    }
}

public enum AnnotationKind: String, Codable, Hashable, Sendable, CaseIterable {
    case arrow, line, rectangle, ellipse, text, highlight, pixelate, step
}

/// 注釈。座標はすべて「トリミング前の元画像のピクセル座標」（左上原点）。
public struct Annotation: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: AnnotationKind
    /// arrow/line: [始点, 終点]、rectangle/ellipse/pixelate: [角, 対角]、
    /// text/step: [位置]、highlight: 自由曲線の点列。
    public var points: [CGPoint]
    public var color: RGBA
    /// ポイント単位の線幅（step はバッジ半径、text は文字サイズの基準に使う）。
    public var lineWidth: Double
    public var text: String
    public var number: Int

    public init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        points: [CGPoint],
        color: RGBA,
        lineWidth: Double,
        text: String = "",
        number: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
        self.text = text
        self.number = number
    }

    /// 2 点から作る正規化矩形。
    public var rect: CGRect {
        guard let first = points.first else { return .null }
        let last = points.last ?? first
        return CGRect(
            x: min(first.x, last.x), y: min(first.y, last.y),
            width: abs(last.x - first.x), height: abs(last.y - first.y)
        )
    }

    public func translated(by d: CGVector) -> Annotation {
        var copy = self
        copy.points = points.map { CGPoint(x: $0.x + d.dx, y: $0.y + d.dy) }
        return copy
    }
}

/// 編集対象のドキュメント。元画像は別に持ち、ここには純粋な値だけを置く。
public struct ShotDocument: Codable, Hashable, Sendable {
    /// 元画像のピクセルサイズ。
    public var pixelSize: CGSize
    /// 1 ポイントあたりのピクセル数（Retina で 2）。
    public var pointScale: Double
    /// 元画像ピクセル座標でのトリミング矩形。nil なら全体。
    public var crop: CGRect?
    public var spec: BeautifySpec
    public var annotations: [Annotation]

    public init(
        pixelSize: CGSize,
        pointScale: Double,
        crop: CGRect? = nil,
        spec: BeautifySpec = .plain,
        annotations: [Annotation] = []
    ) {
        self.pixelSize = pixelSize
        self.pointScale = pointScale
        self.crop = crop
        self.spec = spec
        self.annotations = annotations
    }

    /// 表示に使う元画像の領域（ピクセル）。
    public var visibleRect: CGRect {
        let full = CGRect(origin: .zero, size: pixelSize)
        guard let crop else { return full }
        let clipped = crop.integral.intersection(full)
        return clipped.isEmpty ? full : clipped
    }

    public var nextStepNumber: Int {
        (annotations.filter { $0.kind == .step }.map(\.number).max() ?? 0) + 1
    }
}
