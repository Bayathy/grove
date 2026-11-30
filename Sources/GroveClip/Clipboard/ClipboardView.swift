import AppKit
import SwiftUI

struct ClipboardView: View {
    let store: ClipboardStore
    @Bindable var state: ClipboardViewState
    let onPaste: (ClipEntry, Bool) -> Void
    let onCopy: (ClipEntry) -> Void
    let onClose: () -> Void

    @FocusState private var searchFocused: Bool

    /// 絞り込み結果。履歴は最大でも数百件なので、毎回の線形走査で十分速い。
    private var results: [ClipEntry] {
        let q = state.query.trimmingCharacters(in: .whitespaces)
        return store.entries.filter { entry in
            switch state.filter {
            case .all: true
            case .pinned: entry.pinned
            case .text: entry.kind == .text
            case .link: entry.kind == .link
            case .image: entry.kind == .image
            case .files: entry.kind == .files
            }
        }
        .filter { q.isEmpty || $0.searchable.localizedCaseInsensitiveContains(q) || ($0.sourceName ?? "").localizedCaseInsensitiveContains(q) }
        // ピン留めを上に
        .sorted { $0.pinned && !$1.pinned }
    }

    private func selected(in list: [ClipEntry]) -> ClipEntry? {
        list.first { $0.id == state.selectedID } ?? list.first
    }

    var body: some View {
        let list = results
        let current = selected(in: list)
        VStack(spacing: 0) {
            header(selected: current)
            Divider()
            HStack(spacing: 0) {
                listView(list, selected: current)
                    .frame(width: 330)
                Divider()
                ClipPreview(entry: current, store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .background(keyboardShortcuts(list, selected: current))
        .onChange(of: state.focusToken, initial: true) { searchFocused = true }
        .onChange(of: state.query) { state.selectedID = nil }
        .onChange(of: state.filter) { state.selectedID = nil }
    }

    private func header(selected: ClipEntry?) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("検索", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($searchFocused)
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.escape) { onClose(); return .handled }
                    .onKeyPress(.return, phases: .down) { press in
                        guard let entry = selected else { return .handled }
                        onPaste(entry, press.modifiers.contains(.shift))
                        return .handled
                    }
                if !store.isRecording {
                    Image(systemName: "pause.circle.fill")
                        .foregroundStyle(.orange)
                        .help("記録を停止中")
                }
            }
            HStack(spacing: 6) {
                ForEach(ClipboardViewState.Filter.allCases) { filter in
                    FilterChip(filter: filter, isSelected: state.filter == filter) { state.filter = filter }
                }
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private func listView(_ list: [ClipEntry], selected: ClipEntry?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                        ClipRow(entry: entry, index: index, isSelected: entry.id == selected?.id, store: store)
                            .id(entry.id)
                            .onTapGesture(count: 2) { onPaste(entry, false) }
                            .onTapGesture { state.selectedID = entry.id }
                            .contextMenu {
                                Button("貼り付け") { onPaste(entry, false) }
                                Button("コピー") { onCopy(entry) }
                                Button(entry.pinned ? "ピン留めを外す" : "ピン留め") { store.togglePin(entry.id) }
                                Divider()
                                Button("削除", role: .destructive) { store.remove(entry.id) }
                            }
                            .onDrag { dragProvider(for: entry) }
                    }
                }
                .padding(8)
            }
            .overlay {
                if list.isEmpty {
                    ContentUnavailableView(
                        state.query.isEmpty ? "履歴はありません" : "一致する項目はありません",
                        systemImage: state.query.isEmpty ? "clipboard" : "magnifyingglass"
                    )
                }
            }
            .onChange(of: state.selectedID) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) }
            }
        }
    }

    private func move(_ delta: Int) {
        let list = results
        guard !list.isEmpty else { return }
        let current = list.firstIndex { $0.id == selected(in: list)?.id } ?? 0
        let next = min(max(0, current + delta), list.count - 1)
        state.selectedID = list[next].id
    }

    /// 修飾キー付きのショートカット。見えないボタンに割り当て、パネルのキーイベントで発火させる。
    private func keyboardShortcuts(_ list: [ClipEntry], selected: ClipEntry?) -> some View {
        Group {
            ForEach(0..<min(9, list.count), id: \.self) { i in
                Button("") { onPaste(list[i], false) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
            Button("") { if let selected { onCopy(selected) } }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("") { if let selected { store.togglePin(selected.id) } }
                .keyboardShortcut("p", modifiers: .command)
            Button("") { if let selected { store.remove(selected.id) } }
                .keyboardShortcut(.delete, modifiers: .command)
        }
        .opacity(0)
        .allowsHitTesting(false)
    }

    private func dragProvider(for entry: ClipEntry) -> NSItemProvider {
        switch entry.kind {
        case .text, .link:
            return NSItemProvider(object: (entry.text ?? "") as NSString)
        case .image:
            return entry.imageFile.flatMap { NSItemProvider(contentsOf: ClipboardStore.imageURL($0)) } ?? NSItemProvider()
        case .files:
            return entry.filePaths?.first.flatMap { NSItemProvider(contentsOf: URL(fileURLWithPath: $0)) } ?? NSItemProvider()
        }
    }
}

private struct FilterChip: View {
    let filter: ClipboardViewState.Filter
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(filter.label, systemImage: filter.symbol)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(isSelected ? Color.accentColor : Color.primary.opacity(0.07)))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ClipRow: View {
    let entry: ClipEntry
    let index: Int
    let isSelected: Bool
    let store: ClipboardStore

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    if entry.pinned { Image(systemName: "pin.fill").font(.system(size: 9)) }
                    if let source = entry.sourceName { Text(source) }
                    Text(entry.date, format: .relative(presentation: .named))
                }
                .font(.system(size: 11))
                .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(isSelected ? Color.white.opacity(0.75) : Color.secondary.opacity(0.7))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isSelected ? Color.accentColor : .clear))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch entry.kind {
        case .image:
            if let image = store.listThumbnail(for: entry) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                symbol("photo")
            }
        case .files:
            if let path = entry.filePaths?.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .frame(width: 32, height: 32)
            } else {
                symbol("doc")
            }
        case .link:
            symbol("link")
        case .text:
            symbol(entry.text.map { $0.count > 200 } == true ? "doc.plaintext" : "text.alignleft")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .medium))
            .frame(width: 34, height: 34)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.white.opacity(0.2) : Color.primary.opacity(0.07))
            )
    }
}

