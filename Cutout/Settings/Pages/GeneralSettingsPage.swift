import SwiftUI

struct GeneralSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @StateObject var permissions = PermissionWatcher()
    @AppStorage(SettingsNavigation.developerKey) private var developerMode = false

    var body: some View {
        SettingsPage(SettingsCategory.general.title) {
            SettingsSection("Island") {
                SettingsValueRow(title: SettingID.islandWidth.title, setting: .islandWidth,
                                 value: $settings.islandWidth, range: 280...360, step: 2, unit: "pt")
                SettingsPicker(.display, selection: $settings.displayTarget) {
                    ForEach(DisplayTarget.allCases) { Text($0.title).tag($0) }
                }
                SettingsToggle(.openOnHover, isOn: $settings.openOnHover)
                    .help("When off, resting the pointer on the notch shows a small preview, and clicking opens the island.")
                SettingsPicker(.menuBarYield, selection: $settings.menuBarYield) {
                    ForEach(MenuBarYield.allCases) { Text($0.title).tag($0) }
                }
                .help("When the pointer comes along the menu bar from the left or right, Collapse closes the island so the icons under it can be clicked. Hide Behind Notch tucks it inside the notch until the pointer leaves the menu bar.")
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

            SettingsSection("Advanced") {
                SettingsRow("Show Developer Tools", detail: "Adds a Testing page for simulating music, calls and other activity.") {
                    Toggle("Show Developer Tools", isOn: $developerMode)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(SettingsMetrics.switchSize)
                }
            }
        }
        .checkingPermissions { permissions.refresh() }
    }
}
