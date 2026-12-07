import AppKit
import GroveNoteCore
import SwiftUI

struct NotePanelView: View {
    let store: NoteStore
    @Bindable var state: NotePanelState
    let onBodyChange: (String) -> Void
    let onEscape: () -> Void
    let onNewNote: () -> Void
    let onDeleteNote: () -> Void
    let onSelectNote: (UUID) -> Void
    let onSelectPrevious: () -> Void
    let onSelectNext: () -> Void
    let onTogglePin: () -> Void
    let onToggleSearch: () -> Void
    let onDismissSearch: () -> Void
    let onTextViewReady: (NoteTextView) -> Void

    private static let mossAccent = Color(red: 0x4E / 255, green: 0x9F / 255, blue: 0x63 / 255)

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                header
                Divider().opacity(0.6)
                MarkdownEditorRepresentable(
                    noteID: store.activeNoteID,
                    body: store.activeNote?.body ?? "",
                    syncVersion: state.syncVersion,
                    focusToken: state.focusEditorToken,
                    onBodyChange: onBodyChange,
                    onEscape: onEscape,
                    onTextViewReady: onTextViewReady
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if state.isSearchPresented {
                NoteSearchOverlay(
                    store: store,
                    state: state,
                    onSelect: onSelectNote,
                    onDismiss: onDismissSearch
                )
                .transition(.opacity)
            }
        }
        .background(.regularMaterial)
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.12), value: state.isSearchPresented)
    }

    private var header: some View {
        HStack(spacing: 4) {
            HeaderIconButton(
                systemImage: "chevron.left",
                help: "前のメモ",
                disabled: !store.canSelectPrevious,
                action: onSelectPrevious
            )
            HeaderIconButton(
                systemImage: "chevron.right",
                help: "次のメモ",
                disabled: !store.canSelectNext,
                action: onSelectNext
            )

            TitleSwitcherButton(
                title: store.activeNote?.title ?? Note.untitled,
                noteCount: store.notes.count,
                action: onToggleSearch
            )

            Spacer(minLength: 4)

            HeaderIconButton(
                systemImage: "square.and.pencil",
                help: "新規メモ",
                action: onNewNote
            )
            HeaderIconButton(
                systemImage: state.isPinned ? "pin.fill" : "pin.slash",
                help: state.isPinned ? "前面固定を解除" : "前面に固定",
                tint: state.isPinned ? Self.mossAccent : nil,
                action: onTogglePin
            )
            HeaderIconButton(
                systemImage: "trash",
                help: "メモを削除",
                disabled: store.activeNote == nil,
                action: onDeleteNote
            )
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
    }
}

private struct TitleSwitcherButton: View {
    let title: String
    let noteCount: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if noteCount > 1 {
                    Text("\(noteCount)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.07) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("メモを切り替え")
    }
}

private struct HeaderIconButton: View {
    let systemImage: String
    let help: String
    var disabled = false
    var tint: Color?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(foregroundColor)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering && !disabled ? Color.primary.opacity(0.08) : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
        .help(help)
    }

    private var foregroundColor: Color {
        if disabled { return Color.secondary.opacity(0.4) }
        return tint ?? Color.secondary
    }
}

/// ⌘P で開くメモ検索・切り替えオーバーレイ。題名と本文の両方を対象に絞り込む。
private struct NoteSearchOverlay: View {
    let store: NoteStore
    @Bindable var state: NotePanelState
    let onSelect: (UUID) -> Void
    let onDismiss: () -> Void

    @FocusState private var searchFocused: Bool

    private var results: [Note] {
        store.search(query: state.searchQuery)
    }

    private func selected(in list: [Note]) -> Note? {
        list.first { $0.id == state.selectedSearchID } ?? list.first
    }

    var body: some View {
        let list = results
        let current = selected(in: list)

        ZStack(alignment: .top) {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("メモを検索", text: $state.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($searchFocused)
                        .onKeyPress(.upArrow) { move(-1, in: list); return .handled }
                        .onKeyPress(.downArrow) { move(1, in: list); return .handled }
                        .onKeyPress(.escape) { onDismiss(); return .handled }
                        .onKeyPress(.return) {
                            if let current { onSelect(current.id) }
                            return .handled
                        }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider()

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(list) { note in
                                NoteSearchRow(
                                    note: note,
                                    isSelected: note.id == current?.id,
                                    isActive: note.id == store.activeNoteID
                                )
                                .id(note.id)
                                .onTapGesture { onSelect(note.id) }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 280)
                    .overlay {
                        if list.isEmpty {
                            ContentUnavailableView(
                                state.searchQuery.isEmpty ? "メモはありません" : "一致するメモはありません",
                                systemImage: state.searchQuery.isEmpty ? "note.text" : "magnifyingglass"
                            )
                        }
                    }
                    .onChange(of: state.selectedSearchID) { _, id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.1)) {
                            proxy.scrollTo(id)
                        }
                    }
                }
            }
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
            .padding(.horizontal, 12)
            .padding(.top, 46)
        }
        .onChange(of: state.focusSearchToken, initial: true) {
            searchFocused = true
        }
        .onChange(of: state.searchQuery) {
            state.selectedSearchID = nil
        }
    }

    private func move(_ delta: Int, in list: [Note]) {
        guard !list.isEmpty else { return }
        let currentIndex = list.firstIndex { $0.id == selected(in: list)?.id } ?? 0
        let nextIndex = min(max(0, currentIndex + delta), list.count - 1)
        state.selectedSearchID = list[nextIndex].id
    }
}

private struct NoteSearchRow: View {
    let note: Note
    let isSelected: Bool
    let isActive: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(note.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if isActive {
                        Circle()
                            .fill(isSelected ? Color.white.opacity(0.9) : Color.accentColor)
                            .frame(width: 5, height: 5)
                    }
                }
                if !note.snippet.isEmpty {
                    Text(note.snippet)
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 8)
            Text(note.updatedAt, format: .relative(presentation: .named))
                .font(.system(size: 10.5))
                .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(backgroundColor)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var backgroundColor: Color {
        if isSelected { return Color.accentColor }
        if hovering { return Color.primary.opacity(0.06) }
        return .clear
    }
}
