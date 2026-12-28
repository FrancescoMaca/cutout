import SwiftUI

struct NotificationsSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var notifications: NotificationMirror
    @StateObject var permissions = PermissionWatcher()

    private static let facts = [
        "Detecting notifications requires Accessibility access. Cutout copies each banner macOS shows.",
        "Notifications hidden by Focus or the lock screen aren't copied.",
        "Notification content isn't saved.",
        "Hidden banners remain available in Notification Center.",
        "Notification sounds still play. You can change them for each app in System Settings.",
        "Interactive alerts and alarms stay on screen.",
        "A system banner may appear briefly before it's hidden.",
        "System banners appear as usual while the island is open.",
        "For iPhone apps that aren't on this Mac, the app's name may be sent to Apple's App Store search to find an icon.",
        "The contents of a notification are never sent."
    ]

    var body: some View {
        SettingsPage(SettingsCategory.notifications.title) {
            SettingsPreviewStage(height: 120, label: "Preview of a notification in the island") {
                MockIsland(width: 300, height: 64, radius: 22) {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 7).fill(Color.green.gradient).frame(width: 34, height: 34)
                            .overlay(Image(systemName: "message.fill").foregroundStyle(.white))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Messages").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                            Text("Are we still on for 6?").font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                        }
                        Spacer()
                    }.padding(.horizontal, 16).padding(.top, 8)
                }
                .opacity(settings.mirrorNotifications ? 1 : 0.3)
                .padding(.top, 8)
            }

            SettingsSection("Show in the Island") {
                SettingsToggle(.showNotifications, isOn: $settings.mirrorNotifications)
                if settings.mirrorNotifications {
                    let granted = permissions.hasAccessibility && !notifications.needsPermission
                    SettingsPermissionRow(
                        name: "Accessibility", status: granted ? .granted : .notGranted,
                        message: granted ? "Cutout reads each banner macOS shows, so it can show it here too."
                            : "Needed to read notification banners. If Cutout is already listed and on, select it, press the minus button, then add it again.",
                        action: { notifications.openPrivacySettings() }
                    )
                }
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    SettingsFooter("Nothing is saved. Notifications hidden by Focus or the lock screen aren't copied.")
                    SettingsAboutLink("About notifications", points: Self.facts)
                }
            }

            SettingsSection("macOS Banners") {
                SettingsToggle(.hideBanners, isOn: $settings.hideSystemBanners)
                    .disabled(!settings.mirrorNotifications)
                if settings.mirrorNotifications && settings.hideSystemBanners && notifications.hidingFailed {
                    SettingsNoticeRow(message: "macOS wouldn't let the banner move, so it still shows. Turn this off and on to try again.")
                }
            } footer: {
                SettingsFooter(settings.hideSystemBanners
                               ? "The island shows the notification, and the usual banner is moved out of sight. It stays in Notification Center."
                               : "Both show: the island, and the usual macOS banner.")
            }

            SettingsSection("Icons") {
                SettingsToggle(.phoneIcons, isOn: $settings.fetchPhoneAppIcons)
                    .disabled(!settings.mirrorNotifications)
            } footer: {
                SettingsFooter("For iPhone apps that aren't on this Mac, the app's name is sent to Apple's App Store search to find its icon. What a notification says is never sent.")
            }
        }
        .checkingPermissions { permissions.refresh() }
    }
}
