import GroveCaptureCore
import Foundation

/// UserDefaults のキーと既定値。SwiftUI からは @AppStorage で同じキーを使う。
enum PrefKey {
    static let saveDirectory = "saveDirectory"
    static let fileNamePattern = "fileNamePattern"
    static let afterCapture = "afterCapture"
    static let playSound = "playSound"
    static let showCursor = "recordShowCursor"
    static let highlightClicks = "recordHighlightClicks"
    static let recordMicrophone = "recordMicrophone"
    static let recordSystemAudio = "recordSystemAudio"
    static let recordFPS = "recordFPS"
    static let lastSpec = "lastBeautifySpec"
}

enum AfterCaptureAction: String, CaseIterable, Identifiable {
    case showOverlay, copy, save, copyAndSave
    var id: Self { self }
    var label: String {
        switch self {
        case .showOverlay: "クイックアクセスを表示"
        case .copy: "クリップボードにコピー"
        case .save: "ファイルに保存"
        case .copyAndSave: "コピーして保存"
        }
    }
}

enum Preferences {
    private static var defaults: UserDefaults { .standard }

    static func registerDefaults() {
        defaults.register(defaults: [
            PrefKey.fileNamePattern: FileNaming.defaultPattern,
            PrefKey.afterCapture: AfterCaptureAction.showOverlay.rawValue,
            PrefKey.playSound: true,
            PrefKey.showCursor: true,
            PrefKey.highlightClicks: true,
            PrefKey.recordMicrophone: false,
            PrefKey.recordSystemAudio: false,
            PrefKey.recordFPS: 60,
        ])
    }

    static var saveDirectory: URL {
        if let path = defaults.string(forKey: PrefKey.saveDirectory), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    static var fileNamePattern: String { defaults.string(forKey: PrefKey.fileNamePattern) ?? FileNaming.defaultPattern }

    /// 設定のパターンで保存用のファイル名を作る。
    static func fileName(kind: String, ext: String, date: Date = .now) -> String {
        FileNaming.name(pattern: fileNamePattern, date: date, kind: kind, ext: ext)
    }

    static var afterCapture: AfterCaptureAction {
        AfterCaptureAction(rawValue: defaults.string(forKey: PrefKey.afterCapture) ?? "") ?? .showOverlay
    }
    static var playSound: Bool { defaults.bool(forKey: PrefKey.playSound) }
    static var showCursor: Bool { defaults.bool(forKey: PrefKey.showCursor) }
    static var highlightClicks: Bool { defaults.bool(forKey: PrefKey.highlightClicks) }
    static var recordMicrophone: Bool { defaults.bool(forKey: PrefKey.recordMicrophone) }
    static var recordSystemAudio: Bool { defaults.bool(forKey: PrefKey.recordSystemAudio) }
    static var recordFPS: Int { max(15, min(120, defaults.integer(forKey: PrefKey.recordFPS))) }

    /// エディタで最後に使った美化設定を次回の初期値にする。
    static var lastSpec: BeautifySpec {
        get {
            guard let data = defaults.data(forKey: PrefKey.lastSpec),
                  let spec = try? JSONDecoder().decode(BeautifySpec.self, from: data) else {
                return BeautifySpec()
            }
            return spec
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: PrefKey.lastSpec) }
    }
}
