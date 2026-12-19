import SwiftUI

/// The system changes the island shows.
struct IndicatorsSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @StateObject var permissions = PermissionWatcher()

    var body: some View {
        SettingsPage(SettingsCategory.animations.title) {
            SettingsSection("Volume & Brightness") {
                SettingsToggle(.volume, isOn: $settings.showSoundStatus)
                SettingsToggle(.brightness, isOn: $settings.showBrightnessStatus)
                SettingsToggle(.replacePopups, isOn: $settings.replaceSystemPopups)
                    .disabled(!settings.showSoundStatus && !settings.showBrightnessStatus)
                if settings.replaceSystemPopups && (settings.showSoundStatus || settings.showBrightnessStatus)
                    && !permissions.hasAccessibility {
                    SettingsPermissionRow(
                        name: "Accessibility", status: .notGranted,
                        message: "Needed to take over the volume and brightness keys. If Cutout is already listed and on, select it, press the minus button, then add it again.",
                        action: { PrivacyPane.accessibility.open() }
                    )
                }
                SettingsRow(.displayStyle) {
                    SettingsSegmentedControl(
                        title: SettingID.displayStyle.title,
                        options: [false, true],
                        label: { $0 ? "Percentage" : "Bar" },
                        selection: $settings.showStatusPercent
                    )
                }
                .disabled(!settings.showSoundStatus && !settings.showBrightnessStatus)
            }

            SettingsSection("Focus") {
                SettingsToggle(.focusChanges, isOn: $settings.showFocusAnimations)
                SettingsSlider(setting: .focusDuration, value: $settings.focusAnimationDuration,
                               range: 1...4, step: 0.5,
                               text: String(format: "%.1f s", settings.focusAnimationDuration))
                    .disabled(!settings.showFocusAnimations)
            }

            SettingsSection("Network") {
                SettingsToggle(.networkChanges, isOn: $settings.showNetworkStatus)
            }
        }
        .checkingPermissions { permissions.refresh() }
    }
}
