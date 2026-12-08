import SwiftUI
import Contacts

struct CallsSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var calls: CallMonitor
    let discord: DiscordManager
    @StateObject var permissions = PermissionWatcher()

    private static let facts = [
        "Cutout uses microphone activity to identify active calls. It only checks which app is using the microphone and doesn't listen to conversations.",
        "Calls are recognized from Discord, Zoom, Teams, FaceTime, other supported calling apps, and browsers.",
        "FaceTime identification requires Accessibility and Contacts access. Cutout reads the name on the floating call panel and finds that person in your Contacts.",
        "Contact information isn't saved or transmitted.",
        "Browser detection reads tab titles and addresses while the browser is using the microphone.",
        "Browser access requires permission. macOS asks for each browser.",
        "Browser meeting matches are kept only in memory.",
        "Firefox isn't supported for browser call detection."
    ]

    var body: some View {
        SettingsPage(SettingsCategory.calls.title) {
            SettingsSection {
                SettingsToggle(.showCalls, isOn: $settings.showCalls)

                SettingsToggle(.faceTimeContact, isOn: $settings.showCallerPhoto)
                    .disabled(!settings.showCalls)
                if settings.showCalls && settings.showCallerPhoto {
                    faceTimeAccess
                }

                SettingsToggle(.browserDetection, isOn: $settings.nameBrowserCalls)
                    .disabled(!settings.showCalls)
                // macOS only says no after Cutout has tried to read a browser's tabs.
                if settings.showCalls && settings.nameBrowserCalls && calls.needsAutomation {
                    SettingsPermissionRow(
                        name: "Browser Access", status: .notGranted,
                        message: "Allow your browser under Cutout in Automation, so its calls can be named.",
                        action: { calls.openAutomationSettings() }
                    )
                }
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    SettingsFooter("Detected from microphone activity. Nothing is listened to.")
                    SettingsAboutLink("About Call Detection", points: Self.facts)
                }
            }

            DiscordSettingsSection(discord: discord)
                .disabled(!settings.showCalls)
        }
        .checkingPermissions { permissions.refresh() }
    }

    @ViewBuilder
    private var faceTimeAccess: some View {
        if !permissions.hasAccessibility {
            SettingsPermissionRow(
                name: "Accessibility", status: .notGranted,
                message: "Needed to read the FaceTime call panel. If Cutout is already listed and on, remove it and add it again.",
                action: { PrivacyPane.accessibility.open() }
            )
        }

        switch permissions.contacts {
        case .authorized:
            EmptyView()
        case .notDetermined:
            SettingsPermissionRow(
                name: "Contacts", status: .notGranted,
                message: "macOS will ask during your next FaceTime call."
            )
        case .restricted:
            SettingsPermissionRow(
                name: "Contacts", status: .unavailable,
                message: "Contacts access is restricted on this Mac."
            )
        default:
            SettingsPermissionRow(
                name: "Contacts", status: .notGranted,
                message: "Needed to find the caller's name and picture.",
                action: { calls.openContactsSettings() }
            )
        }
    }
}
