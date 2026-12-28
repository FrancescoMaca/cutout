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
            SettingsPreviewStage(height: 110, label: "Preview of a call in the island") {
                MockIsland(width: 250, height: 32, radius: 16) {
                    HStack {
                        Image(systemName: "phone.fill").font(.system(size: 11)).foregroundStyle(.green)
                        Text("Alex Rivera").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        Spacer()
                        Text("04:21").font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.green)
                    }.padding(.horizontal, 14)
                }
                .opacity(settings.showCalls ? 1 : 0.3)
                .padding(.top, 10)
            }

            SettingsSection("Active Calls") {
                SettingsToggle(.showCalls, isOn: $settings.showCalls)
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    SettingsFooter("Detected from which app is using the microphone. Nothing is recorded or listened to.")
                    SettingsAboutLink("How call detection works", points: Self.facts)
                }
            }

            SettingsSection("Caller Information") {
                SettingsToggle(.faceTimeContact, isOn: $settings.showCallerPhoto)
                    .disabled(!settings.showCalls)
                if settings.showCalls && settings.showCallerPhoto {
                    faceTimeAccess
                }
            } footer: {
                SettingsFooter("Reads the name on the FaceTime call panel and looks it up in your Contacts. Nothing is saved or sent.")
            }

            SettingsSection("Browser Meetings") {
                SettingsToggle(.browserDetection, isOn: $settings.nameBrowserCalls)
                    .disabled(!settings.showCalls)
                // macOS only says no after Cutout has tried to read a browser's tabs.
                if settings.showCalls && settings.nameBrowserCalls {
                    SettingsPermissionRow(
                        name: "Browser Access", status: calls.needsAutomation ? .notGranted : .granted,
                        message: calls.needsAutomation
                            ? "Allow your browser under Cutout in Automation, so its calls can be named."
                            : "macOS asks once for each browser the first time it's used for a call.",
                        action: { calls.openAutomationSettings() }
                    )
                }
            } footer: {
                SettingsFooter("While a browser is using the microphone, Cutout reads its tab titles to name the meeting. Firefox isn't supported.")
            }

            DiscordSettingsSection(discord: discord)
                .disabled(!settings.showCalls)
        }
        .checkingPermissions { permissions.refresh() }
    }

    @ViewBuilder
    private var faceTimeAccess: some View {
        SettingsPermissionRow(
            name: "Accessibility", status: permissions.hasAccessibility ? .granted : .notGranted,
            message: permissions.hasAccessibility ? nil
                : "Needed to read the FaceTime call panel. If Cutout is already listed and on, remove it and add it again.",
            action: { PrivacyPane.accessibility.open() }
        )

        switch permissions.contacts {
        case .authorized:
            SettingsPermissionRow(name: "Contacts", status: .granted)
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
