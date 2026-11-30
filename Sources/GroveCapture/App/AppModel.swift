import AppKit
import GroveCaptureCore
import Observation
@preconcurrency import Vision

@MainActor @Observable
final class AppModel {
    enum RecordingState: Equatable {
        case idle
        case preparing
        case recording(since: Date)
        case finishing
    }

    let store = CaptureStore()
    let clipboard = ClipboardStore()
    @ObservationIgnored private(set) lazy var clipboardPanel = ClipboardPanelController(store: clipboard)
    @ObservationIgnored private(set) lazy var quickAccess = QuickAccessController(store: store, app: self)
    @ObservationIgnored private let chrome = RecordingChrome()
    @ObservationIgnored private var recorder: ScreenRecorder?
    @ObservationIgnored private var recordingInfo: (pixelSize: CGSize, scale: Double)?
    @ObservationIgnored private var editors: [EditorWindowController] = []
    @ObservationIgnored private var openingEditors: Set<CaptureItem.ID> = []

    private(set) var recordingState: RecordingState = .idle
    /// 選択オーバーレイ表示中の多重起動を防ぐ。
    @ObservationIgnored private var isCapturing = false

    func registerHotKeys() {
        let center = HotKeyCenter.shared
        center.register(.captureArea) { [weak self] in self?.captureArea() }
        center.register(.captureWindow) { [weak self] in self?.captureWindow() }
        center.register(.captureFullscreen) { [weak self] in self?.captureFullscreen() }
        center.register(.captureText) { [weak self] in self?.captureText() }
        center.register(.recordArea) { [weak self] in self?.toggleRecording() }
        center.register(.clipboard) { [weak self] in self?.clipboardPanel.toggle() }
    }

    // MARK: - Screenshot

    func captureArea() { capture(mode: .hybrid) }
    func captureWindow() { capture(mode: .window) }

    func captureFullscreen() {
        runCapture {
            let frozen = try await ScreenCapturer.freezeAllDisplays()
            // ポインタのあるディスプレイを撮る
            let mouse = NSEvent.mouseLocation
            guard let display = frozen.first(where: { $0.screen.frame.contains(mouse) }) ?? frozen.first else { return }
            await self.deliver(display.image, scale: display.scale)
        }
    }

    private func capture(mode: SelectionMode) {
        runCapture {
            guard let (image, scale) = try await self.selectAndCapture(mode: mode) else { return }
            await self.deliver(image, scale: scale)
        }
    }

    /// 範囲・ウィンドウを選ばせて画像を得る。キャンセル時は nil。
    private func selectAndCapture(mode: SelectionMode) async throws -> (CGImage, Double)? {
        let frozen = try await ScreenCapturer.freezeAllDisplays()
        guard let result = await SelectionSession.run(mode: mode, frozen: frozen) else { return nil }
        switch result {
        case .area(let screen, let rect):
            guard let display = frozen.first(where: { $0.screen == screen }) else { return nil }
            let s = display.scale
            let pixelRect = CGRect(x: rect.minX * s, y: rect.minY * s, width: rect.width * s, height: rect.height * s).integral
            guard let cropped = display.image.cropping(to: pixelRect) else { return nil }
            return (cropped, s)
        case .window(let candidate):
            return try await ScreenCapturer.captureWindow(id: candidate.windowID)
        }
    }

