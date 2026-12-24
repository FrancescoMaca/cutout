import SwiftUI
import AppKit
import Combine

/// The switches you reach for most. Everything else is in the settings window.
struct SettingsTabView: View {
    let model: IslandModel
    @ObservedObject var settings: SettingsManager
    @ObservedObject var addons: AddonManager
    @ObservedObject var notifications: NotificationMirror

    @State private var showsIdlePage = false

    init(model: IslandModel) {
        self.model = model
        self.settings = model.environment.settings
        self.addons = model.environment.addons
        self.notifications = model.environment.notifications
    }

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        Group {
            if showsIdlePage {
                IdlePanelView(model: model, settings: settings) { showsIdlePage = false }
            } else {
                switches
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }

    private var switches: some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 8) {
                row("Open on hover", "cursorarrow.rays", $settings.openOnHover)
                row("Haptic feedback", "hand.tap.fill", $settings.enableHaptics)
                row("Now playing", "music.note", $settings.showMusic)
                row("Battery status", "battery.75", $settings.showBattery)
                ForEach(addons.contributions(to: AddonContribution.quickToggle)) { toggle in
                    let state = addons.settingsState(for: toggle.addonID)
                    if !(state["quick.\(toggle.contributionID).hidden"] as? Bool ?? false) {
                        row(toggle.title, toggle.symbol, Binding(
                            get: { state["quick.\(toggle.contributionID).on"] as? Bool ?? false },
                            set: { _ in addons.perform("quick.\(toggle.contributionID)", on: toggle.addonID) }
                        ))
                    }
                }
                row("Launch at login", "power", $settings.launchAtLogin)
                row("Notifications", "bell.fill", $settings.mirrorNotifications)
                if settings.mirrorNotifications {
                    row("Hide macOS banner", "bell.slash.fill", $settings.hideSystemBanners)
                }
            }

            if notifications.hidingFailed && settings.hideSystemBanners {
                Text("macOS wouldn't let the banner move, so it still shows.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
            }

            if notifications.needsPermission {
                Button {
                    model.close()
                    notifications.openPrivacySettings()
                } label: {
                    Label("Accessibility isn't active. If Cutout is already on, remove it and add it again.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)

            HStack {
                PanelChip(title: "All settings…", isSelected: true) {
                    model.close()
                    model.environment.openSettings()
                }
                PanelChip(title: "Idle display…", isSelected: true) { showsIdlePage = true }
                Spacer()
                PanelChip(title: "Quit Cutout", isSelected: false) { NSApp.terminate(nil) }
            }
        }
    }

    private func row(_ title: String, _ symbol: String, _ isOn: Binding<Bool>) -> some View {
        Button {
            model.performHaptic()
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? Color.green : .white.opacity(0.4))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(isOn.wrappedValue ? "On" : "Off")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
        }
        .buttonStyle(SubtleHoverButtonStyle())
        .panelCard(cornerRadius: 10)
        .accessibilityValue(isOn.wrappedValue ? "On" : "Off")
    }
}
