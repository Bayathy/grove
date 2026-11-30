import CoreGraphics
import Foundation
import Testing
@testable import GroveCaptureCore

private func solidImage(width: Int, height: Int, color: RGBA = RGBA(1, 0, 0)) -> CGImage {
    let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: Renderer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setFillColor(color.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

/// 左上原点で (x, y) のピクセルの RGBA を返す。
private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
    var data = [UInt8](repeating: 0, count: 4)
    let ctx = CGContext(
        data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: Renderer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return (data[0], data[1], data[2], data[3])
}

@Suite struct LayoutTests {
    @Test func plainSpecKeepsImageSize() {
        let doc = ShotDocument(pixelSize: CGSize(width: 400, height: 300), pointScale: 2)
        let layout = ShotLayout(document: doc)
        #expect(layout.canvasSize == CGSize(width: 400, height: 300))
        #expect(layout.imageRect == CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    @Test func paddingIsScaledByPointScale() {
        var doc = ShotDocument(pixelSize: CGSize(width: 400, height: 300), pointScale: 2)
        doc.spec = BeautifySpec(background: .solid(.white), padding: 20, cornerRadius: 0, shadow: 0)
        let layout = ShotLayout(document: doc)
        #expect(layout.canvasSize == CGSize(width: 480, height: 380))
        #expect(layout.imageRect.origin == CGPoint(x: 40, y: 40))
    }

    @Test(arguments: [AspectRatio.wide16x9, .standard4x3, .square, .portrait4x5, .portrait9x16])
    func aspectRatioIsRespected(_ aspect: AspectRatio) throws {
        var doc = ShotDocument(pixelSize: CGSize(width: 1000, height: 300), pointScale: 1)
        doc.spec = BeautifySpec(background: .solid(.white), padding: 10, aspect: aspect)
        let layout = ShotLayout(document: doc)
        let ratio = try #require(aspect.value)
        #expect(abs(layout.canvasSize.width / layout.canvasSize.height - ratio) < 0.01)
        // 画像はキャンバスに収まり、中央に置かれる
        #expect(CGRect(origin: .zero, size: layout.canvasSize).contains(layout.windowRect))
        #expect(abs(layout.windowRect.midX - layout.canvasSize.width / 2) <= 1)
    }

    @Test func windowChromeAddsTitleBar() {
        var doc = ShotDocument(pixelSize: CGSize(width: 200, height: 100), pointScale: 2)
        doc.spec = BeautifySpec(background: .transparent, padding: 0, cornerRadius: 0, shadow: 0, windowChrome: true)
        let layout = ShotLayout(document: doc)
        #expect(Double(layout.canvasSize.height) == 100 + ShotLayout.titleBarPoints * 2)
        #expect(Double(layout.imageRect.minY) == ShotLayout.titleBarPoints * 2)
    }

    @Test func cropChangesCanvasAndTransform() {
        var doc = ShotDocument(pixelSize: CGSize(width: 400, height: 300), pointScale: 1)
        doc.crop = CGRect(x: 100, y: 50, width: 200, height: 100)
        doc.spec = BeautifySpec(background: .solid(.white), padding: 10, cornerRadius: 0, shadow: 0)
        let layout = ShotLayout(document: doc)
        #expect(layout.canvasSize == CGSize(width: 220, height: 120))
        let mapped = CGPoint(x: 100, y: 50).applying(layout.canvasTransform(for: doc))
        #expect(mapped == CGPoint(x: 10, y: 10))
    }

    @Test func cropOutsideImageFallsBackToFull() {
        var doc = ShotDocument(pixelSize: CGSize(width: 100, height: 100), pointScale: 1)
        doc.crop = CGRect(x: 500, y: 500, width: 10, height: 10)
        #expect(doc.visibleRect == CGRect(x: 0, y: 0, width: 100, height: 100))
    }
}

@Suite struct RendererTests {
    @Test func outputSizeFollowsScale() throws {
        var doc = ShotDocument(pixelSize: CGSize(width: 200, height: 100), pointScale: 1)
        doc.spec = BeautifySpec(background: .gradient(BackgroundGradient.presets[0]), padding: 20, aspect: .auto)
        let image = try #require(Renderer.render(document: doc, source: solidImage(width: 200, height: 100), outputScale: 0.5))
        #expect(image.width == 120)
        #expect(image.height == 70)
    }

    @Test func downsampledSourceProducesSameLayout() throws {
        var doc = ShotDocument(pixelSize: CGSize(width: 400, height: 200), pointScale: 1)
        doc.spec = BeautifySpec(background: .solid(.white), padding: 10, cornerRadius: 0, shadow: 0)
        let full = try #require(Renderer.render(document: doc, source: solidImage(width: 400, height: 200)))
        let preview = try #require(Renderer.render(document: doc, source: solidImage(width: 100, height: 50)))
        #expect(full.width == preview.width && full.height == preview.height)
        // 画像領域の中央は赤、余白は白
        #expect(pixel(preview, 210, 110).0 == 255 && pixel(preview, 210, 110).1 == 0)
        #expect(pixel(preview, 3, 3) == (255, 255, 255, 255))
    }

    @Test func imageIsUprightInOutput() throws {
        // 上半分を青、下半分を赤にした画像が、出力でも上が青になること（上下反転の回帰テスト）
        let ctx = CGContext(
            data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
            space: Renderer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(RGBA(1, 0, 0).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 5))
        ctx.setFillColor(RGBA(0, 0, 1).cgColor); ctx.fill(CGRect(x: 0, y: 5, width: 10, height: 5))
        let source = ctx.makeImage()!
        let doc = ShotDocument(pixelSize: CGSize(width: 10, height: 10), pointScale: 1)
        let out = try #require(Renderer.render(document: doc, source: source))
        #expect(pixel(out, 5, 1).2 == 255)
        #expect(pixel(out, 5, 8).0 == 255)
    }

    @Test func transparentBackgroundKeepsAlpha() throws {
        var doc = ShotDocument(pixelSize: CGSize(width: 50, height: 50), pointScale: 1)
        doc.spec = BeautifySpec(background: .transparent, padding: 10, cornerRadius: 0, shadow: 0)
        let out = try #require(Renderer.render(document: doc, source: solidImage(width: 50, height: 50)))
        #expect(pixel(out, 1, 1).3 == 0)
        #expect(pixel(out, 35, 35).3 == 255)
    }

    @Test func pixelateReplacesDetail() throws {
        let doc = ShotDocument(
            pixelSize: CGSize(width: 40, height: 40), pointScale: 1,
            annotations: [Annotation(kind: .pixelate, points: [.zero, CGPoint(x: 40, y: 40)], color: .black, lineWidth: 4)]
        )
        let out = try #require(Renderer.render(document: doc, source: solidImage(width: 40, height: 40, color: RGBA(0, 1, 0))))
        #expect(pixel(out, 20, 20).1 > 200)
    }

    @Test func annotationsOutsideCropDoNotLeakIntoPadding() throws {
        // トリミングで外した領域の矩形注釈が、余白（白背景）に描かれないこと
        var doc = ShotDocument(
            pixelSize: CGSize(width: 100, height: 100), pointScale: 1,
            annotations: [Annotation(kind: .rectangle, points: [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 20)], color: RGBA(1, 0, 0), lineWidth: 6)]
        )
        doc.crop = CGRect(x: 30, y: 30, width: 50, height: 50)
        doc.spec = BeautifySpec(background: .solid(.white), padding: 30, cornerRadius: 0, shadow: 0)
        let out = try #require(Renderer.render(document: doc, source: solidImage(width: 100, height: 100, color: RGBA(0, 0, 1))))
        // 注釈は元画像 (0..20) にあり、キャンバスでは (0..20)-(30)+(30) = 余白側に来る位置
        #expect(pixel(out, 10, 10) == (255, 255, 255, 255))
    }

    @Test func allAnnotationKindsRender() throws {
        let kinds: [Annotation] = [
            Annotation(kind: .arrow, points: [CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 90)], color: RGBA(1, 0, 0), lineWidth: 4),
            Annotation(kind: .line, points: [CGPoint(x: 10, y: 90), CGPoint(x: 90, y: 10)], color: RGBA(1, 0, 0), lineWidth: 4),
            Annotation(kind: .rectangle, points: [CGPoint(x: 5, y: 5), CGPoint(x: 50, y: 50)], color: RGBA(1, 0, 0), lineWidth: 4),
            Annotation(kind: .ellipse, points: [CGPoint(x: 5, y: 5), CGPoint(x: 50, y: 50)], color: RGBA(1, 0, 0), lineWidth: 4),
            Annotation(kind: .highlight, points: [CGPoint(x: 5, y: 5), CGPoint(x: 50, y: 5)], color: RGBA(1, 1, 0), lineWidth: 4),
            Annotation(kind: .text, points: [CGPoint(x: 5, y: 5)], color: RGBA(1, 0, 0), lineWidth: 4, text: "こんにちは\nHello"),
            Annotation(kind: .step, points: [CGPoint(x: 50, y: 50)], color: RGBA(1, 0, 0), lineWidth: 4, number: 3),
        ]
        let doc = ShotDocument(pixelSize: CGSize(width: 100, height: 100), pointScale: 1, annotations: kinds)
        let out = try #require(Renderer.render(document: doc, source: solidImage(width: 100, height: 100, color: .white)))
        #expect(out.width == 100)
        // ステップバッジの中心付近は白い数字か塗り色のどちらかで、元の白一色ではない場所がある
        #expect(pixel(out, 50, 50 - 12) != (255, 255, 255, 255))
    }
}

