import AppKit
import GroveSwitchCore
import SwiftUI

struct SwitcherPanelView: View {
    let controller: SwitcherController

    var body: some View {
        Group {
            if !controller.missingPermissions.isEmpty {
                MissingPermissionsView(
                    permissions: controller.missingPermissions,
                    onOpenSettings: { controller.openPermissionSettings($0) }
                )
            } else if controller.state.entries.isEmpty {
                EmptyWindowsView()
            } else {
                WindowGridView(controller: controller)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct WindowGridView: View {
    let controller: SwitcherController

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.fixed(SwitcherLayout.cardWidth), spacing: SwitcherLayout.gridSpacing),
            count: max(1, controller.currentColumns)
        )
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: gridColumns, spacing: SwitcherLayout.gridSpacing) {
                    ForEach(Array(controller.state.entries.enumerated()), id: \.element.windowID) { index, entry in
                        WindowCardView(
                            entry: entry,
                            thumbnail: controller.thumbnailCache.image(for: entry.windowID),
                            appIcon: controller.thumbnailCache.appIcon(for: entry),
                            isSelected: controller.state.selection == index
                        )
                        .id(entry.windowID)
                        .onHover { hovering in
                            if hovering {
                                controller.handleHover(index: index)
                            }
                        }
                        .onTapGesture {
                            controller.handleClick(index: index)
                        }
                    }
                }
                .padding(SwitcherLayout.panelPadding)
            }
            .onChange(of: controller.state.selection) { _, _ in
                guard let selectedID = controller.state.selectedEntry?.windowID else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(selectedID)
                }
            }
        }
    }
}

private struct WindowCardView: View {
    let entry: WindowEntry
    let thumbnail: CGImage?
    let appIcon: NSImage?
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                appIconView(size: 18)
                Text(entry.displayTitle)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if entry.isMinimized {
                    Image(systemName: "minus.square")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else if entry.isHidden {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 20)

            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.06))

                if let thumbnail {
                    Image(decorative: thumbnail, scale: 2.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .padding(3)
                } else {
                    appIconView(size: 44)
                        .opacity(0.9)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // 最小化・非表示ウィンドウは中身を薄く見せつつ、選択枠の視認性は保つ
        .opacity(entry.isDimmed ? 0.52 : 1.0)
        .padding(8)
        .frame(width: SwitcherLayout.cardWidth, height: SwitcherLayout.cardHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor : Color.primary.opacity(0.08),
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func appIconView(size: CGFloat) -> some View {
        if let appIcon {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "macwindow")
                .font(.system(size: size * 0.7))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

private struct MissingPermissionsView: View {
    let permissions: [SwitchPermission]
    let onOpenSettings: (SwitchPermission) -> Void

    var body: some View {
        VStack(spacing: 12) {
            ForEach(permissions) { permission in
                HStack(spacing: 10) {
                    Image(systemName: permission.systemImage)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                    Text(permission.title)
                        .font(.system(size: 13.5, weight: .medium))
                    Spacer(minLength: 12)
                    Button("システム設定を開く") {
                        onOpenSettings(permission)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
    }
}

private struct EmptyWindowsView: View {
    var body: some View {
        Text("開いているウィンドウがありません")
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .padding(20)
    }
}
