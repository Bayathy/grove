import AppKit
import SwiftUI

/// キャプチャ直後に画面左下へ積まれるカード群の状態。
@MainActor @Observable
final class QuickAccessModel {
    struct Entry: Identifiable, Equatable {
        let id: CaptureItem.ID
        var feedback: Feedback?
        var progress: Double?
    }

    enum Feedback: Equatable {
        case copied, saved, failed
        var symbol: String {
            switch self {
            case .copied: "doc.on.doc.fill"
            case .saved: "checkmark.circle.fill"
            case .failed: "exclamationmark.triangle.fill"
            }
        }
        var label: String {
            switch self {
            case .copied: "コピーしました"
            case .saved: "保存しました"
            case .failed: "失敗しました"
            }
        }
    }

    var entries: [Entry] = []
    var hovered: CaptureItem.ID?

    func index(_ id: CaptureItem.ID) -> Int? { entries.firstIndex { $0.id == id } }
}

@MainActor
final class QuickAccessController {
    static let cardSize = CGSize(width: 232, height: 152)
    static let spacing: CGFloat = 12
    static let maxCards = 5
    private static let lifetime: Duration = .seconds(12)

    let model = QuickAccessModel()
    private let store: CaptureStore
    private weak var app: AppModel?
    private var panel: NSPanel?
    private var timers: [CaptureItem.ID: Task<Void, Never>] = [:]

    init(store: CaptureStore, app: AppModel) {
        self.store = store
        self.app = app
    }

    func show(_ item: CaptureItem) {
        let panel = panel ?? makePanel()
        self.panel = panel
        if model.entries.count >= Self.maxCards, let oldest = model.entries.first {
            dismiss(oldest.id, immediately: true)
        }
        // 先にパネルを広げてから、カードをアニメーションで入れる
        resizePanel(count: model.entries.count + 1)
        panel.orderFrontRegardless()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
            model.entries.append(.init(id: item.id))
        }
        scheduleDismiss(item.id)
    }

    func dismiss(_ id: CaptureItem.ID, immediately: Bool = false) {
        timers[id]?.cancel()
        timers[id] = nil
        guard model.index(id) != nil else { return }
        if immediately {
            model.entries.removeAll { $0.id == id }
        } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) {
                model.entries.removeAll { $0.id == id }
            }
        }
        // 退場アニメーションが終わってからパネルを縮める（透明部分がクリックを奪わないように）
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(immediately ? 0 : 380))
            guard let self else { return }
            self.resizePanel(count: self.model.entries.count)
            if self.model.entries.isEmpty { self.panel?.orderOut(nil) }
        }
    }

    /// 操作の結果を短く見せてから閉じる。
    func flash(_ id: CaptureItem.ID, _ feedback: QuickAccessModel.Feedback, thenDismiss: Bool = true) {
        guard let i = model.index(id) else { return }
        withAnimation(.easeOut(duration: 0.15)) { model.entries[i].feedback = feedback }
        timers[id]?.cancel()
        timers[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self else { return }
            // ホバー中は消さず、通常の自動消去（ホバー中は止まる）に任せる
            if thenDismiss, self.model.hovered != id {
                self.dismiss(id)
            } else if let i = self.model.index(id) {
                withAnimation { self.model.entries[i].feedback = nil }
                self.scheduleDismiss(id)
            }
        }
    }

    func setProgress(_ id: CaptureItem.ID, _ value: Double?) {
        guard let i = model.index(id) else { return }
        model.entries[i].progress = value
        if value != nil { timers[id]?.cancel() } else { scheduleDismiss(id) }
    }

    /// ホバー中は時間を進めない。
    private func scheduleDismiss(_ id: CaptureItem.ID) {
        timers[id]?.cancel()
        timers[id] = Task { [weak self] in
            var remaining = Self.lifetime
            let tick: Duration = .milliseconds(250)
            while remaining > .zero {
                try? await Task.sleep(for: tick)
                guard !Task.isCancelled, let self else { return }
                if self.model.hovered != id { remaining -= tick }
            }
            self?.dismiss(id)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = QuickAccessPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.animationBehavior = .none
        let root = QuickAccessStack(model: model, store: store, controller: self)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }

    private func resizePanel(count: Int) {
        guard let panel else { return }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let n = CGFloat(max(count, 1))
        // カードの影が切れないよう外周に余白を取る
        let inset: CGFloat = 24
        let height = n * Self.cardSize.height + (n - 1) * Self.spacing + inset * 2
        panel.setFrame(
            CGRect(x: visible.minX + 20 - inset, y: visible.minY + 20 - inset, width: Self.cardSize.width + inset * 2, height: height),
            display: true
        )
    }

    // MARK: - Actions

    func copy(_ id: CaptureItem.ID) {
        guard let item = store.item(id) else { return }
        store.copy(item)
        flash(id, .copied)
    }

    func save(_ id: CaptureItem.ID) {
        guard let item = store.item(id) else { return }
        flash(id, store.save(item) == nil ? .failed : .saved)
    }

    func edit(_ id: CaptureItem.ID) {
        dismiss(id)
        app?.openEditor(for: id)
    }

    func convertToGIF(_ id: CaptureItem.ID) {
        app?.convertToGIF(id)
    }
}

