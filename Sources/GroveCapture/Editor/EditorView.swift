import AppKit
import GroveCaptureCore
import SwiftUI

struct EditorView: View {
    @Bindable var model: EditorModel
    let onCopy: () -> Void
    let onSave: () -> Void
    let onSaveAs: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                EditorToolbar(model: model)
                Divider()
                CanvasRepresentable(model: model, document: model.document, tool: model.tool, selectedID: model.selectedID)
                    .background(Color(nsColor: .underPageBackgroundColor))
                    .overlay(alignment: .bottom) {
                        if let toast = model.toast {
                            Label(toast, systemImage: "checkmark.circle.fill")
                                .font(.callout.weight(.medium))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(.regularMaterial, in: Capsule())
                                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                                .padding(.bottom, 16)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                Divider()
                bottomBar
            }
            Divider()
            Inspector(model: model)
                .frame(width: 268)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            DragHandle(model: model)
            Text(sizeLabel)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            if model.document.crop != nil {
                Button("トリミングを解除") { model.setCrop(nil) }
            }
            Button("コピー", action: onCopy).keyboardShortcut("c", modifiers: .command)
            Button("保存", action: onSave).keyboardShortcut("s", modifiers: .command)
            Button("名前を付けて保存…", action: onSaveAs).keyboardShortcut("s", modifiers: [.command, .shift])
            Button("完了", action: onDone)
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var sizeLabel: String {
        let size = ShotLayout(document: model.document).canvasSize
        return "\(Int(size.width)) × \(Int(size.height))"
    }
}

/// 編集結果をそのまま他のアプリへドラッグできるつまみ。
private struct DragHandle: View {
    let model: EditorModel

    var body: some View {
        Image(systemName: "photo.on.rectangle.angled")
            .font(.system(size: 15, weight: .medium))
            .frame(width: 36, height: 30)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onDrag { model.dragProvider() }
            .onHover { inside in
                if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
            }
    }
}

struct EditorToolbar: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 14) {
            // 信号ボタンの分の余白
            Color.clear.frame(width: 64, height: 1)
            HStack(spacing: 2) {
                ForEach(EditorTool.allCases) { tool in
                    ToolButton(tool: tool, isSelected: model.tool == tool) { model.tool = tool }
                }
            }
            .padding(3)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            Divider().frame(height: 22)

            HStack(spacing: 6) {
                ForEach(EditorModel.palette, id: \.self) { color in
                    ColorDot(color: color, isSelected: model.color == color) { model.color = color }
                }
                ColorPicker("", selection: customColor, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 24)
            }

            Divider().frame(height: 22)

            HStack(spacing: 2) {
                ForEach(EditorModel.widths, id: \.self) { width in
                    Button { model.lineWidth = width } label: {
                        Circle()
                            .frame(width: 4 + width * 1.3, height: 4 + width * 1.3)
                            .frame(width: 28, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(model.lineWidth == width ? Color.accentColor.opacity(0.2) : .clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("太さ")
                }
            }

            Spacer()

            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!model.canUndo)
                .help("取り消す ⌘Z")
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!model.canRedo)
                .help("やり直す ⇧⌘Z")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(height: 52)
        .background(.bar)
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { Color(cgColor: model.color.cgColor) },
            set: { newValue in
                guard let c = NSColor(newValue).usingColorSpace(.sRGB) else { return }
                model.color = RGBA(c.redComponent, c.greenComponent, c.blueComponent)
            }
        )
    }
}

private struct ToolButton: View {
    let tool: EditorTool
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 32, height: 28)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? Color.accentColor : (hovering ? Color.primary.opacity(0.08) : .clear))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("\(tool.title)  \(tool.key.uppercased())")
    }
}

private struct ColorDot: View {
    let color: RGBA
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(cgColor: color.cgColor))
                .overlay(Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 1))
                .frame(width: 18, height: 18)
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}
