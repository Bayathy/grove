import AppKit
import GroveHubCore
import GroveKit
import SwiftUI

enum DashboardWindow {
    static let id = "dashboard"
}

/// Grove ダッシュボード画面。
/// システム設定に近い落ち着いた密度で、アップデート・各ツールの状態・全ショートカット・Grove 自身の設定を一画面に収める。
struct DashboardView: View {
    @Bindable var model: HubModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                updateHeaderCard
                toolsSection
                shortcutsSection
                generalSection
            }
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 680, minHeight: 520)
        .onAppear {
            model.onDashboardOpen()
        }
        .onDisappear {
            model.recordingSession.stop()
        }
    }

    // MARK: - Update Header

    private var updateHeaderCard: some View {
        GroupedCard {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Grove")
                        .font(.headline)
                    Text("v\(model.currentVersion)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                updateStatusView

                Button("アップデートを確認") {
                    model.checkForUpdates(manual: true)
                }
                .controlSize(.small)
                .disabled(model.updateState.isBusy)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
    }

    @ViewBuilder
    private var updateStatusView: some View {
        switch model.updateState {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("確認中…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .upToDate:
            Label("最新です", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .available(let release):
            HStack(spacing: 8) {
                Label("v\(release.versionString)", systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.blue)
                Button("ダウンロードしてインストール") {
                    model.downloadAndInstallLatest()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        case .downloading(let version):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("v\(version) をダウンロード中…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .verifying:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("SHA-256 を検証中…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .openedInstaller:
            Label("インストーラを開きました", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(1)
        }
    }

    // MARK: - Tools

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("ツール")
            GroupedCard {
                VStack(spacing: 0) {
                    ForEach(Array(model.toolEntries.enumerated()), id: \.element.id) { index, entry in
                        ToolRow(entry: entry, model: model)
                        if index < model.toolEntries.count - 1 {
                            Divider().padding(.leading, 50)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Shortcuts

    private var shortcutsSection: some View {
        let installedEntries = model.toolEntries.filter(\.isInstalled)
        let rows: [(entry: ToolEntry, action: HotKeyAction)] = installedEntries.flatMap { entry in
            entry.tool.actions.map { (entry, $0) }
        }

        return VStack(alignment: .leading, spacing: 6) {
            SectionTitle("ショートカット")
            GroupedCard {
                HStack(spacing: 8) {
                    Text("macOS のスクリーンショット")
                        .font(.callout)
                    Spacer(minLength: 8)
                    Text(model.isSystemScreenshotEnabled ? "有効" : "無効")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if model.isSystemScreenshotEnabled {
                        Button("設定を開く") {
                            model.openSystemScreenshotSettings()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            GroupedCard {
                if rows.isEmpty {
                    Text("インストール済みのツールがありません")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                } else {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Text("ツール")
                                .frame(width: 118, alignment: .leading)
                            Text("操作")
                                .frame(width: 152, alignment: .leading)
                            Text("キー")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)

                        Divider()

                        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                            ShortcutRow(entry: row.entry, action: row.action, model: model)
                            if index < rows.count - 1 {
                                Divider().padding(.leading, 12)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - General Settings

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("一般")
            GroupedCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        LaunchAtLoginToggle()
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    Divider().padding(.leading, 12)

                    HStack {
                        Toggle("起動時にツールも起動する", isOn: $model.launchToolsOnStart)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
        }
    }
}

// MARK: - Subviews

private struct SectionTitle: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }
}

private struct GroupedCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

private struct ToolRow: View {
    let entry: ToolEntry
    let model: HubModel

    var body: some View {
        HStack(spacing: 10) {
            toolIcon
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.tool.displayName)
                        .font(.body.weight(.medium))
                        .foregroundStyle(entry.isInstalled ? .primary : .secondary)

                    if let version = entry.version, entry.isInstalled {
                        Text("v\(version)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    statusIndicator
                }

                if entry.isInstalled && (!entry.permissions.isEmpty || !entry.failedActionTitles.isEmpty) {
                    HStack(spacing: 6) {
                        ForEach(entry.permissions, id: \.key) { perm in
                            PermissionBadge(key: perm.key, granted: perm.granted) {
                                model.requestPermission(for: entry.tool, key: perm.key)
                            }
                        }

                        if !entry.failedActionTitles.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "keyboard.badge.exclamationmark")
                                Text("登録失敗: \(entry.failedActionTitles.joined(separator: "・"))")
                                    .lineLimit(1)
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.red.opacity(0.12)))
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            actionButtons
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var toolIcon: some View {
        if let icon = entry.icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
        } else {
            Image(systemName: "app.dashed")
                .font(.title2)
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        if !entry.isInstalled {
            Text("未インストール")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if entry.isRunning {
            HStack(spacing: 4) {
                Circle()
                    .fill(.green)
                    .frame(width: 7, height: 7)
                Text("起動中")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)
                Text("停止中")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if entry.isInstalled {
            HStack(spacing: 6) {
                if entry.isRunning {
                    Button("終了") {
                        model.terminateTool(entry.tool)
                    }
                } else {
                    Button("起動") {
                        model.launchTool(entry.tool)
                    }
                }
                Button("設定") {
                    model.openToolSettings(entry.tool)
                }
            }
            .controlSize(.small)
        } else {
            Button("インストール") {
                model.downloadAndInstallLatest()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(model.updateState.isBusy)
        }
    }
}

private struct PermissionBadge: View {
    let key: String
    let granted: Bool
    let onRequestPermission: () -> Void

    var body: some View {
        let title = PermissionMetadata.title(for: key)
        if granted {
            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(title)
                    .foregroundStyle(.secondary)
            }
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
        } else {
            HStack(spacing: 5) {
                HStack(spacing: 3) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("\(title) 未許可")
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.red)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.red.opacity(0.14)))

                Button("許可する") {
                    onRequestPermission()
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .tint(.red)
                .help("「\(title)」の許可を要求する")
            }
        }
    }
}

private struct ShortcutRow: View {
    let entry: ToolEntry
    let action: HotKeyAction
    let model: HubModel

    var body: some View {
        let _ = model.hotKeyRevision
        let currentKey = model.hotKeyStore.key(for: action, in: entry.tool)
        let hasConflict = currentKey.flatMap {
            model.hotKeyStore.conflict(for: $0, excluding: action, in: entry.tool)
        } != nil
        let isFailed = entry.isRunning && (entry.status?.failedActionIDs.contains(action.id) ?? false)

        HStack(alignment: .center, spacing: 10) {
            HStack(spacing: 6) {
                if let icon = entry.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 16, height: 16)
                }
                Text(entry.tool.displayName)
                    .font(.callout)
                    .foregroundStyle(hasConflict ? .red : .primary)
                    .lineLimit(1)
            }
            .frame(width: 118, alignment: .leading)

            Text(action.title)
                .font(.callout)
                .foregroundStyle(hasConflict ? .red : .primary)
                .lineLimit(1)
                .frame(width: 152, alignment: .leading)

            HotKeyRecorder(
                tool: entry.tool,
                action: action,
                store: model.hotKeyStore,
                session: model.recordingSession,
                revision: model.hotKeyRevision,
                isFailed: isFailed,
                showsLabel: false,
                inlineNote: true
            ) {
                model.notifyHotKeyEdited()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(hasConflict ? Color.red.opacity(0.06) : Color.clear)
    }
}