final class QuickAccessPanel: NSPanel {
    // テキスト入力がないのでキーにはならない（前面アプリのフォーカスを奪わない）
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct QuickAccessStack: View {
    let model: QuickAccessModel
    let store: CaptureStore
    let controller: QuickAccessController

    var body: some View {
        VStack(spacing: QuickAccessController.spacing) {
            Spacer(minLength: 0)
            ForEach(model.entries) { entry in
                if let item = store.item(entry.id) {
                    QuickAccessCard(item: item, entry: entry, model: model, controller: controller)
                        .transition(.asymmetric(
                            insertion: .move(edge: .leading).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity).combined(with: .scale(scale: 0.9))
                        ))
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

struct QuickAccessCard: View {
    let item: CaptureItem
    let entry: QuickAccessModel.Entry
    let model: QuickAccessModel
    let controller: QuickAccessController

    private var isHovered: Bool { model.hovered == item.id }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
            Image(nsImage: item.thumbnail)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(8)

            if item.kind == .video, !isHovered {
                Image(systemName: "play.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.45), in: Circle())
            }
            if item.kind == .gif, !isHovered {
                Text("GIF")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(14)
            }

            if isHovered, entry.feedback == nil, entry.progress == nil {
                hoverOverlay.transition(.opacity)
            }
            if let feedback = entry.feedback {
                feedbackOverlay(feedback).transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            if let progress = entry.progress {
                progressOverlay(progress)
            }
        }
        .frame(width: QuickAccessController.cardSize.width, height: QuickAccessController.cardSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .contentShape(Rectangle())
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) {
                if inside { model.hovered = item.id } else if model.hovered == item.id { model.hovered = nil }
            }
        }
        .onDrag {
            NSItemProvider(contentsOf: item.savedURL ?? item.fileURL) ?? NSItemProvider()
        }
        .onTapGesture(count: 2) {
            if item.kind == .image { controller.edit(item.id) } else { NSWorkspace.shared.open(item.fileURL) }
        }
    }

    private var hoverOverlay: some View {
        ZStack {
            Color.black.opacity(0.42)
            VStack(spacing: 8) {
                pillButton("コピー") { controller.copy(item.id) }
                pillButton("保存") { controller.save(item.id) }
            }
            VStack {
                HStack {
                    cornerButton("xmark", help: "閉じる") { controller.dismiss(item.id) }
                    Spacer()
                    switch item.kind {
                    case .image: cornerButton("pencil", help: "編集") { controller.edit(item.id) }
                    case .video: cornerButton("photo.stack", help: "GIF に変換") { controller.convertToGIF(item.id) }
                    case .gif: EmptyView()
                    }
                }
                Spacer()
                HStack {
                    Spacer()
                    cornerButton("folder", help: "Finder で表示") {
                        NSWorkspace.shared.activateFileViewerSelecting([item.savedURL ?? item.fileURL])
                    }
                }
            }
            .padding(8)
        }
    }

    private func pillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 96, height: 30)
                .background(.white.opacity(0.92), in: Capsule())
                .foregroundStyle(.black.opacity(0.85))
        }
        .buttonStyle(PressableStyle())
    }

    private func cornerButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26)
                .background(.white.opacity(0.9), in: Circle())
                .foregroundStyle(.black.opacity(0.8))
        }
        .buttonStyle(PressableStyle())
        .help(help)
    }

    private func feedbackOverlay(_ feedback: QuickAccessModel.Feedback) -> some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 6) {
                Image(systemName: feedback.symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .symbolEffect(.bounce, value: feedback)
                Text(feedback.label).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(feedback == .failed ? Color.orange : Color.primary)
        }
    }

    private func progressOverlay(_ progress: Double) -> some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 8) {
                ProgressView(value: progress).progressViewStyle(.circular).controlSize(.large)
                Text("GIF \(Int(progress * 100))%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
            }
        }
    }
}

/// 押下時にわずかに縮むボタン。
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
