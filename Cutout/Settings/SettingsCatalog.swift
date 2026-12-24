//
//  SettingsCatalog.swift
//  Cutout
//
//  The names and descriptions of every setting. The pages draw their rows from this,
//  and the sidebar's search looks through it, so the two can't drift apart.
//

import SwiftUI
import Combine

struct SettingsCategoryGroup: Identifiable {
    let title: String
    let categories: [SettingsCategory]

    var id: String { title }
}

/// The categories of the settings window, in the order of its sidebar.
/// The raw values are also how the last open one is remembered.
enum SettingsCategory: String, CaseIterable, Identifiable {
    case general
    case customization
    case idle
    case music
    case animations
    case calls
    case notifications
    case features
    case defaultApps
    case passwords
    case weather
    case agents
    case projects
    case testing
    /// Add-ons: the page that installs and removes them.
    case addons
    /// The page of one installed add-on, which `SettingsNavigation.addonID` names. Not in the sidebar.
    case addon

    /// The sidebar's groups, each under its own title.
    static let groups: [SettingsCategoryGroup] = [
        SettingsCategoryGroup(title: "Island", categories: [.general, .customization, .idle]),
        SettingsCategoryGroup(title: "Activity", categories: [.music, .animations, .calls, .notifications]),
        SettingsCategoryGroup(title: "Tools", categories: [.features, .defaultApps, .passwords, .weather, .agents, .addons]),
        SettingsCategoryGroup(title: "Developer", categories: [.projects, .testing])
    ]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .customization: return "Appearance"
        case .idle: return "Idle Display"
        case .music: return "Music & Battery"
        case .animations: return "System Indicators"
        case .calls: return "Calls"
        case .notifications: return "Notifications"
        case .features: return "Features"
        case .defaultApps: return "Default Apps"
        case .passwords: return "Passwords"
        case .weather: return "Weather"
        case .agents: return "Agents"
        case .projects: return "Projects"
        case .testing: return "Testing"
        case .addons: return "Add-ons"
        case .addon: return "Add-on"
        }
    }

    /// Each icon has a color of its own, whatever the Mac's accent color is.
    var color: Color {
        switch self {
        case .general: return .gray
        case .customization: return .purple
        case .idle: return .indigo
        case .music: return .pink
        case .animations: return .orange
        case .calls: return .green
        case .notifications: return .red
        case .features: return .blue
        case .defaultApps: return Color(red: 0.93, green: 0.45, blue: 0.2)
        case .passwords: return .teal
        case .weather: return .cyan
        case .agents: return Color(white: 0.24)
        case .projects: return .mint
        case .testing: return .brown
        case .addons: return Color(red: 0.50, green: 0.38, blue: 0.95)
        case .addon: return .gray
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape.fill"
        case .customization: return "paintbrush.fill"
        case .idle: return "rectangle.topthird.inset.filled"
        case .music: return "music.note"
        case .animations: return "speaker.wave.2.fill"
        case .calls: return "phone.fill"
        case .notifications: return "bell.badge.fill"
        case .features: return "square.grid.2x2.fill"
        case .defaultApps: return "doc.badge.gearshape.fill"
        case .passwords: return "key.fill"
        case .weather: return "cloud.sun.fill"
        case .agents: return "terminal.fill"
        case .projects: return "externaldrive.fill.badge.checkmark"
        case .testing: return "ladybug.fill"
        case .addons: return "puzzlepiece.extension.fill"
        case .addon: return "puzzlepiece.extension.fill"
        }
    }
}

