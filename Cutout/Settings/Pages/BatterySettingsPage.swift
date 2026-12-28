import SwiftUI

/// What the island does about the battery. The idle readout is on Idle Display.
struct BatterySettingsPage: View {
    @ObservedObject var settings: SettingsManager

    var body: some View {
        SettingsPage(SettingsCategory.battery.title) {
            SettingsSection("Charging") {
                SettingsToggle(.batteryStatus, isOn: $settings.showBattery)
            } footer: {
                SettingsFooter("A short alert in the island when the charger is connected.")
            }

            SettingsSection("Low Battery") {
                SettingsStepper(setting: .lowBattery, value: $settings.lowBatteryThreshold,
                                range: 5...50, step: 5, text: "\(settings.lowBatteryThreshold)%")
            } footer: {
                SettingsFooter("The island warns you when the charge falls to this level. To keep the percentage on the closed island, add Battery under Idle Display.")
            }
        }
    }
}
