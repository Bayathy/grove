import AppKit
import GroveCaptureCore
import SwiftUI

struct Inspector: View {
    @Bindable var model: EditorModel

    private var spec: Binding<BeautifySpec> { $model.styledSpec }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Toggle(isOn: $model.isStyled) {
                    Text("背景と装飾").font(.headline)
                }
                .toggleStyle(.switch)

                Group {
                    section("背景") { backgroundGrid }
                    section("余白") { slider(spec.padding, in: 0...160, format: { "\(Int($0))" }) }
                    section("角丸") { slider(spec.cornerRadius, in: 0...40, format: { "\(Int($0))" }) }
                    section("影") { slider(spec.shadow, in: 0...1, format: { "\(Int($0 * 100))%" }) }
                    section("比率") { aspectGrid }
                    Toggle("ウィンドウ枠", isOn: spec.windowChrome)
                }
                .disabled(!model.isStyled)
                .opacity(model.isStyled ? 1 : 0.45)
                .animation(.easeOut(duration: 0.15), value: model.isStyled)
            }
            .padding(18)
        }
        .background(.background.secondary)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func slider(_ value: Binding<Double>, in range: ClosedRange<Double>, format: @escaping (Double) -> String) -> some View {
        HStack {
            Slider(value: value, in: range)
            Text(format(value.wrappedValue))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
    }

    private var backgroundGrid: some View {
        let columns = Array(repeating: GridItem(.fixed(44), spacing: 8), count: 5)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            Swatch(isSelected: spec.wrappedValue.background == .transparent, help: "なし") {
                Image(systemName: "circle.slash").foregroundStyle(.secondary)
            } action: { spec.wrappedValue.background = .transparent }

            Swatch(isSelected: spec.wrappedValue.background == .blurredImage, help: "画像をぼかす") {
                Image(nsImage: model.swatchImage)
                    .resizable().aspectRatio(contentMode: .fill).blur(radius: 4)
            } action: { spec.wrappedValue.background = .blurredImage }

            ForEach(BackgroundGradient.presets, id: \.self) { gradient in
                Swatch(isSelected: spec.wrappedValue.background == .gradient(gradient), help: nil) {
                    LinearGradient(
                        colors: [Color(cgColor: gradient.from.cgColor), Color(cgColor: gradient.to.cgColor)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                } action: { spec.wrappedValue.background = .gradient(gradient) }
            }

            ColorPicker("", selection: solidColor, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 44, height: 44)
        }
    }

    private var solidColor: Binding<Color> {
        Binding(
            get: {
                if case .solid(let c) = spec.wrappedValue.background { return Color(cgColor: c.cgColor) }
                return .white
            },
            set: { newValue in
                guard let c = NSColor(newValue).usingColorSpace(.sRGB) else { return }
                spec.wrappedValue.background = .solid(RGBA(c.redComponent, c.greenComponent, c.blueComponent))
            }
        )
    }

    private var aspectGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(AspectRatio.allCases) { aspect in
                let selected = spec.wrappedValue.aspect == aspect
                Button { spec.wrappedValue.aspect = aspect } label: {
                    Text(aspect.label)
                        .font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                        )
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct Swatch<Content: View>: View {
    let isSelected: Bool
    let help: String?
    @ViewBuilder let content: () -> Content
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            content()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 1))
                .padding(2)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .help(help ?? "")
    }
}
