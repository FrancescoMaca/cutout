import SwiftUI
import AppKit

struct FeaturesSettingsPage: View {
    @ObservedObject var settings: SettingsManager

    var body: some View {
        SettingsPage(SettingsCategory.features.title) {
            shelfPreview

            SettingsSection("Shelf") {
                SettingsPicker(.shelfRows, selection: $settings.shelfRows) {
                    Text("1 Row").tag(1)
                    Text("2 Rows").tag(2)
                }
            } footer: {
                SettingsFooter("Drag a file or folder onto the island to put it on the shelf. Its menu lists what can be done with it.")
            }

            SettingsSection("Screenshots") {
                SettingsToggle(.screenshotDetection, isOn: $settings.enableScreenshots)
                SettingsRow(SettingID.screenshotFolder.title, detail: folderHelp, anchor: .screenshotFolder) {
                    folderMenu
                }
                .disabled(!settings.enableScreenshots)
            } footer: {
                SettingsFooter("When you take a screenshot, the island offers it for dragging. Cutout never moves, renames or deletes your screenshots.")
            }

            SettingsSection("Clipboard Screenshots") {
                SettingsToggle(.clipboardScreenshots, isOn: $settings.saveClipboardScreenshots)
                    .disabled(!settings.enableScreenshots)
                if settings.enableScreenshots && settings.saveClipboardScreenshots {
                    SettingsPicker(.clipboardScreenshotLifetime, selection: $settings.clipboardScreenshotMinutes) {
                        Text("5 Minutes").tag(5)
                        Text("15 Minutes").tag(15)
                        Text("30 Minutes").tag(30)
                        Text("1 Hour").tag(60)
                        Text("Indefinitely").tag(0)
                    }
                }
            } footer: {
                SettingsFooter("A screenshot copied with Control-Command-Shift-4 is also saved to a folder of Cutout's own\(settings.saveClipboardScreenshots ? ", and deleted from it after this time" : ""). The copy on the clipboard stays as it is. These are the only files Cutout ever deletes.")
            }

            SettingsSection("Island Tabs") {
                SettingsToggle(.tabWeather, symbol: IslandTab.weather.symbolName,
                               isOn: $settings.enableWeather)
                SettingsToggle(.tabSystem, symbol: IslandTab.system.symbolName,
                               isOn: $settings.enableSystemMonitor)
                SettingsToggle(.tabBluetooth, symbol: IslandTab.devices.symbolName,
                               isOn: $settings.enableBluetooth)
                SettingsToggle(.tabActions, symbol: IslandTab.actions.symbolName,
                               isOn: $settings.enableQuickActions)
            } footer: {
                SettingsFooter("The pages you can swipe between in the open island.")
            }
        }
    }

    /// The shelf under the island, with as many rows of files as are chosen.
    private var shelfPreview: some View {
        SettingsPreviewStage(height: 60 + CGFloat(settings.shelfRows) * 44, label: "Preview of the shelf") {
            MockIsland(width: 300, height: 26 + CGFloat(settings.shelfRows) * 44, radius: 18) {
                VStack(spacing: 8) {
                    Spacer().frame(height: 8)
                    ForEach(0..<settings.shelfRows, id: \.self) { row in
                        HStack(spacing: 8) {
                            ForEach(0..<4, id: \.self) { column in
                                VStack(spacing: 2) {
                                    Image(systemName: ["doc.fill", "photo.fill", "folder.fill", "doc.text.fill"][(row + column) % 4])
                                        .foregroundStyle(.white.opacity(0.85))
                                    Capsule().fill(.white.opacity(0.4)).frame(width: 26, height: 3)
                                }
                                .frame(width: 56, height: 36)
                                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                            }
                        }
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: settings.shelfRows)
        }
    }

    private var folderName: String {
        let path = settings.screenshotFolderPath
        return path.isEmpty ? "System Default" : FileManager.default.displayName(atPath: path)
    }

    private var folderHelp: String {
        let path = settings.screenshotFolderPath
        return path.isEmpty
            ? "Follows the screenshot location set in macOS"
            : (path as NSString).abbreviatingWithTildeInPath
    }

    private var folderMenu: some View {
        Menu {
            // A toggle in a menu is drawn as an item with a checkmark.
            Toggle("System Default", isOn: Binding(
                get: { settings.screenshotFolderPath.isEmpty },
                set: { _ in settings.screenshotFolderPath = "" }
            ))
            if !settings.screenshotFolderPath.isEmpty {
                Toggle(folderName, isOn: .constant(true))
            }
            Divider()
            Button("Choose Folder…", action: chooseFolder)
            if !settings.screenshotFolderPath.isEmpty {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: settings.screenshotFolderPath)])
                }
            }
        } label: {
            Label(folderName, systemImage: "folder")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: 220, alignment: .trailing)
        .fixedSize(horizontal: true, vertical: false)
        .help(folderHelp)
        .accessibilityLabel(SettingID.screenshotFolder.title)
        .accessibilityValue(folderName)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if !settings.screenshotFolderPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: settings.screenshotFolderPath, isDirectory: true)
        }
        if panel.runModal() == .OK, let url = panel.url {
            settings.screenshotFolderPath = url.path
        }
    }
}
