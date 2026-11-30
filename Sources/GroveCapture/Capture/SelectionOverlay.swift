import AppKit
import QuartzCore

/// NSScreen を含むが、生成も利用もメインスレッドに限られるため @unchecked Sendable とする。
enum SelectionResult: @unchecked Sendable {
    /// rect はそのスクリーン内のローカル座標（ポイント、左上原点）。
    case area(screen: NSScreen, rect: CGRect)
    case window(WindowCandidate)
}

enum SelectionMode {
    /// ドラッグで範囲、クリックでホバー中のウィンドウ。
    case hybrid
    /// ウィンドウのみ。
    case window
}

/// 全ディスプレイにオーバーレイを出し、範囲またはウィンドウを選ばせる。
///
/// 描画はすべて CALayer で行い GPU 合成に任せる。マウス移動ごとに CPU でビットマップを描き直さないので、
/// 5K ディスプレイでもポインタに遅れない。
@MainActor
final class SelectionSession {
    private var panels: [OverlayPanel] = []
    private var continuation: CheckedContinuation<SelectionResult?, Never>?
    let mode: SelectionMode
    let windows: [WindowCandidate]
    private var previousApp: NSRunningApplication?

    private init(mode: SelectionMode, windows: [WindowCandidate]) {
        self.mode = mode
        self.windows = windows
    }

    /// `frozen` が空なら、ライブ画面の上に半透明で重ねる（録画範囲の指定用）。
    static func run(mode: SelectionMode, frozen: [FrozenDisplay]) async -> SelectionResult? {
        let session = SelectionSession(mode: mode, windows: ScreenCapturer.visibleWindows())
        #if DEBUG
        current = session
        #endif
        return await withCheckedContinuation { continuation in
            session.continuation = continuation
            session.present(frozen: frozen)
        }
    }

    #if DEBUG
    static weak var current: SelectionSession?
    var views: [SelectionView] { panels.compactMap { $0.contentView as? SelectionView } }
    #endif

    private func present(frozen: [FrozenDisplay]) {
        previousApp = NSWorkspace.shared.frontmostApplication
        for screen in NSScreen.screens {
            let image = frozen.first { $0.screen == screen }?.image
            let panel = OverlayPanel(screen: screen)
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, image: image, session: self)
            panel.contentView = view
            panels.append(panel)
        }
        NSApp.activate()
        let mouse = NSEvent.mouseLocation
        for panel in panels {
            panel.orderFrontRegardless()
            if panel.frame.contains(mouse) { panel.makeKey() }
        }
        NSCursor.crosshair.push()
        broadcastMouse(mouse)
    }

    func finish(_ result: SelectionResult?) {
        guard let continuation else { return }
        self.continuation = nil
        NSCursor.pop()
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        // キャンセル時は元のアプリにフォーカスを返す
        if result == nil { previousApp?.activate() }
        continuation.resume(returning: result)
    }

    /// 他のスクリーンのクロスヘアやハイライトを消すために、ポインタの位置を全ビューへ配る。
    func broadcastMouse(_ location: CGPoint) {
        for panel in panels { (panel.contentView as? SelectionView)?.mouseMovedGlobally(to: location) }
    }

    /// AppKit グローバル座標の点の下にある最前面ウィンドウ。
    func window(at globalPoint: CGPoint) -> WindowCandidate? {
        windows.first { ScreenCapturer.appKitRect(fromCG: $0.frame).contains(globalPoint) }
    }
}

final class OverlayPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
}

@MainActor
final class SelectionView: NSView {
    private let screen: NSScreen
    private let image: CGImage?
    private unowned let session: SelectionSession

    private let imageLayer = CALayer()
    private let dimLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let windowLayer = CAShapeLayer()
    private let crossH = CALayer()
    private let crossV = CALayer()
    private let labelLayer = CATextLayer()
    private let labelBackground = CALayer()
    private let loupe = CALayer()
    private let loupeGrid = CAShapeLayer()

    private var dragStart: CGPoint?
    private var selection: CGRect?
    private var hoveredWindow: WindowCandidate?
    private var spaceMoveAnchor: CGPoint?
    private var isSpaceDown = false

    private static let loupePoints: CGFloat = 13 // 拡大するポイント数（奇数で中心ピクセルを作る）
    private static let loupeSize: CGFloat = 130

