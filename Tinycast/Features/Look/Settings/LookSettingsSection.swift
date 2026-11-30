import SwiftUI

/// Look's section in Settings › AI: opt-in switch plus System Settings link for Screen Recording.
struct LookSettingsSection: View {
    @Environment(AppCore.self) private var core

    var body: some View {
        let settings = core.lookSettings
        Section {
            Toggle(isOn: Binding(
                get: { settings.isEnabled },
                set: { enabled in
                    if let mainApp = core.mainApp {
                        settings.isEnabled = enabled
                        if !enabled { mainApp.send(.lookDisabled) }
                    } else {
                        core.lookCoordinator.setEnabled(enabled)
                    }
                }
            )) {
                Text("Look at Screen")
                Text(Self.subtitle)
            }
            LabeledContent("Screen Recording") {
                Button("Open System Settings…") {
                    ScreenRecordingPermission.openSettings()
                }
            }
        } header: {
            Text("Look")
        } footer: {
            Text(Self.permissionFooter)
        }
    }

    private static var subtitle: String {
        String(localized: "Captures the display under the pointer and sends it to OpenAI through Codex.")
    }

    private static var permissionFooter: String {
        String(
            localized: """
                Turning Look off does not remove macOS's Screen Recording grant. \
                Remove it in System Settings if you no longer want it.
                """)
    }
}
