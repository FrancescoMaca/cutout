import SwiftUI

/// The system changes the island shows, and whether it also takes over the ones macOS draws.
struct IndicatorsSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @StateObject var permissions = PermissionWatcher()

    private var levelsOn: Bool { settings.showSoundStatus || settings.showBrightnessStatus }

    var body: some View {
        SettingsPage(SettingsCategory.animations.title) {
            SettingsPreviewStage(height: 150, label: "Preview of the indicators") {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        chip("Volume", on: settings.showSoundStatus) { level(symbol: "speaker.wave.2.fill", value: 0.62) }
                        chip("Brightness", on: settings.showBrightnessStatus) { level(symbol: "sun.max.fill", value: 0.8) }
                    }
                    HStack(spacing: 10) {
                        chip("Focus", on: settings.showFocusAnimations) { MockLabel("moon.fill", "Do Not Disturb", tint: .indigo) }
                        chip("Network", on: settings.showNetworkStatus) { MockLabel("wifi", "Connected", tint: .green) }
                    }
                }
                .padding(.top, 12)
            }

            SettingsSection("Volume & Brightness") {
                SettingsToggle(.volume, isOn: $settings.showSoundStatus)
                SettingsToggle(.brightness, isOn: $settings.showBrightnessStatus)
                SettingsRowContainer(anchor: .displayStyle) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(SettingID.displayStyle.title).font(SettingsMetrics.labelFont)
                        HStack(spacing: 12) {
                            SettingsChoiceTile("Bar", isSelected: !settings.showStatusPercent) { settings.showStatusPercent = false } content: {
                                level(symbol: "speaker.wave.2.fill", value: 0.62, percent: false)
                            }
                            SettingsChoiceTile("Percentage", isSelected: settings.showStatusPercent) { settings.showStatusPercent = true } content: {
                                level(symbol: "speaker.wave.2.fill", value: 0.62, percent: true)
                            }
                        }
                    }
                }
                .disabled(!levelsOn)
            }

            SettingsSection("macOS Pop-ups") {
                SettingsToggle(.replacePopups, isOn: $settings.replaceSystemPopups)
                    .disabled(!levelsOn)
                if settings.replaceSystemPopups && levelsOn {
                    SettingsPermissionRow(
                        name: "Accessibility", status: permissions.hasAccessibility ? .granted : .notGranted,
                        message: permissions.hasAccessibility
                            ? "Cutout handles the volume and brightness keys, so macOS shows nothing of its own."
                            : "Needed to take over the volume and brightness keys. If Cutout is already listed and on, select it, press the minus button, then add it again.",
                        action: { PrivacyPane.accessibility.open() }
                    )
                }
            } footer: {
                SettingsFooter(settings.replaceSystemPopups
                               ? "The island's indicator takes the place of the one macOS draws on screen."
                               : "With this off, macOS keeps drawing its own pop-up, and the island shows its indicator as well.")
            }

            SettingsSection("Focus") {
                SettingsToggle(.focusChanges, isOn: $settings.showFocusAnimations)
                SettingsSlider(setting: .focusDuration, value: $settings.focusAnimationDuration,
                               range: 1...4, step: 0.5,
                               text: String(format: "%.1f s", settings.focusAnimationDuration))
                    .disabled(!settings.showFocusAnimations)
            } footer: {
                SettingsFooter("How long the island shows a change of Focus. It only applies to Focus.")
            }

            SettingsSection("Network") {
                SettingsToggle(.networkChanges, isOn: $settings.showNetworkStatus)
            }
        }
        .checkingPermissions { permissions.refresh() }
    }

    private func chip<Content: View>(_ name: String, on: Bool, @ViewBuilder content: () -> Content) -> some View {
        MockIsland(width: 190, height: 30, radius: 15) {
            content()
        }
        .opacity(on ? 1 : 0.3)
        .overlay(alignment: .bottom) {
            if !on { Text("\(name) is off").font(.system(size: 9)).foregroundStyle(.white).offset(y: 14) }
        }
        .accessibilityLabel("\(name)\(on ? "" : ", off")")
    }

    private func level(symbol: String, value: Double, percent: Bool? = nil) -> some View {
        let showPercent = percent ?? settings.showStatusPercent
        return HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            if showPercent {
                Text("\(Int(value * 100))%").font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
            } else {
                Capsule().fill(.white.opacity(0.3)).frame(width: 90, height: 4)
                    .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 90 * value, height: 4) }
            }
        }
        .fixedSize()
    }
}