    init(frame: CGRect, screen: NSScreen, image: CGImage?, session: SelectionSession) {
        self.screen = screen
        self.image = image
        self.session = session
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        setupLayers()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var dimAlpha: CGFloat { image == nil ? 0.25 : 0.4 }
    private var pixelScale: CGFloat { image.map { CGFloat($0.width) / bounds.width } ?? screen.backingScaleFactor }

    private func setupLayers() {
        guard let root = layer else { return }
        let scale = screen.backingScaleFactor
        root.contentsScale = scale

        if let image {
            imageLayer.contents = image
            imageLayer.contentsGravity = .resize
            imageLayer.frame = bounds
            root.addSublayer(imageLayer)
        }

        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = NSColor.black.withAlphaComponent(dimAlpha).cgColor
        dimLayer.frame = bounds
        dimLayer.path = CGPath(rect: bounds, transform: nil)
        root.addSublayer(dimLayer)

        windowLayer.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        windowLayer.strokeColor = NSColor.controlAccentColor.cgColor
        windowLayer.lineWidth = 2
        root.addSublayer(windowLayer)

        borderLayer.fillColor = nil
        borderLayer.strokeColor = NSColor.white.cgColor
        borderLayer.lineWidth = 1
        borderLayer.shadowColor = NSColor.black.cgColor
        borderLayer.shadowOpacity = 0.5
        borderLayer.shadowRadius = 1
        borderLayer.shadowOffset = .zero
        root.addSublayer(borderLayer)

        for line in [crossH, crossV] {
            line.backgroundColor = NSColor.white.withAlphaComponent(0.55).cgColor
            line.shadowColor = NSColor.black.cgColor
            line.shadowOpacity = 0.4
            line.shadowRadius = 0.5
            line.shadowOffset = .zero
            root.addSublayer(line)
        }

        labelBackground.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        labelBackground.cornerRadius = 6
        labelBackground.cornerCurve = .continuous
        labelBackground.isHidden = true
        root.addSublayer(labelBackground)
        labelLayer.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        labelLayer.fontSize = 12
        labelLayer.foregroundColor = NSColor.white.cgColor
        labelLayer.alignmentMode = .center
        labelLayer.contentsScale = scale
        labelBackground.addSublayer(labelLayer)

        if image != nil {
            loupe.bounds = CGRect(x: 0, y: 0, width: Self.loupeSize, height: Self.loupeSize)
            loupe.cornerRadius = 14
            loupe.cornerCurve = .continuous
            loupe.masksToBounds = true
            loupe.borderWidth = 2
            loupe.borderColor = NSColor.white.cgColor
            loupe.magnificationFilter = .nearest
            loupe.contentsGravity = .resize
            loupe.backgroundColor = NSColor.black.cgColor
            loupe.isHidden = true
            loupeGrid.frame = loupe.bounds
            loupeGrid.fillColor = nil
            loupeGrid.strokeColor = NSColor.controlAccentColor.cgColor
            loupeGrid.lineWidth = 1.5
            let cell = Self.loupeSize / Self.loupePoints
            let mid = (Self.loupeSize - cell) / 2
            loupeGrid.path = CGPath(rect: CGRect(x: mid, y: mid, width: cell, height: cell), transform: nil)
            loupe.addSublayer(loupeGrid)
            root.addSublayer(loupe)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self)
        addTrackingArea(area)
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

    // MARK: - Events

    override func mouseMoved(with event: NSEvent) {
        session.broadcastMouse(NSEvent.mouseLocation)
    }

    /// 全スクリーンに配られるポインタ位置（AppKit グローバル座標）。
    func mouseMovedGlobally(to global: CGPoint) {
        let inside = screen.frame.contains(global)
        let local = CGPoint(x: global.x - screen.frame.minX, y: screen.frame.maxY - global.y)
        if inside { window?.makeKey() }
        hoveredWindow = inside && dragStart == nil ? session.window(at: global) : nil
        update(pointer: inside ? local : nil)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if session.mode == .hybrid {
            dragStart = p
            selection = nil
        }
        update(pointer: p)
    }

    override func mouseDragged(with event: NSEvent) {
        guard session.mode == .hybrid, let start = dragStart else { return }
        let p = clamp(convert(event.locationInWindow, from: nil))
        if isSpaceDown, let current = selection {
            // スペースを押している間は範囲を移動する
            let anchor = spaceMoveAnchor ?? p
            var moved = current.offsetBy(dx: p.x - anchor.x, dy: p.y - anchor.y)
            moved.origin.x = min(max(0, moved.minX), bounds.width - moved.width)
            moved.origin.y = min(max(0, moved.minY), bounds.height - moved.height)
            dragStart = CGPoint(x: start.x + (moved.minX - current.minX), y: start.y + (moved.minY - current.minY))
            selection = moved
            spaceMoveAnchor = p
        } else {
            selection = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
        }
        hoveredWindow = nil
        update(pointer: p)
    }

    override func mouseUp(with event: NSEvent) {
        if let rect = selection?.integral, rect.width >= 4, rect.height >= 4 {
            session.finish(.area(screen: screen, rect: rect))
            return
        }
        // ドラッグしなかった場合はホバー中のウィンドウを選ぶ
        dragStart = nil
        selection = nil
        let global = NSEvent.mouseLocation
        if let window = session.window(at: global) {
            session.finish(.window(window))
        } else {
            update(pointer: convert(event.locationInWindow, from: nil))
        }
    }

    override func rightMouseDown(with event: NSEvent) { session.finish(nil) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: session.finish(nil) // Esc
        case 49: // Space
            if !isSpaceDown { isSpaceDown = true; spaceMoveAnchor = nil }
        case 36, 76: // Return: 選択中の範囲で確定
            if let rect = selection?.integral, rect.width >= 4 { session.finish(.area(screen: screen, rect: rect)) }
        default: super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { isSpaceDown = false; spaceMoveAnchor = nil }
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height))
    }