/// One setting. Its order here is the order search results come in.
enum SettingID: String, CaseIterable, Identifiable {
    case islandWidth, display, openOnHover, hideForVideo, haptics, openAtLogin
    case islandStyle, edgeColor, edgeClearance, artworkTint, transparency, hoverPreview
    case idleBattery, idleTime, idleDate, idleWeather, idleEvent, idleCPU, idleMemory, idleDownload
    case showAtOnce, keepIdleItems
    case nowPlaying, audioVisualizer, trackPreview, spotifyShuffle, lyricsTranslation, batteryStatus, lowBattery
    case volume, brightness, replacePopups, displayStyle, focusChanges, focusDuration, networkChanges
    case showCalls, faceTimeContact, browserDetection, discordControls
    case showNotifications, hideBanners, phoneIcons
    case clipboardHistory, historyLimit, saveHistory
    case sensitiveHandling, sensitiveMask, sensitiveExpiry, sensitiveLock, sensitiveWarning
    case screenshotDetection, screenshotFolder, clipboardScreenshots, clipboardScreenshotLifetime
    case shelfRows
    case tabWeather, tabSystem, tabBluetooth, tabActions
    case vaultAutoLock, vaultKeyRemoval, vaultClipboard, passwordsInIsland
    case location, units
    case claudeHook, codexHook, cursorHook, approvalSound, completionSound, completionDuration
    case autoOffloadProjects, projectOffloadDays, restoreProjectsOnOpen, groupColor, projectColor

    var id: String { rawValue }

    var category: SettingsCategory {
        switch self {
        case .islandWidth, .display, .openOnHover, .hideForVideo, .haptics, .openAtLogin:
            return .general
        case .islandStyle, .edgeColor, .edgeClearance, .artworkTint, .transparency, .hoverPreview:
            return .customization
        case .idleBattery, .idleTime, .idleDate, .idleWeather, .idleEvent, .idleCPU, .idleMemory,
             .idleDownload, .showAtOnce, .keepIdleItems:
            return .idle
        case .nowPlaying, .audioVisualizer, .trackPreview, .spotifyShuffle, .lyricsTranslation, .batteryStatus, .lowBattery:
            return .music
        case .volume, .brightness, .replacePopups, .displayStyle, .focusChanges, .focusDuration, .networkChanges:
            return .animations
        case .showCalls, .faceTimeContact, .browserDetection, .discordControls:
            return .calls
        case .showNotifications, .hideBanners, .phoneIcons:
            return .notifications
        case .clipboardHistory, .historyLimit, .saveHistory, .sensitiveHandling, .sensitiveMask,
             .sensitiveExpiry, .sensitiveLock, .sensitiveWarning, .screenshotDetection, .screenshotFolder,
             .clipboardScreenshots, .clipboardScreenshotLifetime,
             .shelfRows, .tabWeather, .tabSystem, .tabBluetooth, .tabActions:
            return .features
        case .vaultAutoLock, .vaultKeyRemoval, .vaultClipboard, .passwordsInIsland:
            return .passwords
        case .location, .units:
            return .weather
        case .claudeHook, .codexHook, .cursorHook, .approvalSound, .completionSound, .completionDuration:
            return .agents
        case .autoOffloadProjects, .projectOffloadDays, .restoreProjectsOnOpen, .groupColor, .projectColor:
            return .projects
        }
    }

