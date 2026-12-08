import SwiftUI

struct ProjectsSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var projects: ProjectManager

    var body: some View {
        SettingsPage(SettingsCategory.projects.title) {
            SettingsSection {
                SettingsToggle(.autoOffloadProjects, isOn: $settings.autoOffloadProjects)
                SettingsPicker(.projectOffloadDays, selection: $settings.projectOffloadDays) {
                    Text("1 Week").tag(7)
                    Text("2 Weeks").tag(14)
                    Text("1 Month").tag(30)
                }
                .disabled(!settings.autoOffloadProjects)
                SettingsToggle(.restoreProjectsOnOpen, isOn: $settings.restoreProjectsOnOpen)
            } footer: {
                SettingsFooter("Only folders a lockfile can rebuild are removed, and in a git repository only the ones git ignores. Nothing is uploaded or changed in your files.")
            }

            SettingsSection {
                SettingsRow(.groupColor) {
                    ColorPicker("", selection: Binding(
                        get: { ProjectTree.color(hex: settings.groupColorHex) },
                        set: { settings.groupColorHex = ProjectTree.hex($0) }
                    ), supportsOpacity: false).labelsHidden()
                }
                SettingsRow(.projectColor) {
                    ColorPicker("", selection: Binding(
                        get: { ProjectTree.color(hex: settings.projectColorHex) },
                        set: { settings.projectColorHex = ProjectTree.hex($0) }
                    ), supportsOpacity: false).labelsHidden()
                }
            } footer: {
                SettingsFooter("Used in the Project Browser: groups hold several projects about the same thing.")
            }

            SettingsSection {
                SettingsRow("Project Browser",
                            detail: "\(projects.tracked.count) added. Choose which folders are projects, and free or restore their space.") {
                    Button("Open…") { projects.showBrowser() }
                }
            } footer: {
                SettingsFooter("The browser shows every folder in Documents as it is on disk, with projects marked where they sit and groups in one color.")
            }
        }
    }
}
