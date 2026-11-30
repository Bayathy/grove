import CoreGraphics

/// 美化後キャンバスの配置。単位は元画像ピクセル（出力倍率を掛ける前）。
public struct ShotLayout: Hashable, Sendable {
    public var canvasSize: CGSize
    /// ウィンドウ枠（タイトルバー含む）の矩形。
    public var windowRect: CGRect
    /// スクリーンショット本体が置かれる矩形。
    public var imageRect: CGRect
    public var titleBarHeight: Double
    public var cornerRadius: Double

    public static let titleBarPoints: Double = 28

    public init(document: ShotDocument) {
        let spec = document.spec
        let ps = document.pointScale
        let image = document.visibleRect.size
        let titleBar = spec.windowChrome ? Self.titleBarPoints * ps : 0
        let pad = max(0, spec.padding) * ps

        let window = CGSize(width: image.width, height: image.height + titleBar)
        var canvas = CGSize(width: window.width + pad * 2, height: window.height + pad * 2)

        if let ratio = spec.aspect.value {
            if canvas.width / canvas.height < ratio {
                canvas.width = canvas.height * ratio
            } else {
                canvas.height = canvas.width / ratio
            }
        }
        canvas = CGSize(width: canvas.width.rounded(.up), height: canvas.height.rounded(.up))

        let origin = CGPoint(
            x: ((canvas.width - window.width) / 2).rounded(),
            y: ((canvas.height - window.height) / 2).rounded()
        )
        windowRect = CGRect(origin: origin, size: window)
        imageRect = CGRect(x: origin.x, y: origin.y + titleBar, width: image.width, height: image.height)
        canvasSize = canvas
        titleBarHeight = titleBar
        // 角丸がウィンドウより大きくならないようにする
        cornerRadius = min(max(0, spec.cornerRadius) * ps, min(window.width, window.height) / 2)
    }

    /// 元画像ピクセル座標 → キャンバス座標の変換。
    public func canvasTransform(for document: ShotDocument) -> CGAffineTransform {
        let visible = document.visibleRect
        return CGAffineTransform(translationX: imageRect.minX - visible.minX, y: imageRect.minY - visible.minY)
    }
}