    var title: String {
        switch self {
        case .islandWidth: return "Island Width"
        case .display: return "Display"
        case .openOnHover: return "Open When Hovering Over the Island"
        case .hideForVideo: return "Hide During Full-Screen Video"
        case .haptics: return "Haptic Feedback"
        case .openAtLogin: return "Open at Login"
        case .islandStyle: return "Island Style"
        case .edgeColor: return "Colored Edge Glow"
        case .edgeClearance: return "Extra Clearance Around the Notch"
        case .artworkTint: return "Tint Player With Album Artwork"
        case .transparency: return "Transparency"
        case .hoverPreview: return "Apply to Hover Preview"
        case .idleBattery: return "Battery"
        case .idleTime: return "Time"
        case .idleDate: return "Date"
        case .idleWeather: return "Weather"
        case .idleEvent: return "Next Event"
        case .idleCPU: return "CPU Usage"
        case .idleMemory: return "Memory Usage"
        case .idleDownload: return "Download Speed"
        case .showAtOnce: return "Show at Once"
        case .keepIdleItems: return "Keep Idle Items During Activities"
        case .nowPlaying: return "Now Playing"
        case .audioVisualizer: return "Animate Visualizer With System Audio"
        case .trackPreview: return "Track Preview Duration"
        case .spotifyShuffle: return "Control Spotify Shuffle With AppleScript"
        case .lyricsTranslation: return "Translate Lyrics"
        case .batteryStatus: return "Show Battery When Charging Starts"
        case .lowBattery: return "Low Battery Alert"
        case .volume: return "Volume"
        case .brightness: return "Brightness"
        case .replacePopups: return "Replace the macOS Pop-ups"
        case .displayStyle: return "Display Style"
        case .focusChanges: return "Focus Changes"
        case .focusDuration: return "Display Duration"
        case .networkChanges: return "Network Changes"
        case .showCalls: return "Show Active Calls in the Island"
        case .faceTimeContact: return "Show FaceTime Caller Name"
        case .browserDetection: return "Detect Meetings in Your Browser"
        case .discordControls: return "Discord Voice Controls"
        case .showNotifications: return "Show Notifications in the Island"
        case .hideBanners: return "Replace Standard macOS Banners"
        case .phoneIcons: return "Fetch Icons for iPhone Apps"
        case .clipboardHistory: return "Clipboard History"
        case .historyLimit: return "History Limit"
        case .shelfRows: return "Rows on the Shelf"
        case .saveHistory: return "Keep History After Quitting"
        case .sensitiveHandling: return "When Sensitive Text Is Copied"
        case .sensitiveMask: return "Hide Sensitive Text Until Hovered"
        case .sensitiveExpiry: return "Remove Sensitive Items After"
        case .sensitiveLock: return "Remove When the Screen Locks"
        case .sensitiveWarning: return "Show Message When Text Isn't Saved"
        case .screenshotDetection: return "Screenshot Detection"
        case .screenshotFolder: return "Screenshot Folder"
        case .clipboardScreenshots: return "Save Screenshots Copied to the Clipboard"
        case .clipboardScreenshotLifetime: return "Keep Them For"
        case .autoOffloadProjects: return "Free Space From Idle Projects"
        case .projectOffloadDays: return "Idle For"
        case .restoreProjectsOnOpen: return "Restore Projects When Opened"
        case .groupColor: return "Group Color"
        case .projectColor: return "Project Color"
        case .tabWeather: return "Weather"
        case .tabSystem: return "System Monitor"
        case .tabBluetooth: return "Bluetooth Devices"
        case .tabActions: return "Quick Actions"
        case .vaultAutoLock: return "Lock When Unused"
        case .vaultKeyRemoval: return "Lock When YubiKey Is Removed"
        case .vaultClipboard: return "Clear Copied Passwords After"
        case .passwordsInIsland: return "Show Passwords in the Island"
        case .location: return "Location"
        case .units: return "Units"
        case .claudeHook: return "Claude Code"
        case .codexHook: return "Codex"
        case .cursorHook: return "Cursor"
        case .approvalSound: return "Play Sound When Approval Is Needed"
        case .completionSound: return "Play Sound When a Task Finishes"
        case .completionDuration: return "Finished Alert Duration"
        }
    }

    /// The line under the name. Settings that explain themselves have none.
    /// A small tag beside the name, for features that are still being tried out.
    var badge: String? {
        self == .lyricsTranslation ? "Beta" : nil
    }

    var detail: String? {
        switch self {
        case .audioVisualizer: return "Audio is never saved."
        case .shelfRows: return "Files on the shelf stay under the island, scrolling sideways. This is how many rows of them show."
        case .lyricsTranslation: return "Shown in smaller type under each line, translated on your Mac. Songs already in that language are left alone."
        case .sensitiveHandling: return "Passwords, cards, Social Security numbers, keys and tokens."
        case .passwordsInIsland: return "Turning this off also locks the vault."
        case .replacePopups: return "Cutout handles the volume and brightness keys itself, so macOS has no pop-up to show. Needs Accessibility."
        case .autoOffloadProjects: return "Removes folders such as node_modules that a command can bring back. Your own files are never touched."
        case .restoreProjectsOnOpen: return "Runs the install command when a project opens in VS Code, Xcode or a terminal."
        default: return nil
        }
    }