@Suite struct AnnotationGeometryTests {
    @Test func arrowHitTest() {
        let a = Annotation(kind: .arrow, points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], color: .black, lineWidth: 4)
        #expect(AnnotationGeometry.hitTest(a, at: CGPoint(x: 50, y: 3), pointScale: 1, tolerance: 2))
        #expect(!AnnotationGeometry.hitTest(a, at: CGPoint(x: 50, y: 20), pointScale: 1, tolerance: 2))
    }

    @Test func rectangleHitsOnlyOutline() {
        let a = Annotation(kind: .rectangle, points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)], color: .black, lineWidth: 2)
        #expect(AnnotationGeometry.hitTest(a, at: CGPoint(x: 0, y: 50), pointScale: 1, tolerance: 2))
        #expect(!AnnotationGeometry.hitTest(a, at: CGPoint(x: 50, y: 50), pointScale: 1, tolerance: 2))
    }

    @Test func ellipseHitsOutline() {
        let a = Annotation(kind: .ellipse, points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 50)], color: .black, lineWidth: 2)
        #expect(AnnotationGeometry.hitTest(a, at: CGPoint(x: 100, y: 25), pointScale: 1, tolerance: 2))
        #expect(!AnnotationGeometry.hitTest(a, at: CGPoint(x: 50, y: 25), pointScale: 1, tolerance: 2))
    }

    @Test func rectIsNormalized() {
        let a = Annotation(kind: .rectangle, points: [CGPoint(x: 50, y: 60), CGPoint(x: 10, y: 20)], color: .black, lineWidth: 2)
        #expect(a.rect == CGRect(x: 10, y: 20, width: 40, height: 40))
    }

    @Test func nextStepNumberIncrements() {
        var doc = ShotDocument(pixelSize: CGSize(width: 10, height: 10), pointScale: 1)
        #expect(doc.nextStepNumber == 1)
        doc.annotations.append(Annotation(kind: .step, points: [.zero], color: .black, lineWidth: 4, number: 4))
        #expect(doc.nextStepNumber == 5)
    }
}

