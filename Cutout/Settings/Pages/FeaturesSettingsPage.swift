import SwiftUI
import AppKit

struct FeaturesSettingsPage: View {
    @ObservedObject var settings: SettingsManager

    var body: some View {
        SettingsPage(SettingsCategory.features.title) {
            SettingsSection("Clipboard") {
                SettingsToggle(.clipboardHistory, isOn: $settings.enableClipboard)
                SettingsStepper(setting: .historyLimit, value: $settings.clipboardLimit,
                                range: 10...100, step: 10, text: "\(settings.clipboardLimit) Items")
                    .disabled(!settings.enableClipboard)
                    .help("Pinned items don't count toward the limit.")
                SettingsToggle(.saveHistory, isOn: $settings.persistClipboard)
                    .disabled(!settings.enableClipboard)
            } footer: {
                SettingsFooter("Saved history is stored unencrypted in your Library folder.")
            }

            SettingsSection("Sensitive Information") {
                SettingsPicker(.sensitiveHandling, selection: $settings.sensitiveClipboardAction) {
                    ForEach(SensitiveClipboardAction.allCases) { Text($0.title).tag($0) }
                }
                SettingsToggle(.sensitiveMask, isOn: $settings.hideSensitiveClipboard)
                    .disabled(settings.sensitiveClipboardAction == .doNotSave)
                SettingsPicker(.sensitiveExpiry, selection: $settings.sensitiveClipboardMinutes) {
                    Text("Never").tag(0)
                    Text("1 Minute").tag(1)
                    Text("5 Minutes").tag(5)
                    Text("15 Minutes").tag(15)
                    Text("1 Hour").tag(60)
                }
                .disabled(settings.sensitiveClipboardAction == .doNotSave)
                SettingsToggle(.sensitiveLock, isOn: $settings.clearSensitiveOnLock)
                    .disabled(settings.sensitiveClipboardAction == .doNotSave)
                SettingsToggle(.sensitiveWarning, isOn: $settings.warnWhenSensitiveSkipped)
                    .disabled(settings.sensitiveClipboardAction == .keepInMemory)
            } footer: {
                SettingsFooter("Sensitive text stays in memory and never reaches disk. Detection is a best guess.")
            }
            .disabled(!settings.enableClipboard)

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
                SettingsRow(.screenshotFolder) {
                    folderMenu
                }
                .disabled(!settings.enableScreenshots)
                SettingsToggle(.clipboardScreenshots, isOn: $settings.saveClipboardScreenshots)
                    .disabled(!settings.enableScreenshots)
                SettingsPicker(.clipboardScreenshotLifetime, selection: $settings.clipboardScreenshotMinutes) {
                    Text("5 Minutes").tag(5)
                    Text("15 Minutes").tag(15)
                    Text("30 Minutes").tag(30)
                    Text("1 Hour").tag(60)
                    Text("Indefinitely").tag(0)
                }
                .disabled(!settings.enableScreenshots || !settings.saveClipboardScreenshots)
            } footer: {
                SettingsFooter("A screenshot copied with Control-Command-Shift-4 is also saved to a folder of Cutout's own, and deleted from it after this time. The copy on the clipboard stays as it is.")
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
            }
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