    /// Other words people might search for, including what a setting used to be called.
    var keywords: String {
        switch self {
        case .islandWidth: return "size notch"
        case .display: return "screen monitor show on"
        case .openOnHover: return "pointer mouse preview click"
        case .hideForVideo: return "fullscreen full screen movie youtube netflix autohide auto-hide"
        case .openAtLogin: return "launch start startup"
        case .islandStyle: return "theme background dark tinted frosted black glass customization"
        case .edgeColor: return "border outline color black dark wallpaper visible"
        case .edgeClearance: return "notch height width taller macbook border hidden cut off glow"
        case .artworkTint: return "song glow music"
        case .transparency: return "see-through glass opacity"
        case .hoverPreview: return "glass transparency"
        case .idleBattery, .idleTime, .idleDate, .idleWeather, .idleEvent, .idleCPU, .idleMemory, .idleDownload:
            return "always visible closed island left right on idle"
        case .showAtOnce, .keepIdleItems: return "live activities calls timers music"
        case .audioVisualizer: return "bars waveform system audio recording privacy permission"
        case .trackPreview: return "song popup seconds"
        case .lyricsTranslation: return "language translate lyrics apple music subtitle"
        case .batteryStatus, .lowBattery: return "charging power percent"
        case .volume, .brightness: return "hud animation indicator"
        case .replacePopups: return "hud osd popup overlay media keys system volume slider top right accessibility"
        case .displayStyle: return "bar percentage percent"
        case .focusChanges, .focusDuration: return "do not disturb animation"
        case .networkChanges: return "wifi wi-fi internet connection"
        case .showCalls: return "discord zoom teams microphone"
        case .faceTimeContact: return "caller photo contacts accessibility"
        case .browserDetection: return "meet automation tabs meeting"
        case .discordControls: return "voice channel server soundboard webcam camera mute connect client id"
        case .showNotifications: return "banners accessibility alerts"
        case .phoneIcons: return "app store"
        case .clipboardHistory, .historyLimit, .saveHistory: return "copy paste privacy"
        case .sensitiveHandling, .sensitiveMask, .sensitiveExpiry, .sensitiveLock, .sensitiveWarning:
            return "clipboard password ssn social security credit card token key secret private warning triangle copy paste"
        case .shelfRows: return "files drag drop tray strip scroll height"
        case .screenshotDetection, .screenshotFolder: return "capture screen location"
        case .clipboardScreenshots, .clipboardScreenshotLifetime:
            return "control command shift 4 screenshot clipboard copy autosave expire delete time to live"
        case .tabWeather, .tabSystem, .tabBluetooth, .tabActions: return "island tabs pages"
        case .autoOffloadProjects, .projectOffloadDays, .restoreProjectsOnOpen, .groupColor, .projectColor:
            return "development project node_modules offload free space disk dependencies install restore cleanup"
        case .vaultAutoLock: return "password vault auto-lock timeout security"
        case .vaultKeyRemoval: return "password vault unplug security key"
        case .vaultClipboard: return "password vault copy paste security"
        case .passwordsInIsland: return "password vault login secure note yubikey"
        case .location: return "city search weather"
        case .units: return "temperature fahrenheit celsius wind"
        case .claudeHook, .codexHook, .cursorHook: return "hooks install integration agent config"
        case .approvalSound, .completionSound, .completionDuration: return "agent alerts"
        default: return ""
        }
    }
}

/// A page of the window: one of the fixed categories, or the page of an installed add-on.
enum SettingsDestination: Hashable {
    case category(SettingsCategory)
    case addon(String)
}

