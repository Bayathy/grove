import AppKit
import GroveNoteCore
import SwiftUI

/// TextKit 2 ベースの Markdown エディタ。
///
/// `layoutManager` プロパティには一切触れず、`textLayoutManager`（TextKit 2）だけで描画と当たり判定を行う。
/// 日本語入力の変換中（`hasMarkedText() == true`）は装飾の当て直しを避け、変換確定・取り消し後に反映する。
@MainActor
final class NoteTextView: NSTextView {
    /// 現在のテキストに対して適用済みの Markdown 装飾ラン。クリック・ホバー判定に使う。
    private(set) var currentRuns: [MarkdownStyleRun] = []

    var onBodyChange: ((String) -> Void)?
    var onEscape: (() -> Void)?

    private var isApplyingStyles = false
    private var trackingAreaRef: NSTrackingArea?

    private static let baseFont = NSFont.systemFont(ofSize: 14, weight: .regular)
    private static let codeFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    private static let codeBlockFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    private static let checkboxFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
    private static let checkedMossColor = NSColor(srgbRed: 0x4E / 255, green: 0x9F / 255, blue: 0x63 / 255, alpha: 1)

    private static let baseParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.38
        style.paragraphSpacing = 4
        return style
    }()

    /// TextKit 2 の構成（NSTextContentStorage + NSTextLayoutManager）を明示して生成する。
    static func makeTextKit2() -> NoteTextView {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        contentStorage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.textContainer = container

        let textView = NoteTextView(frame: .zero, textContainer: container)
        textView.configureDefaults()
        return textView
    }

    private func configureDefaults() {
        isRichText = false
        allowsUndo = true
        importsGraphics = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isHorizontallyResizable = false
        isVerticallyResizable = true
        autoresizingMask = [.width]
        drawsBackground = false
        textContainerInset = NSSize(width: 18, height: 14)
        insertionPointColor = .controlAccentColor
        typingAttributes = Self.baseAttributes
    }

    private static var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: baseFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: baseParagraphStyle,
        ]
    }

    /// 外部（メモ切り替え・復元など）から本文を差し替える。Undo 履歴は前メモと混ざらないようリセットする。
    func loadDocument(_ body: String) {
        isApplyingStyles = true
        if string != body {
            string = body
        }
        undoManager?.removeAllActions()
        isApplyingStyles = false
        applyMarkdownStyling()
        let end = (body as NSString).length
        setSelectedRange(NSRange(location: end, length: 0))
        updateTypingAttributesForSelection()
    }

    // MARK: - IME & Text Changes

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let wasMarked = hasMarkedText()
        super.insertText(string, replacementRange: replacementRange)
        // 変換確定直後は textDidChange に加えてここでも確実に再装飾を通す
        if wasMarked && !hasMarkedText() {
            handleCommittedTextChange()
        }
    }

    override func unmarkText() {
        let wasMarked = hasMarkedText()
        super.unmarkText()
        // Esc などで変換を取り消したときは textDidChange が来ないことがあるため、ここで装飾を戻す
        if wasMarked && !hasMarkedText() {
            applyMarkdownStyling()
            updateTypingAttributesForSelection()
        }
    }

    func handleTextDidChange() {
        guard !isApplyingStyles else { return }
        // 日本語 IME の変換中に textStorage の属性を変えると未確定文字列が壊れるため触らない
        guard !hasMarkedText() else { return }
        handleCommittedTextChange()
    }

    private func handleCommittedTextChange() {
        applyMarkdownStyling()
        updateTypingAttributesForSelection()
        onBodyChange?(string)
    }

    // MARK: - List Continuation & Escape

    override func insertNewline(_ sender: Any?) {
        // IME 変換中の Enter は insertText 側で確定に使われるが、念のため未確定時は通常処理へ渡す
        guard !hasMarkedText(),
              let edit = MarkdownEditorLogic.enterEdit(in: string, selectedRange: selectedRange()) else {
            super.insertNewline(sender)
            return
        }
        applyInteractiveEdit(edit)
    }

    override func cancelOperation(_ sender: Any?) {
        // IME 変換中は AppKit が IME 側へ Esc を渡すため、ここに届くのは非変換時の Esc のみ
        guard !hasMarkedText() else { return }
        onEscape?()
    }

    private func applyInteractiveEdit(_ edit: MarkdownEditorLogic.TextEdit) {
        guard let storage = textStorage else { return }
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        storage.replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        setSelectedRange(NSRange(location: edit.selectedLocation, length: 0))
        updateTypingAttributesForSelection()
    }

    // MARK: - Checkbox Click & Link Open (TextKit 2 Hit Testing)

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHoverCursor(for: event)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        updateHoverCursor(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        if !hasMarkedText(),
           let offset = characterOffset(at: convert(event.locationInWindow, from: nil)) {
            if let edit = MarkdownEditorLogic.toggleCheckbox(in: currentRuns, at: offset) {
                applyInteractiveEdit(edit)
                return
            }
            if event.modifierFlags.contains(.command),
               let linkRun = linkRun(at: offset),
               let url = MarkdownStyler.linkURL(for: linkRun, in: string) {
                NSWorkspace.shared.open(url)
                return
            }
        }
        super.mouseDown(with: event)
    }

    private func updateHoverCursor(for event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), let offset = characterOffset(at: point) else { return }
        let overCheckbox = MarkdownEditorLogic.toggleCheckbox(in: currentRuns, at: offset) != nil
        let overCommandLink = event.modifierFlags.contains(.command) && linkRun(at: offset) != nil
        if overCheckbox || overCommandLink {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.iBeam.set()
        }
    }

    private func linkRun(at utf16Offset: Int) -> MarkdownStyleRun? {
        currentRuns.first {
            $0.kind == .link && utf16Offset >= $0.range.location && utf16Offset < NSMaxRange($0.range)
        }
    }

    /// TextKit 2 の `NSTextLayoutManager` だけでビュー座標から UTF-16 文字位置を求める。
    func characterOffset(at viewPoint: NSPoint) -> Int? {
        guard let layoutManager = textLayoutManager,
              let contentManager = layoutManager.textContentManager else { return nil }
        let containerPoint = NSPoint(
            x: viewPoint.x - textContainerOrigin.x,
            y: viewPoint.y - textContainerOrigin.y
        )
        // TextKit 2 は編集直後にレイアウトを遅延させるため、先頭からクリック位置まで確定させて
        // 見出しや折り返しを含む行の Y 座標が推定値でずれないようにする
        let hitBounds = CGRect(x: 0, y: 0, width: max(bounds.width, 100), height: max(0, containerPoint.y) + 40)
        layoutManager.ensureLayout(for: hitBounds)
        guard let fragment = layoutManager.textLayoutFragment(for: containerPoint) else { return nil }
        let fragmentOrigin = fragment.layoutFragmentFrame.origin
        let localPoint = NSPoint(
            x: containerPoint.x - fragmentOrigin.x,
            y: containerPoint.y - fragmentOrigin.y
        )
        for lineFragment in fragment.textLineFragments {
            guard lineFragment.typographicBounds.contains(localPoint) else { continue }
            let lineLocal = NSPoint(
                x: localPoint.x - lineFragment.typographicBounds.minX,
                y: localPoint.y - lineFragment.typographicBounds.minY
            )
            let charIndex = lineFragment.characterIndex(for: lineLocal)
            guard charIndex != NSNotFound else { continue }
            let fragmentOffset = contentManager.offset(
                from: contentManager.documentRange.location,
                to: fragment.rangeInElement.location
            )
            return fragmentOffset + charIndex
        }
        return nil
    }

    // MARK: - Markdown Styling

    func applyMarkdownStyling() {
        guard !hasMarkedText(), let storage = textStorage else { return }
        let text = string
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let runs = MarkdownStyler.style(text)
        currentRuns = runs

        guard fullRange.length > 0 else {
            typingAttributes = Self.baseAttributes
            return
        }

        let applyBlock = {
            storage.setAttributes(Self.baseAttributes, range: fullRange)

            // 1. ブロック要素（見出し・コードブロック・引用・チェックボックスの完了行）を先に当てる
            for run in runs {
                guard NSMaxRange(run.range) <= fullRange.length else { continue }
                switch run.kind {
                case let .heading(level):
                    storage.addAttributes([
                        .font: Self.headingFont(for: level),
                        .foregroundColor: NSColor.labelColor,
                    ], range: run.range)
                case .codeBlock:
                    storage.addAttributes([
                        .font: Self.codeBlockFont,
                        .foregroundColor: NSColor.labelColor,
                        .backgroundColor: NSColor.labelColor.withAlphaComponent(0.055),
                    ], range: run.range)
                case .quote:
                    storage.addAttributes([
                        .foregroundColor: NSColor.secondaryLabelColor,
                    ], range: run.range)
                case .listMarker:
                    storage.addAttributes([
                        .foregroundColor: NSColor.secondaryLabelColor,
                    ], range: run.range)
                case let .checkbox(checked):
                    let boxColor = checked ? Self.checkedMossColor : NSColor.secondaryLabelColor
                    storage.addAttributes([
                        .font: Self.checkboxFont,
                        .foregroundColor: boxColor,
                    ], range: run.range)
                    if checked {
                        let lineRange = Self.trimmedLineRange(in: nsText, containing: run.range)
                        var restStart = NSMaxRange(run.range)
                        // `[x]` と本文の間の空白には取り消し線を掛けない
                        while restStart < NSMaxRange(lineRange) && nsText.character(at: restStart) == 0x20 {
                            restStart += 1
                        }
                        if restStart < NSMaxRange(lineRange) {
                            let restRange = NSRange(location: restStart, length: NSMaxRange(lineRange) - restStart)
                            storage.addAttributes([
                                .foregroundColor: NSColor.secondaryLabelColor,
                                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                .strikethroughColor: NSColor.tertiaryLabelColor,
                            ], range: restRange)
                        }
                    }
                default:
                    break
                }
            }

            // 2. インライン要素（太字・斜体・インラインコード・リンク）を重ねる
            for run in runs {
                guard NSMaxRange(run.range) <= fullRange.length else { continue }
                switch run.kind {
                case .bold:
                    Self.addFontTrait(.boldFontMask, in: run.range, storage: storage)
                case .italic:
                    Self.addFontTrait(.italicFontMask, in: run.range, storage: storage)
                    // ヒラギノ等には真の斜体がないため、日本語でも斜体が視認できるようわずかに傾ける
                    storage.addAttribute(.obliqueness, value: 0.14 as NSNumber, range: run.range)
                case .inlineCode:
                    storage.addAttributes([
                        .font: Self.codeFont,
                        .foregroundColor: NSColor.labelColor,
                        .backgroundColor: NSColor.labelColor.withAlphaComponent(0.075),
                    ], range: run.range)
                case .link:
                    storage.addAttributes([
                        .foregroundColor: NSColor.linkColor,
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                    ], range: run.range)
                default:
                    break
                }
            }

            // 3. Markdown 記号は残したまま薄く見せる（リンク記号の下線も外す）
            for run in runs {
                for syntaxRange in run.syntaxRanges where NSMaxRange(syntaxRange) <= fullRange.length {
                    storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: syntaxRange)
                    if run.kind == .link {
                        storage.removeAttribute(.underlineStyle, range: syntaxRange)
                    }
                    if case let .heading(level) = run.kind {
                        storage.addAttribute(.font, value: NSFont.systemFont(ofSize: Self.headingFontSize(for: level), weight: .regular), range: syntaxRange)
                    }
                }
            }
        }

        isApplyingStyles = true
        if let contentStorage = textContentStorage {
            contentStorage.performEditingTransaction(applyBlock)
        } else {
            storage.beginEditing()
            applyBlock()
            storage.endEditing()
        }
        isApplyingStyles = false
    }

    func updateTypingAttributesForSelection() {
        guard !hasMarkedText() else { return }
        let loc = selectedRange().location
        var attrs = Self.baseAttributes
        // 見出し行の中で入力・IME 変換するときに見出しの大きさのまま打てるようにする
        for run in currentRuns {
            if case let .heading(level) = run.kind,
               loc >= run.range.location && loc <= NSMaxRange(run.range) {
                attrs[.font] = Self.headingFont(for: level)
                break
            }
        }
        typingAttributes = attrs
    }

    private static func headingFontSize(for level: Int) -> CGFloat {
        switch level {
        case 1: 22
        case 2: 18
        case 3: 16
        default: 14.5
        }
    }

    private static func headingFont(for level: Int) -> NSFont {
        let weight: NSFont.Weight = level <= 2 ? .bold : .semibold
        return NSFont.systemFont(ofSize: headingFontSize(for: level), weight: weight)
    }

    private static func addFontTrait(_ trait: NSFontTraitMask, in range: NSRange, storage: NSTextStorage) {
        storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let current = (value as? NSFont) ?? baseFont
            let converted = NSFontManager.shared.convert(current, toHaveTrait: trait)
            storage.addAttribute(.font, value: converted, range: subrange)
        }
    }

    private static func trimmedLineRange(in nsText: NSString, containing range: NSRange) -> NSRange {
        let raw = nsText.lineRange(for: range)
        var end = NSMaxRange(raw)
        while end > raw.location {
            let ch = nsText.character(at: end - 1)
            if ch == 0x0A || ch == 0x0D {
                end -= 1
            } else {
                break
            }
        }
        return NSRange(location: raw.location, length: end - raw.location)
    }
}

