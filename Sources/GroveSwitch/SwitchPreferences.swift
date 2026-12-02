import Foundation
import Observation

/// Grove Switch の設定（現在のスペースのみ表示・除外アプリ一覧）。
@MainActor @Observable
final class SwitchPreferences {
    nonisolated static let currentSpaceOnlyKey = "switchCurrentSpaceOnly"
    nonisolated static let excludedBundleIDsKey = "switchExcludedBundleIDs"

    private let defaults: UserDefaults

    var currentSpaceOnly: Bool {
        didSet {
            defaults.set(currentSpaceOnly, forKey: Self.currentSpaceOnlyKey)
        }
    }

    var excludedBundleIDs: [String] {
        didSet {
            defaults.set(excludedBundleIDs, forKey: Self.excludedBundleIDsKey)
        }
    }

    var excludedSet: Set<String> {
        Set(excludedBundleIDs)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Self.currentSpaceOnlyKey: false,
            Self.excludedBundleIDsKey: [String](),
        ])
        self.currentSpaceOnly = defaults.bool(forKey: Self.currentSpaceOnlyKey)
        self.excludedBundleIDs = defaults.stringArray(forKey: Self.excludedBundleIDsKey) ?? []
    }

    func addExcluded(bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !excludedBundleIDs.contains(trimmed) else { return }
        excludedBundleIDs.append(trimmed)
    }

    func removeExcluded(bundleID: String) {
        excludedBundleIDs.removeAll { $0 == bundleID }
    }
}