enum SettingsSearchResult: Identifiable, Equatable {
    case category(SettingsCategory)
    case setting(SettingID)
    /// An installed add-on's page.
    case addon(String)
    /// A setting on an add-on's page, by its title.
    case addonSetting(addon: String, title: String)

    var id: String {
        switch self {
        case .category(let category): return "category.\(category.rawValue)"
        case .setting(let setting): return "setting.\(setting.rawValue)"
        case .addon(let id): return "addon.\(id)"
        case .addonSetting(let id, let title): return "addon.\(id).\(title)"
        }
    }

    /// The page it's found on.
    var destination: SettingsDestination {
        switch self {
        case .category(let category): return .category(category)
        case .setting(let setting): return .category(setting.category)
        case .addon(let id), .addonSetting(let id, _): return .addon(id)
        }
    }

    /// Categories whose names match, then settings that match by name, then those that
    /// match by description or another word for them. Every word typed has to be found.
    /// The pages of installed add-ons are searched along with the rest.
    static func matching(_ query: String, addons: [AddonManager.Installed] = []) -> [SettingsSearchResult] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }

        func has(_ text: String) -> Bool {
            words.allSatisfy { text.localizedStandardContains($0) }
        }

        let categories = SettingsCategory.allCases
            .filter { $0 != .addon && has($0.title) }
            .map { SettingsSearchResult.category($0) }
        let pages = addons.filter { has($0.name) }.map { SettingsSearchResult.addon($0.id) }
        let named = SettingID.allCases.filter { has($0.title) }
        let described = SettingID.allCases.filter { setting in
            !named.contains(setting)
                && has([setting.title, setting.detail ?? "", setting.keywords, setting.category.title]
                    .joined(separator: " "))
        }
        let inAddons = addons.flatMap { addon in
            addon.settingTitles.filter { has($0) || has("\($0) \(addon.name)") }
                .map { SettingsSearchResult.addonSetting(addon: addon.id, title: $0) }
        }
        return categories + pages + (named + described).map { SettingsSearchResult.setting($0) } + inAddons
    }
}

/// What the window is showing. The sidebar and the page are separate pieces that share it.
@MainActor
final class SettingsNavigation: ObservableObject {
    private static let key = "settingsCategory"

    /// Remembered, so Settings opens where it was left.
    @Published private(set) var category = SettingsCategory(
        rawValue: UserDefaults.standard.string(forKey: SettingsNavigation.key) ?? ""
    ).flatMap { $0 == .addon ? nil : $0 } ?? .general {
        didSet { if category != .addon { UserDefaults.standard.set(category.rawValue, forKey: Self.key) } }
    }
    /// The add-on whose page is showing, when `category` is `.addon`.
    @Published private(set) var addonID: String?

    var destination: SettingsDestination {
        category == .addon ? .addon(addonID ?? "") : .category(category)
    }

    /// What's typed in the search field.
    @Published var query = ""
    @Published var selectedResult: String?
    /// A setting picked from the search results, lit up for a moment on its page.
    @Published private(set) var focus: SettingID?

    private var focusTask: Task<Void, Never>?

    func show(_ destination: SettingsDestination) {
        clearFocus()
        switch destination {
        case .category(let category):
            self.category = category
        case .addon(let id):
            addonID = id
            category = .addon
        }
    }

    func show(_ category: SettingsCategory) { show(.category(category)) }

    func open(_ result: SettingsSearchResult) {
        selectedResult = result.id
        show(result.destination)
        guard case .setting(let setting) = result else { return }

        focus = setting
        focusTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.focus = nil
        }
    }

    /// An add-on was removed while its page was showing.
    func leaveRemovedAddon(_ installed: [AddonManager.Installed]) {
        if category == .addon, !installed.contains(where: { $0.id == addonID }) { show(.addons) }
    }

    private func clearFocus() {
        focusTask?.cancel()
        focusTask = nil
        focus = nil
    }
}
