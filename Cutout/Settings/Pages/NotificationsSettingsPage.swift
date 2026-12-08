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
            SettingsSection {
                SettingsToggle(.showNotifications, isOn: $settings.mirrorNotifications)
                if settings.mirrorNotifications
                    && (!permissions.hasAccessibility || notifications.needsPermission) {
                    SettingsPermissionRow(
                        name: "Accessibility", status: .notGranted,
                        message: "Needed to read notification banners. If Cutout is already listed and on, select it, press the minus button, then add it again.",
                        action: { notifications.openPrivacySettings() }
                    )
                }

                SettingsToggle(.hideBanners, isOn: $settings.hideSystemBanners)
                    .disabled(!settings.mirrorNotifications)
                if settings.mirrorNotifications && settings.hideSystemBanners && notifications.hidingFailed {
                    SettingsNoticeRow(message: "macOS wouldn't let the banner move, so it still shows. Turn this off and on to try again.")
                }

                SettingsToggle(.phoneIcons, isOn: $settings.fetchPhoneAppIcons)
                    .disabled(!settings.mirrorNotifications)
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    SettingsFooter("Needs Accessibility access. Nothing is saved.")
                    SettingsAboutLink("About Notifications", points: Self.facts)
                }
            }
        }
        .checkingPermissions { permissions.refresh() }
    }
}
