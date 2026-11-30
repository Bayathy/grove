import AVFoundation
@preconcurrency import ScreenCaptureKit

struct RecordingOptions: Sendable {
    var fps: Int
    var showsCursor: Bool
    var highlightClicks: Bool
    var systemAudio: Bool
    var microphone: Bool
}

/// ScreenCaptureKit の SCRecordingOutput で直接ファイルへ書き出す録画器。
/// フレームを自前で受け取って AVAssetWriter に流す方式と違い、エンコードまで OS 側（ハードウェアエンコーダ）で
/// 完結するので、CPU 負荷とメモリコピーが最小になる。
final class ScreenRecorder: NSObject, SCRecordingOutputDelegate, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var startContinuation: CheckedContinuation<Void, Error>?
    private var finishContinuation: CheckedContinuation<Void, Error>?
    /// 録画中に起きた失敗。stop() はこれがあれば待たずに投げる。
    private var failure: Error?
    /// システム側（収録インジケータなど）で止められた。ファイルは正常に閉じられるので失敗とは扱わない。
    private var stoppedBySystem = false
    /// 録画ファイルの書き出しが完了した。
    private var finished = false
    private let lock = NSLock()
    let url: URL
    /// 利用者の停止操作以外で止まったとき（収録インジケータからの停止、書き込み失敗など）に呼ばれる。
    var onUnexpectedStop: (@Sendable (Error?) -> Void)?

    /// 開始処理の途中で止まったかどうか。呼び出し側は開始直後にこれを見て停止処理へ合流させる。
    var isStopped: Bool { lock.withLock { stoppedBySystem || failure != nil } }

    enum RecorderError: LocalizedError {
        case stopTimedOut
        var errorDescription: String? { "録画ファイルの書き出しが完了しませんでした。" }
    }

    init(url: URL) {
        self.url = url
    }

    /// - Parameters:
    ///   - rect: ディスプレイ内のローカル座標（ポイント、左上原点）。
    func start(displayID: CGDirectDisplayID, rect: CGRect, scale: Double, options: RecordingOptions) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw CaptureError.noDisplay }
        // 録画枠などの自アプリのウィンドウは映さない
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

        let config = SCStreamConfiguration()
        config.sourceRect = rect
        // H.264 は偶数サイズが必要
        config.width = Int((rect.width * scale / 2).rounded()) * 2
        config.height = Int((rect.height * scale / 2).rounded()) * 2
        config.scalesToFit = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.fps))
        config.queueDepth = 6
        config.showsCursor = options.showsCursor
        config.showMouseClicks = options.highlightClicks
        config.capturesAudio = options.systemAudio
        config.excludesCurrentProcessAudio = true
        config.captureMicrophone = options.microphone
        config.colorSpaceName = CGColorSpace.sRGB

        let recordingConfig = SCRecordingOutputConfiguration()
        recordingConfig.outputURL = url
        recordingConfig.outputFileType = .mp4
        // 共有先での互換性を優先して H.264 にする
        recordingConfig.videoCodecType = .h264

        let output = SCRecordingOutput(configuration: recordingConfig, delegate: self)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addRecordingOutput(output)
        self.stream = stream
        self.output = output

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.withLock { startContinuation = continuation }
                stream.startCapture { [weak self] error in
                    if let error { self?.resumeStart(throwing: error) }
                }
            }
        } catch {
            // キャプチャだけ動き続けないよう、開始に失敗したら必ず止める
            try? await stream.stopCapture()
            self.stream = nil
            self.output = nil
            throw error
        }
    }

    func stop() async throws {
        guard let stream else { return }
        defer {
            self.stream = nil
            self.output = nil
        }
        let (failure, finished, stoppedBySystem) = lock.withLock { (self.failure, self.finished, self.stoppedBySystem) }
        if let failure {
            try? await stream.stopCapture()
            throw failure
        }
        if finished { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let alreadyFinished = lock.withLock { () -> Bool in
                if self.finished { return true }
                finishContinuation = continuation
                return false
            }
            if alreadyFinished { return continuation.resume() }
            if !stoppedBySystem {
                stream.stopCapture { [weak self] error in
                    if let error { self?.resumeFinish(throwing: error) }
                }
            }
            // 完了通知が来ない場合でも状態が固まらないよう、上限を設ける（長い録画の書き出しを見込んで長めに取る）
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) { [weak self] in
                self?.resumeFinish(throwing: RecorderError.stopTimedOut)
            }
        }
    }

    private func resumeStart(throwing error: Error? = nil) {
        resume(\.startContinuation, throwing: error)
    }

    /// 停止待ちの continuation があれば再開して true を返す。
    @discardableResult
    private func resumeFinish(throwing error: Error? = nil) -> Bool {
        resume(\.finishContinuation, throwing: error)
    }

    /// continuation をロック内で取り出して空にし、あれば再開して true を返す。二重再開を防ぐ。
    @discardableResult
    private func resume(
        _ keyPath: ReferenceWritableKeyPath<ScreenRecorder, CheckedContinuation<Void, Error>?>,
        throwing error: Error?
    ) -> Bool {
        let continuation = lock.withLock { () -> CheckedContinuation<Void, Error>? in
            defer { self[keyPath: keyPath] = nil }
            return self[keyPath: keyPath]
        }
        guard let continuation else { return false }
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
        return true
    }

    /// 録画中の失敗を記録し、停止待ちがなければ利用者側へ知らせる。
    private func fail(_ error: Error) {
        lock.withLock { failure = failure ?? error }
        resumeStart(throwing: error)
        if !resumeFinish(throwing: error) { onUnexpectedStop?(error) }
    }

    // MARK: - SCRecordingOutputDelegate

    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        resumeStart()
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        fail(error)
    }

    // MARK: - SCStreamDelegate

    /// システム側（収録インジケータ、ディスプレイの切断など）で止められた。
    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        // 利用者がシステムの収録インジケータから止めた場合は正常終了として扱い、ファイルの完成を待つ
        if (error as? SCStreamError)?.code == .userStopped {
            lock.withLock { stoppedBySystem = true }
            resumeStart(throwing: error)
            onUnexpectedStop?(nil)
            return
        }
        fail(error)
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        lock.withLock { finished = true }
        resumeFinish()
    }
}

enum MovieTools {
    static func thumbnail(of url: URL) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        return try? await generator.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image
    }

    /// 動画を GIF に変換する。幅と fps を抑えてファイルサイズを現実的にする。
    static func exportGIF(
        from url: URL, to dest: URL, fps: Int = 15, maxWidth: CGFloat = 960,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let count = max(1, Int(duration * Double(fps)))
        let times = (0..<count).map { CMTime(seconds: Double($0) / Double(fps), preferredTimescale: 600) }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: maxWidth * 4)
        let tolerance = CMTime(seconds: 0.5 / Double(fps), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        guard let destination = CGImageDestinationCreateWithURL(dest as CFURL, "com.compuserve.gif" as CFString, count, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let frameProperties = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / Double(fps)],
        ] as CFDictionary

        var done = 0
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            if let image = try? result.image {
                CGImageDestinationAddImage(destination, image, frameProperties)
            }
            done += 1
            if done % 3 == 0 { progress(Double(done) / Double(count)) }
        }
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        progress(1)
    }
}
