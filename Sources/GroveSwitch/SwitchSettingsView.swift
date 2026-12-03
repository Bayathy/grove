import AppKit
import GroveKit
import SwiftUI
import UniformTypeIdentifiers

struct SwitchSettingsView: View {
    @Bindable var preferences: SwitchPreferences
    let onPermissionsChanged: () -> Void

    @State private var hasAccessibility = SwitchPermission.hasAccessibility()
    @State private var hasScreenRecording = SwitchPermission.hasScreenRecording()

    var body: some View {
        Form {
            Section {
                LaunchAtLoginToggle()
                HotKeyRecorder(action: .switchWindows)
                Toggle("現在のスペースのみ", isOn: $preferences.currentSpaceOnly)
            }

            Section("権限") {
                permissionRow(.accessibility, granted: hasAccessibility)
                permissionRow(.screenRecording, granted: hasScreenRecording)
            }

            Section("除外するアプリ") {
                if preferences.excludedBundleIDs.isEmpty {
                    Text("なし")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(preferences.excludedBundleIDs, id: \.self) { bundleID in
                        ExcludedAppRow(bundleID: bundleID) {
                            preferences.removeExcluded(bundleID: bundleID)
                        }
                    }
                }

                Menu("アプリを追加") {
                    let candidates = runningAppCandidates()
                    ForEach(candidates, id: \.bundleID) { app in
                        Button(app.name) {
                            preferences.addExcluded(bundleID: app.bundleID)
                        }
                    }
                    if !candidates.isEmpty {
                        Divider()
                    }
                    Button("アプリを選択…") {
                        pickApplication()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .scenePadding()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    @ViewBuilder
    private func permissionRow(_ permission: SwitchPermission, granted: Bool) -> some View {
        LabeledContent(permission.title) {
            if granted {
                Label("許可済み", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("システム設定を開く") {
                    Task {
                        await SwitchPermission.request(permission)
                        refreshPermissions()
                    }
                }
            }
        }
    }

    private func refreshPermissions() {
        hasAccessibility = SwitchPermission.hasAccessibility()
        hasScreenRecording = SwitchPermission.hasScreenRecording()
        onPermissionsChanged()
    }

    private func runningAppCandidates() -> [(bundleID: String, name: String)] {
        let excluded = preferences.excludedSet
        let ownBundleID = Bundle.main.bundleIdentifier
        var seen: Set<String> = []
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (String, String)? in
                guard let bundleID = app.bundleIdentifier,
                      bundleID != ownBundleID,
                      !excluded.contains(bundleID),
                      seen.insert(bundleID).inserted else { return nil }
                return (bundleID, app.localizedName ?? bundleID)
            }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    private func pickApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let bundleID = Bundle(url: url)?.bundleIdentifier {
                preferences.addExcluded(bundleID: bundleID)
            }
        }
    }
}

private struct ExcludedAppRow: View {
    let bundleID: String
    let onRemove: () -> Void

    var body: some View {
        let info = resolveAppInfo(bundleID: bundleID)
        HStack(spacing: 8) {
            if let icon = info.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 18, height: 18)
            }
            Text(info.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button(role: .destructive, action: onRemove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("除外を解除")
        }
    }

    private func resolveAppInfo(bundleID: String) -> (name: String, icon: NSImage?) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return (bundleID, nil)
        }
        let bundle = Bundle(url: url)
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        return (name, icon)
    }
}
