import AppKit

/// 画面上部中央に短く出す通知（OCR の結果、クリップボードのコピー完了など）。
@MainActor
public final class BannerPanel {
    public static let shared = BannerPanel()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    public func show(_ text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor
        let size = label.intrinsicContentSize
        let frameSize = CGSize(width: size.width + 40, height: 40)
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let origin = CGPoint(x: screen.visibleFrame.midX - frameSize.width / 2, y: screen.visibleFrame.maxY - frameSize.height - 16)

        let panel = self.panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return p
        }()
        self.panel = panel
        let effect = NSVisualEffectView(frame: CGRect(origin: .zero, size: frameSize))
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = frameSize.height / 2
        effect.layer?.cornerCurve = .continuous
        label.frame = CGRect(x: 20, y: (frameSize.height - size.height) / 2, width: size.width, height: size.height)
        effect.addSubview(label)
        panel.contentView = effect
        panel.setFrame(CGRect(origin: origin, size: frameSize), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }

        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.3; panel.animator().alphaValue = 0 }
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }
}