private struct ClipPreview: View {
    let entry: ClipEntry?
    let store: ClipboardStore
    @State private var image: NSImage?

    var body: some View {
        if let entry {
            VStack(spacing: 0) {
                content(entry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                footer(entry)
            }
            .task(id: entry.id) {
                image = nil
                guard entry.kind == .image, let cg = await ClipboardStore.previewImage(for: entry, maxPixel: 1400) else { return }
                image = NSImage(cgImage: cg, size: .zero)
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder private func content(_ entry: ClipEntry) -> some View {
        switch entry.kind {
        case .text, .link:
            ScrollView {
                // 非常に長い文字列はプレビューだけ切り詰めて、レイアウトのコストを抑える
                Text(String((entry.text ?? "").prefix(20_000)))
                    .font(.system(size: 13, design: entry.kind == .link ? .default : .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        case .image:
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    .padding(20)
            } else {
                ProgressView().controlSize(.small)
            }
        case .files:
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(entry.filePaths ?? [], id: \.self) { path in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                .resizable().frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text((path as NSString).lastPathComponent).font(.system(size: 13, weight: .medium))
                                Text((path as NSString).deletingLastPathComponent.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
    }

    private func footer(_ entry: ClipEntry) -> some View {
        HStack(spacing: 8) {
            if let bundleID = entry.sourceBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 16, height: 16)
            }
            Text(entry.sourceName ?? "不明なアプリ")
            Spacer()
            Text(detail(entry)).monospacedDigit()
            Text(entry.date, format: .dateTime.month().day().hour().minute())
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func detail(_ entry: ClipEntry) -> String {
        switch entry.kind {
        case .text, .link:
            let text = entry.text ?? ""
            return "\(text.count) 文字 · \(text.split(whereSeparator: \.isNewline).count) 行"
        case .image:
            return entry.imageSize.map { "\(Int($0.width)) × \(Int($0.height))" } ?? ""
        case .files:
            return "\(entry.filePaths?.count ?? 0) 項目"
        }
    }
}
