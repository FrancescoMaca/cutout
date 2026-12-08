import SwiftUI

struct GeneralSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @StateObject var permissions = PermissionWatcher()

    var body: some View {
        SettingsPage(SettingsCategory.general.title) {
            SettingsSection("Island") {
                SettingsSlider(setting: .islandWidth, value: $settings.islandWidth, range: 280...360,
                               step: 2, text: "\(Int(settings.islandWidth)) pt")
                SettingsPicker(.display, selection: $settings.displayTarget) {
                    ForEach(DisplayTarget.allCases) { Text($0.title).tag($0) }
                }
                SettingsToggle(.openOnHover, isOn: $settings.openOnHover)
                    .help("When off, resting the pointer on the notch shows a small preview, and clicking opens the island.")
                SettingsToggle(.hideForVideo, isOn: $settings.hideForFullScreenVideo)
                if settings.hideForFullScreenVideo && !permissions.hasAccessibility {
                    SettingsPermissionRow(
                        name: "Accessibility", status: .notGranted,
                        message: "Needed to tell a full-screen video in a browser from a browser that is only in full screen. Video players work without it.",
                        action: { PrivacyPane.accessibility.open() }
                    )
                }
                SettingsToggle(.haptics, isOn: $settings.enableHaptics)
            }

            SettingsSection("Startup") {
                SettingsToggle(.openAtLogin, isOn: $settings.launchAtLogin)
                if let error = settings.launchAtLoginError {
                    SettingsNoticeRow(message: error, isError: true)
                }
            }
        }
        .checkingPermissions { permissions.refresh() }
    }
}