    // MARK: - Rendering

    private func update(pointer: CGPoint?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let highlight: CGRect? = hoveredWindow.map { candidate in
            let global = ScreenCapturer.appKitRect(fromCG: candidate.frame)
            return CGRect(x: global.minX - screen.frame.minX, y: screen.frame.maxY - global.maxY, width: global.width, height: global.height)
                .intersection(bounds)
        }

        // 暗幕は選択範囲（なければハイライト中のウィンドウ）だけを抜く
        let hole = selection ?? highlight
        let path = CGMutablePath()
        path.addRect(bounds)
        if let hole, !hole.isEmpty { path.addRect(hole) }
        dimLayer.path = path

        if let selection {
            borderLayer.path = CGPath(rect: selection.insetBy(dx: -0.5, dy: -0.5), transform: nil)
            windowLayer.path = nil
        } else {
            borderLayer.path = nil
            windowLayer.path = highlight.map { CGPath(rect: $0.insetBy(dx: 1, dy: 1), transform: nil) }
        }

        // 十字線はドラッグ前のみ
        let showCross = pointer != nil && selection == nil && hoveredWindow == nil && session.mode == .hybrid
        crossH.isHidden = !showCross
        crossV.isHidden = !showCross
        if let p = pointer, showCross {
            crossH.frame = CGRect(x: 0, y: p.y.rounded() - 0.5, width: bounds.width, height: 1)
            crossV.frame = CGRect(x: p.x.rounded() - 0.5, y: 0, width: 1, height: bounds.height)
        }

        updateLabel(pointer: pointer, highlight: highlight)
        updateLoupe(pointer: pointer)
    }

    private func updateLabel(pointer: CGPoint?, highlight: CGRect?) {
        let text: String
        let anchor: CGPoint
        if let selection {
            text = "\(Int(selection.width * pixelScale)) × \(Int(selection.height * pixelScale))"
            anchor = CGPoint(x: selection.maxX, y: selection.maxY + 8)
        } else if let hoveredWindow, let highlight {
            text = hoveredWindow.title.isEmpty ? "\(Int(highlight.width)) × \(Int(highlight.height))" : hoveredWindow.title
            anchor = CGPoint(x: highlight.midX, y: highlight.minY + 12)
        } else if let pointer {
            text = "\(Int(pointer.x * pixelScale)), \(Int(pointer.y * pixelScale))"
            anchor = CGPoint(x: pointer.x + 16, y: pointer.y + 18)
        } else {
            labelBackground.isHidden = true
            return
        }
        labelBackground.isHidden = false
        labelLayer.string = text
        let attributed = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
        let size = attributed.size()
        let w = min(ceil(size.width) + 16, 360), h: CGFloat = 22
        var x = selection != nil ? anchor.x - w : (hoveredWindow != nil ? anchor.x - w / 2 : anchor.x)
        var y = anchor.y
        x = min(max(4, x), bounds.width - w - 4)
        if y + h > bounds.height - 4 { y = (selection?.maxY ?? anchor.y) - h - 8 }
        labelBackground.frame = CGRect(x: x, y: max(4, y), width: w, height: h)
        labelLayer.frame = CGRect(x: 0, y: (h - ceil(size.height)) / 2, width: w, height: ceil(size.height))
    }

    private func updateLoupe(pointer: CGPoint?) {
        guard let image, let p = pointer, hoveredWindow == nil || selection != nil else {
            loupe.isHidden = true
            return
        }
        // 拡大元はゼロコピーの cropping。CALayer の nearest 拡大でピクセルをそのまま見せる。
        let scale = pixelScale
        let side = Self.loupePoints * scale
        let px = (p.x * scale).rounded(.down), py = (p.y * scale).rounded(.down)
        let crop = CGRect(x: px - (side - scale) / 2, y: py - (side - scale) / 2, width: side, height: side).integral
        loupe.contents = image.cropping(to: crop)
        loupe.isHidden = false
        var origin = CGPoint(x: p.x + 24, y: p.y + 40)
        if origin.x + Self.loupeSize > bounds.width { origin.x = p.x - 24 - Self.loupeSize }
        if origin.y + Self.loupeSize > bounds.height { origin.y = p.y - 24 - Self.loupeSize }
        loupe.frame = CGRect(origin: origin, size: CGSize(width: Self.loupeSize, height: Self.loupeSize))
    }
}
