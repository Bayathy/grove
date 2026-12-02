import GroveKit
import SwiftUI

struct NoteSettingsView: View {
    let panel: NotePanelController
    @AppStorage(NotePanelController.pinByDefaultKey) private var pinByDefault = true

    var body: some View {
        Form {
            LaunchAtLoginToggle()
            Toggle("既定で前面に固定", isOn: $pinByDefault)
                .onChange(of: pinByDefault) { _, newValue in
                    panel.setPinned(newValue)
                }
            HotKeyRecorder(action: .noteToggle)
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .scenePadding()
    }
}
