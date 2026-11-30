import ServiceManagement
import SwiftUI

/// 「ログイン時に起動」の切り替え。状態は UserDefaults ではなく SMAppService を正とする。
public struct LaunchAtLoginToggle: View {
    @State private var enabled = SMAppService.mainApp.status == .enabled

    public init() {}

    public var body: some View {
        Toggle("ログイン時に起動", isOn: $enabled)
            .onChange(of: enabled) { _, newValue in
                do {
                    if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {
                    enabled = SMAppService.mainApp.status == .enabled
                }
            }
    }
}