/// `NoteTextView` を SwiftUI のパネル内へ組み込むブリッジ。
struct MarkdownEditorRepresentable: NSViewRepresentable {
    let noteID: UUID?
    let body: String
    let syncVersion: Int
    let focusToken: Int
    let onBodyChange: (String) -> Void
    let onEscape: () -> Void
    let onTextViewReady: (NoteTextView) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = NoteTextView.makeTextKit2()
        textView.delegate = context.coordinator
        textView.onBodyChange = onBodyChange
        textView.onEscape = onEscape
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = textView

        context.coordinator.textView = textView
        context.coordinator.loadedNoteID = noteID
        context.coordinator.loadedSyncVersion = syncVersion
        context.coordinator.lastFocusToken = focusToken
        textView.loadDocument(body)
        onTextViewReady(textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = context.coordinator.textView else { return }
        textView.onBodyChange = onBodyChange
        textView.onEscape = onEscape

        // メモ切り替え・削除復元など外部要因のときだけ本文を差し替え、入力中のカーソルや Undo を壊さない
        let noteChanged = context.coordinator.loadedNoteID != noteID
        let forcedSync = context.coordinator.loadedSyncVersion != syncVersion
        if noteChanged || forcedSync {
            context.coordinator.loadedNoteID = noteID
            context.coordinator.loadedSyncVersion = syncVersion
            textView.loadDocument(body)
        }

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            textView.window?.makeFirstResponder(textView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var textView: NoteTextView?
        var loadedNoteID: UUID?
        var loadedSyncVersion = -1
        var lastFocusToken = -1

        func textDidChange(_ notification: Notification) {
            textView?.handleTextDidChange()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            textView?.updateTypingAttributesForSelection()
        }
    }
}
