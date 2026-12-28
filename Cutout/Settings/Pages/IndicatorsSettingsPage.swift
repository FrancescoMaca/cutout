import SwiftUI

/// The system changes the island shows, and whether it also takes over the ones macOS draws.
struct IndicatorsSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @StateObject var permissions = PermissionWatcher()

    private var levelsOn: Bool { settings.showSoundStatus || settings.showBrightnessStatus }

    var body: some View {
        SettingsPage(SettingsCategory.animations.title) {
            SettingsPreviewStage(height: 112, label: "Preview of the indicators") {
                CyclingIslandPreview(items: shown,
                                     size: { size(of: $0) },
                                     caption: { $0.title },
                                     content: { indicator($0) })
                    .padding(.top, 0)
            }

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

    private enum Indicator: Hashable {
        case volume, brightness, focus, network
        var title: String {
            switch self {
            case .volume: return "Volume"
            case .brightness: return "Brightness"
            case .focus: return "Focus"
            case .network: return "Network"
            }
        }
    }

    /// Only what is switched on, in the order the island would show them.
    private var shown: [Indicator] {
        var all: [Indicator] = []
        if settings.showSoundStatus { all.append(.volume) }
        if settings.showBrightnessStatus { all.append(.brightness) }
        if settings.showFocusAnimations { all.append(.focus) }
        if settings.showNetworkStatus { all.append(.network) }
        return all
    }

    private func size(of indicator: Indicator) -> CGSize {
        switch indicator {
        case .volume, .brightness: return CGSize(width: settings.showStatusPercent ? 120 : 190, height: 32)
        case .focus: return CGSize(width: 190, height: 32)
        case .network: return CGSize(width: 170, height: 32)
        }
    }

    @ViewBuilder
    private func indicator(_ indicator: Indicator) -> some View {
        switch indicator {
        case .volume: level(symbol: "speaker.wave.2.fill", value: 0.62)
        case .brightness: level(symbol: "sun.max.fill", value: 0.8)
        case .focus: MockLabel("moon.fill", "Do Not Disturb", tint: .indigo)
        case .network: MockLabel("wifi", "Connected", tint: .green)
        }
    }

    private func level(symbol: String, value: Double) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            if settings.showStatusPercent {
                Text("\(Int(value * 100))%").font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
            } else {
                Capsule().fill(.white.opacity(0.3)).frame(width: 90, height: 4)
                    .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 90 * value, height: 4) }
            }
        }
        .fixedSize()
    }
}
