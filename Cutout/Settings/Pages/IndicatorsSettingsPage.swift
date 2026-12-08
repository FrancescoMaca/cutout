import SwiftUI

/// The system changes the island shows.
struct IndicatorsSettingsPage: View {
    @ObservedObject var settings: SettingsManager

    var body: some View {
        SettingsPage(SettingsCategory.animations.title) {
            SettingsSection("Volume & Brightness") {
                SettingsToggle(.volume, isOn: $settings.showSoundStatus)
                SettingsToggle(.brightness, isOn: $settings.showBrightnessStatus)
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
    }
}