@Suite struct FileNamingTests {
    @Test func patternIsExpanded() {
        let date = Date(timeIntervalSince1970: 0)
        let name = FileNaming.name(
            pattern: "{type} {date} {time}", date: date, kind: "Screenshot", ext: "png",
            timeZone: TimeZone(identifier: "UTC")!
        )
        #expect(name == "Screenshot 1970-01-01 00.00.00.png")
    }

    @Test func slashesAreSanitized() {
        let name = FileNaming.name(pattern: "a/b:c", date: .now, kind: "x", ext: "png")
        #expect(name == "a-b.c.png")
    }

    @Test func emptyPatternFallsBack() {
        let name = FileNaming.name(pattern: "   ", date: .now, kind: "x", ext: "mp4")
        #expect(name == "Grove Capture.mp4")
    }

    @Test func uniqueURLAvoidsCollisions() {
        let dir = URL(fileURLWithPath: "/tmp/x")
        let taken: Set<String> = ["/tmp/x/a.png", "/tmp/x/a 2.png"]
        let url = FileNaming.uniqueURL(in: dir, fileName: "a.png") { taken.contains($0.path) }
        #expect(url.lastPathComponent == "a 3.png")
    }
}

@Suite(.serialized) struct LegacyMigrationTests {
    /// 一時ディレクトリと、テスト専用の UserDefaults ドメインを用意する。
    private struct Fixture {
        let root: URL
        let newID = "test.grovecapture.migration.\(UUID().uuidString)"
        // 実機の dev.local.betterss を読み書きしないよう、旧ドメインもテスト専用の名前にする
        let legacyID = "test.betterss.migration.\(UUID().uuidString)"
        let defaults: UserDefaults
        var migration: LegacyMigration

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defaults = UserDefaults(suiteName: newID)!
            migration = LegacyMigration(
                currentID: newID, defaults: defaults,
                applicationSupport: root.appendingPathComponent("Support", isDirectory: true),
                caches: root.appendingPathComponent("Caches", isDirectory: true)
            )
            migration.legacyID = legacyID
        }