    private func runCapture(_ body: @escaping @MainActor () async throws -> Void) {
        guard !isCapturing, recordingState == .idle else { return }
        guard Permissions.ensureScreenCapture() else { return }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            do {
                try await body()
            } catch {
                presentError(error)
            }
        }
    }

    /// キャプチャ結果を設定に従って処理する。
    private func deliver(_ image: CGImage, scale: Double) async {
        Sounds.playShutter()
        guard let item = await store.addImage(image, pointScale: scale) else { return }
        switch Preferences.afterCapture {
        case .showOverlay:
            quickAccess.show(item)
        case .copy:
            store.copy(item)
            quickAccess.show(item)
            quickAccess.flash(item.id, .copied)
        case .save:
            let saved = store.save(item) != nil
            quickAccess.show(item)
            quickAccess.flash(item.id, saved ? .saved : .failed, thenDismiss: saved)
        case .copyAndSave:
            store.copy(item)
            let saved = store.save(item) != nil
            quickAccess.show(item)
            quickAccess.flash(item.id, saved ? .saved : .failed, thenDismiss: saved)
        }
    }

    // MARK: - OCR

    /// 範囲内の文字を認識してクリップボードへ入れる。画像は残さない。
    func captureText() {
        runCapture {
            guard let (image, _) = try await self.selectAndCapture(mode: .hybrid) else { return }
            let text = try await Self.recognizeText(in: image)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
            Sounds.playShutter()
            let note = text.isEmpty ? "文字が見つかりませんでした" : "\(text.count) 文字をコピーしました"
            BannerPanel.shared.show(note)
        }
    }

    nonisolated static func recognizeText(in image: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["ja-JP", "en-US"]
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: image).perform([request])
            let observations = request.results ?? []
            return observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }

    // MARK: - Recording

    func toggleRecording() {
        switch recordingState {
        case .idle: startRecording()
        case .recording: stopRecording()
        case .preparing, .finishing: break
        }
    }

    private func startRecording() {
        guard !isCapturing, Permissions.ensureScreenCapture() else { return }
        isCapturing = true
        recordingState = .preparing
        Task {
            defer { isCapturing = false }
            do {
                guard let target = await selectRecordingTarget() else {
                    recordingState = .idle
                    return
                }
                guard await chrome.countdown(over: target.globalRect) else {
                    recordingState = .idle
                    return
                }
                // マイクが拒否されていても映像だけは録る
                let microphone = Preferences.recordMicrophone ? await Permissions.ensureMicrophone() : false
                let url = CaptureStore.cacheDirectory.appendingPathComponent(
                    CaptureStore.cacheFileName(kind: "Recording", ext: "mp4", date: .now)
                )
                let recorder = ScreenRecorder(url: url)
                // 外から止められたら、通常の停止処理に合流させて状態を idle に戻す
                recorder.onUnexpectedStop = { [weak recorder] _ in
                    Task { @MainActor in
                        // 前の録画器から遅れて届いた通知で、次の録画を止めない
                        guard let recorder, self.recorder === recorder else { return }
                        self.stopRecording()
                    }
                }
                let options = RecordingOptions(
                    fps: Preferences.recordFPS,
                    showsCursor: Preferences.showCursor,
                    highlightClicks: Preferences.highlightClicks,
                    systemAudio: Preferences.recordSystemAudio,
                    microphone: microphone
                )
                try await recorder.start(displayID: target.displayID, rect: target.localRect, scale: target.scale, options: options)
                self.recorder = recorder
                recordingInfo = (CGSize(width: target.localRect.width * target.scale, height: target.localRect.height * target.scale), target.scale)
                chrome.showBorder(around: target.globalRect)
                recordingState = .recording(since: .now)
                // 開始処理の途中で止められていた場合（通知は self.recorder の設定前に届き捨てられている）
                if recorder.isStopped { stopRecording() }
            } catch {
                chrome.hideBorder()
                recordingState = .idle
                presentError(error)
            }
        }
    }

    private struct RecordingTarget {
        let displayID: CGDirectDisplayID
        let localRect: CGRect
        let globalRect: CGRect
        let scale: Double
    }

    private func selectRecordingTarget() async -> RecordingTarget? {
        guard let result = await SelectionSession.run(mode: .hybrid, frozen: []) else { return nil }
        let screen: NSScreen
        let localRect: CGRect
        switch result {
        case .area(let s, let rect):
            screen = s
            localRect = rect
        case .window(let candidate):
            // ウィンドウは、その中心があるスクリーン内の領域として録る
            let global = ScreenCapturer.appKitRect(fromCG: candidate.frame)
            guard let s = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: global.midX, y: global.midY)) }) else { return nil }
            let clipped = global.intersection(s.frame)
            screen = s
            localRect = CGRect(x: clipped.minX - s.frame.minX, y: s.frame.maxY - clipped.maxY, width: clipped.width, height: clipped.height)
        }
        guard let displayID = ScreenCapturer.displayID(of: screen) else { return nil }
        let globalRect = CGRect(
            x: screen.frame.minX + localRect.minX, y: screen.frame.maxY - localRect.maxY,
            width: localRect.width, height: localRect.height
        )
        return RecordingTarget(displayID: displayID, localRect: localRect, globalRect: globalRect, scale: screen.backingScaleFactor)
    }

    func stopRecording() {
        guard case .recording = recordingState, let recorder else { return }
        recordingState = .finishing
        chrome.hideBorder()
        Task {
            defer {
                self.recorder = nil
                recordingState = .idle
            }
            do {
                try await recorder.stop()
                let thumb = await MovieTools.thumbnail(of: recorder.url)
                let info = recordingInfo ?? (.zero, 2)
                let item = store.addMovie(.video, at: recorder.url, thumbnail: thumb, pixelSize: info.pixelSize, pointScale: info.scale)
                quickAccess.show(item)
            } catch {
                presentError(error)
            }
        }
    }

    func convertToGIF(_ id: CaptureItem.ID) {
        guard let item = store.item(id), item.kind == .video else { return }
        let dest = item.fileURL.deletingPathExtension().appendingPathExtension("gif")
        quickAccess.setProgress(id, 0)
        Task {
            do {
                try await MovieTools.exportGIF(from: item.fileURL, to: dest) { value in
                    Task { @MainActor in self.quickAccess.setProgress(id, value) }
                }
                quickAccess.setProgress(id, nil)
                quickAccess.dismiss(id)
                let thumb = ImageEncoding.thumbnail(of: dest, maxPixel: CaptureStore.thumbnailMaxPixel)
                let gif = store.addMovie(.gif, at: dest, thumbnail: thumb, pixelSize: item.pixelSize, pointScale: item.pointScale)
                quickAccess.show(gif)
            } catch {
                quickAccess.setProgress(id, nil)
                quickAccess.flash(id, .failed, thenDismiss: false)
            }
        }
    }

    // MARK: - Editor

    func openEditor(for id: CaptureItem.ID) {
        guard let item = store.item(id), item.kind == .image else { return }
        if let existing = editors.first(where: { $0.model.captureID == id }) {
            existing.present()
            return
        }
        // 画像の読み込み中に再度開かれても、エディタを 2 枚作らない
        guard !openingEditors.contains(id) else { return }
        openingEditors.insert(id)
        Task {
            defer { openingEditors.remove(id) }
            let url = item.originalURL ?? item.fileURL
            let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            }.value
            guard let image else { return }
            openEditor(image: image, pointScale: item.pointScale, captureID: id, document: item.document)
        }
    }

    func openEditor(image: CGImage, pointScale: Double, captureID: CaptureItem.ID?, document: ShotDocument? = nil) {
        let model = EditorModel(captureID: captureID, source: image, pointScale: pointScale, document: document)
        let controller = EditorWindowController(model: model, store: store) { [weak self] closed in
            self?.editors.removeAll { $0 === closed }
        }
        editors.append(controller)
        controller.present()
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["GROVE_CAPTURE_SELFTEST_OUT"] {
            Task { await EditorSelfTest.run(on: controller, exportTo: path) }
        }
        #endif
    }

    /// Finder から画像を開いて編集する。
    func openImageFile() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = props?[kCGImagePropertyDPIWidth] as? Double ?? 72
        openEditor(image: image, pointScale: max(1, (dpi / 72).rounded()), captureID: nil)
    }

    private func presentError(_ error: Error) {
        NSApp.activate()
        NSAlert(error: error).runModal()
    }
}

/// 画面上部中央に短く出す通知（OCR の結果など）。
@MainActor
final class BannerPanel {
    static let shared = BannerPanel()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ text: String) {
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
