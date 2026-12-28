import SwiftUI

struct ProjectsSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var projects: ProjectManager

    var body: some View {
        SettingsPage(SettingsCategory.projects.title) {
            SettingsSection("Free Up Space") {
                SettingsToggle(.autoOffloadProjects, isOn: $settings.autoOffloadProjects)
                SettingsPicker(.projectOffloadDays, selection: $settings.projectOffloadDays) {
                    Text("1 Week").tag(7)
                    Text("2 Weeks").tag(14)
                    Text("1 Month").tag(30)
                }
                .disabled(!settings.autoOffloadProjects)
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    SettingsFooter(settings.autoOffloadProjects
                        ? "Removes dependency folders such as node_modules from a project that hasn't been opened for this long."
                        : "Off. Nothing is removed unless you do it yourself in the Project Browser.")
                    SettingsAboutLink("What is removed, and what isn't", points: [
                        "Only folders that a lockfile can rebuild are removed, and in a git repository only the ones git ignores.",
                        "Your own files, source code and git history are never touched.",
                        "Nothing is uploaded, and nothing in your files is changed.",
                        "\(projects.tracked.count) project\(projects.tracked.count == 1 ? " is" : "s are") managed right now."
                    ])
                }
            }

            SettingsSection("Restoring") {
                SettingsToggle(.restoreProjectsOnOpen, isOn: $settings.restoreProjectsOnOpen)
            } footer: {
                SettingsFooter("Runs the install command when a project opens in VS Code, Xcode or a terminal, to bring back what was removed.")
            }

            SettingsSection("Project Browser") {
                SettingsRow("Open Project Browser",
                            detail: "\(projects.tracked.count) added. Choose which folders are projects, and free or restore their space.",
                            symbol: "folder.badge.gearshape") {
                    Button { projects.showBrowser() } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                }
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
                SettingsFooter("The browser shows every folder in Documents as it is on disk, with projects marked where they sit and groups in one color.")
            }
        }
    }
}