        func cleanUp() {
            defaults.removePersistentDomain(forName: newID)
            defaults.removePersistentDomain(forName: legacyID)
            try? FileManager.default.removeItem(at: root)
        }

        func write(_ text: String, to path: String, in base: URL) throws {
            let url = base.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
    }

    @Test func copiesLegacySettingsWithoutOverwritingNewOnes() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        f.defaults.setPersistentDomain([
            "fileNamePattern": "Shot {date}",
            "playSound": false,
            "NSWindow Frame BetterSSEditor": "0 0 800 600",
        ], forName: f.legacyID)
        f.defaults.set(true, forKey: "playSound")

        f.migration.runIfNeeded()

        #expect(f.defaults.string(forKey: "fileNamePattern") == "Shot {date}")
        #expect(f.defaults.bool(forKey: "playSound") == true)
        #expect(f.defaults.string(forKey: "NSWindow Frame GroveCaptureEditor") == "0 0 800 600")
        #expect(f.defaults.bool(forKey: LegacyMigration.doneKey))
    }

    @Test func dropsLegacyDefaultFileNamePattern() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        f.defaults.setPersistentDomain(["fileNamePattern": "BetterSS {date} {time}"], forName: f.legacyID)

        f.migration.runIfNeeded()

        #expect(f.defaults.object(forKey: "fileNamePattern") == nil)
    }

    @Test func movesClipboardHistoryAndRemovesLegacyCaches() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let support = f.migration.applicationSupport
        try f.write("[1]", to: "\(f.legacyID)/Clipboard/history.json", in: support)
        try f.write("png", to: "\(f.legacyID)/Clipboard/images/a.png", in: support)
        try f.write("old", to: "\(f.legacyID)/Captures/x.png", in: f.migration.caches)
        // 新しいアプリが先に空のディレクトリだけ作っていた状態
        try FileManager.default.createDirectory(
            at: support.appendingPathComponent("\(f.newID)/Clipboard/images"), withIntermediateDirectories: true)

        f.migration.runIfNeeded()

        let newDir = support.appendingPathComponent("\(f.newID)/Clipboard")
        #expect(try String(contentsOf: newDir.appendingPathComponent("history.json"), encoding: .utf8) == "[1]")
        #expect(FileManager.default.fileExists(atPath: newDir.appendingPathComponent("images/a.png").path))
        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent(f.legacyID).path))
        #expect(!FileManager.default.fileExists(atPath: f.migration.caches.appendingPathComponent(f.legacyID).path))
    }

    @Test func keepsExistingNewHistory() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let support = f.migration.applicationSupport
        try f.write("old", to: "\(f.legacyID)/Clipboard/history.json", in: support)
        try f.write("new", to: "\(f.newID)/Clipboard/history.json", in: support)

        f.migration.runIfNeeded()

        let history = support.appendingPathComponent("\(f.newID)/Clipboard/history.json")
        #expect(try String(contentsOf: history, encoding: .utf8) == "new")
    }

    @Test func retriesAfterFailure() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let support = f.migration.applicationSupport
        try f.write("[1]", to: "\(f.legacyID)/Clipboard/history.json", in: support)
        // 新しい置き場所にファイルがあってディレクトリを作れない状態にして、移動を失敗させる
        try f.write("blocker", to: f.newID, in: support)

        f.migration.runIfNeeded()
        #expect(!f.defaults.bool(forKey: LegacyMigration.doneKey))
        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent("\(f.legacyID)/Clipboard/history.json").path))

        try FileManager.default.removeItem(at: support.appendingPathComponent(f.newID))
        f.migration.runIfNeeded()
        #expect(f.defaults.bool(forKey: LegacyMigration.doneKey))
        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent("\(f.newID)/Clipboard/history.json").path))
    }

    @Test func runsOnlyOnce() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: LegacyMigration.doneKey)
        f.defaults.setPersistentDomain(["fileNamePattern": "Shot"], forName: f.legacyID)

        f.migration.runIfNeeded()

        #expect(f.defaults.object(forKey: "fileNamePattern") == nil)
    }
}
