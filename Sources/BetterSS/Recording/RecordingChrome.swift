import AppKit
import SwiftUI

/// 録画中に範囲の外周へ出す枠と、開始前のカウントダウン。
/// どちらも自アプリのウィンドウなので、録画フィルタで除外され映像には入らない。
@MainActor
final class RecordingChrome {
    private var borderPanel: NSPanel?
    private var countdownPanel: NSPanel?

    /// `rect` は AppKit グローバル座標。キャンセルされたら false。
    func countdown(over rect: CGRect, seconds: Int = 3) async -> Bool {
        let model = CountdownModel(value: seconds)
        let size = CGSize(width: 140, height: 140)
        let panel = makePanel(frame: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: CountdownView(model: model))
        panel.orderFrontRegardless()
        countdownPanel = panel

        // カウントダウン中の Esc で中止できるようにする
        let cancelled = CancelFlag()
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { cancelled.value = true }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { cancelled.value = true; return nil }
            return event
        }
        defer {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let local { NSEvent.removeMonitor(local) }
            panel.orderOut(nil)
            countdownPanel = nil
        }

        for n in stride(from: seconds, through: 1, by: -1) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { model.value = n }
            try? await Task.sleep(for: .milliseconds(800))
            if cancelled.value { return false }
        }
        return true
    }

    func showBorder(around rect: CGRect) {
        let inset: CGFloat = 4
        let panel = makePanel(frame: rect.insetBy(dx: -inset, dy: -inset))
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: RecordingBorder(inset: inset))
        panel.orderFrontRegardless()
        borderPanel = panel
    }

    func hideBorder() {
        borderPanel?.orderOut(nil)
        borderPanel = nil
    }

    private func makePanel(frame: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.animationBehavior = .none
        return panel
    }
}

private final class CancelFlag: @unchecked Sendable {
    var value = false
}

@MainActor @Observable
private final class CountdownModel {
    var value: Int
    init(value: Int) { self.value = value }
}

private struct CountdownView: View {
    let model: CountdownModel

    var body: some View {
        Text("\(model.value)")
            .font(.system(size: 64, weight: .bold, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
            .foregroundStyle(.white)
            .frame(width: 120, height: 120)
            .background(.black.opacity(0.55), in: Circle())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 録画中は常時表示されるので、アニメーションさせずに静的に描く（録画中の CPU 負荷を増やさない）。
private struct RecordingBorder: View {
    let inset: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .strokeBorder(Color.red.opacity(0.85), lineWidth: 2)
            .padding(inset - 2)
    }
}
