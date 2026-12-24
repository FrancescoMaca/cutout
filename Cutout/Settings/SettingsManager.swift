import Foundation
import Combine
import ServiceManagement

enum DisplayTarget: String, CaseIterable, Identifiable {
    case builtIn
    case main

    var id: String { rawValue }
    var title: String { self == .builtIn ? "Built-in display" : "Main display" }
}

/// What handles ⌘Space.
enum SpotlightMode: String, CaseIterable, Identifiable {
    /// Cutout's own search.
    case on
    /// The Mac's Spotlight, left alone.
    case native
    /// Nothing is bound to ⌘Space.
    case disabled

    var id: String { rawValue }
    var title: String {
        switch self {
        case .on: return "On"
        case .native: return "Native"
        case .disabled: return "Disabled"
        }
    }
}

enum TemperatureUnit: String, CaseIterable, Identifiable {
    case fahrenheit
    case celsius

    var id: String { rawValue }
    var title: String { self == .fahrenheit ? "°F, mph" : "°C, km/h" }
}

/// What happens to copied text that looks private.
enum SensitiveClipboardAction: String, CaseIterable, Identifiable {
    case keepInMemory
    case doNotSave

    var id: String { rawValue }
    var title: String {
        switch self {
        case .keepInMemory: return "Keep in Memory Only"
        case .doNotSave: return "Don't Save to History"
        }
    }
}

@MainActor
final class SettingsManager: ObservableObject {
    private static let store = UserDefaults.standard

    private static func value<T>(_ key: String, _ fallback: T) -> T {
        store.object(forKey: key) as? T ?? fallback
    }

    private func save(_ value: Any, _ key: String) {
        Self.store.set(value, forKey: key)
    }

    // MARK: General
    @Published var islandWidth: Double = SettingsManager.value("islandWidth", 318) { didSet { save(islandWidth, "islandWidth") } }
    @Published var displayTarget = DisplayTarget(rawValue: SettingsManager.value("displayTarget", "")) ?? .builtIn {
        didSet { save(displayTarget.rawValue, "displayTarget") }
    }
    @Published var openOnHover: Bool = SettingsManager.value("openOnHover", false) { didSet { save(openOnHover, "openOnHover") } }
    @Published var hideForFullScreenVideo: Bool = SettingsManager.value("hideForFullScreenVideo", true) {
        didSet { save(hideForFullScreenVideo, "hideForFullScreenVideo") }
    }
    @Published var enableHaptics: Bool = SettingsManager.value("enableHaptics", true) { didSet { save(enableHaptics, "enableHaptics") } }
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled {
        didSet { applyLaunchAtLogin() }
    }

    /// Handles the volume and brightness keys itself, so macOS has no pop-up of its own to show.
    @Published var replaceSystemPopups: Bool = SettingsManager.value("replaceSystemPopups", true) {
        didSet { save(replaceSystemPopups, "replaceSystemPopups") }
    }

    // MARK: Spotlight
    @Published var spotlightMode = SpotlightMode(rawValue: SettingsManager.value("spotlightMode", "")) ?? .native {
        didSet { save(spotlightMode.rawValue, "spotlightMode") }
    }
    /// Looks up iPhone apps in the App Store as you type, which sends what you typed to Apple.
    /// Which search web: opens in the browser.
    @Published var spotlightWebEngine: String = SettingsManager.value("spotlightWebEngine", WebSearchEngine.google.rawValue) {
        didSet { save(spotlightWebEngine, "spotlightWebEngine") }
    }
    /// "island" follows the island's own background. Otherwise a SpotlightLook name.
    @Published var spotlightLook: String = SettingsManager.value("spotlightLook", SpotlightLook.island.rawValue) {
        didSet { save(spotlightLook, "spotlightLook") }
    }
    @Published var spotlightClarity: Double = SettingsManager.value("spotlightClarity", 0.6) {
        didSet { save(spotlightClarity, "spotlightClarity") }
    }
    @Published var spotlightPhoneApps: Bool = SettingsManager.value("spotlightPhoneApps", true) {
        didSet { save(spotlightPhoneApps, "spotlightPhoneApps") }
    }

    // MARK: Customization
    @Published var edgeColor = IslandEdgeColor(rawValue: SettingsManager.value("edgeColor", "")) ?? .automatic {
        didSet { save(edgeColor.rawValue, "edgeColor") }
    }
    @Published var edgeClearance: Double = SettingsManager.value("edgeClearance", 3) {
        didSet { save(edgeClearance, "edgeClearance") }
    }
    @Published var islandTheme = IslandTheme.background(named: SettingsManager.value("islandTheme", "")) {
        didSet { save(islandTheme.rawValue, "islandTheme") }
    }
    /// Glass in the artwork's color wherever the playing song is shown, whatever the background.
    @Published var songGlowOnMusic: Bool = SettingsManager.value("songGlowOnMusic", true) {
        didSet { save(songGlowOnMusic, "songGlowOnMusic") }
    }

    /// How much shows through the glass themes, from 0 to 1.
    @Published var glassClarity: Double = SettingsManager.value("glassClarity", 0.6) {
        didSet { save(glassClarity, "glassClarity") }
    }
    @Published var glassOnPreview: Bool = SettingsManager.value("glassOnPreview", false) {
        didSet { save(glassOnPreview, "glassOnPreview") }
    }

    // MARK: Music & battery
    @Published var showMusic: Bool = SettingsManager.value("showMusic", true) { didSet { save(showMusic, "showMusic") } }
    @Published var musicPreviewDuration: Double = SettingsManager.value("musicPreviewDuration", 2) {
        didSet { save(musicPreviewDuration, "musicPreviewDuration") }
    }
    /// Keeps two lines of lyrics under the closed island while Apple Music plays.
    @Published var notchLyrics: Bool = SettingsManager.value("notchLyrics", false) {
        didSet { save(notchLyrics, "notchLyrics") }
    }
    /// The language lyrics are translated into, as a language code such as "en". Empty for none.
    @Published var lyricsTranslation: String = SettingsManager.value("lyricsTranslation", "") {
        didSet { save(lyricsTranslation, "lyricsTranslation") }
    }
    /// Which app opens which file extension, chosen under Default Apps.
    @Published var defaultAppRules: [DefaultAppRule] = {
        (SettingsManager.store.data(forKey: "defaultAppRules")).flatMap { try? JSONDecoder().decode([DefaultAppRule].self, from: $0) } ?? []
    }() {
        didSet { if let data = try? JSONEncoder().encode(defaultAppRules) { save(data, "defaultAppRules") } }
    }
    /// Extensions added by hand, beside the built-in categories.
    @Published var defaultAppListed: [String] = SettingsManager.value("defaultAppListed", [String]()) {
        didSet { save(defaultAppListed, "defaultAppListed") }
    }
    /// What translates the lyrics: "apple" (on this Mac) or "gemini" (an OpenAI-compatible endpoint).
    @Published var lyricsEngine: String = SettingsManager.value("lyricsEngine", "apple") {
        didSet { save(lyricsEngine, "lyricsEngine") }
    }
    @Published var geminiEndpoint: String = SettingsManager.value("geminiEndpoint", GeminiTranslator.defaultEndpoint) {
        didSet { save(geminiEndpoint, "geminiEndpoint") }
    }
    @Published var geminiModel: String = SettingsManager.value("geminiModel", GeminiTranslator.defaultModel) {
        didSet { save(geminiModel, "geminiModel") }
    }
    /// Bumped when the API key is saved, so a translation that failed for want of it is tried again.
    @Published var geminiKeyVersion = 0
    @Published var enableSpotifyAppleScriptControl: Bool = SettingsManager.value("spotifyAppleScript", false) {
        didSet { save(enableSpotifyAppleScriptControl, "spotifyAppleScript") }
    }
    @Published var reactiveBars: Bool = SettingsManager.value("reactiveBars", true) {
        didSet { save(reactiveBars, "reactiveBars") }
    }
    @Published var showBattery: Bool = SettingsManager.value("showBattery", true) { didSet { save(showBattery, "showBattery") } }
    @Published var lowBatteryThreshold: Int = SettingsManager.value("lowBatteryThreshold", 20) {
        didSet { save(lowBatteryThreshold, "lowBatteryThreshold") }
    }

    // MARK: On idle
    /// Raw values of the items kept on each side of the closed island, in order.
    @Published var idleLeft: [String] = SettingsManager.value("idleLeft", []) { didSet { save(idleLeft, "idleLeft") } }
    @Published var idleRight: [String] = SettingsManager.value(
        "idleRight", SettingsManager.value("showBattery", true) ? [IdleItem.battery.rawValue] : []
    ) { didSet { save(idleRight, "idleRight") } }
    @Published var keepIdleItemsDuringActivity: Bool = SettingsManager.value("keepIdleItems", false) {
        didSet { save(keepIdleItemsDuringActivity, "keepIdleItems") }
    }
    /// How many of a call, timers and music the closed island shows side by side.
    @Published var maxLiveActivities: Int = SettingsManager.value("maxLiveActivities", 2) {
        didSet { save(maxLiveActivities, "maxLiveActivities") }
    }

    func idleItems(on side: IdleSide) -> [IdleItem] {
        switch side {
        case .left: return idleLeft.compactMap(IdleItem.init(rawValue:))
        case .right: return idleRight.compactMap(IdleItem.init(rawValue:))
        case .off: return []
        }
    }

    func idleSide(of item: IdleItem) -> IdleSide {
        if idleLeft.contains(item.rawValue) { return .left }
        return idleRight.contains(item.rawValue) ? .right : .off
    }

    func canPlace(_ item: IdleItem, on side: IdleSide) -> Bool {
        guard side != .off else { return true }
        let items = idleItems(on: side).filter { $0 != item } + [item]
        return items.count <= IdleItem.maxPerSide && IdleItem.width(of: items) <= IdleItem.maxSideWidth
    }

    func place(_ item: IdleItem, on side: IdleSide) {
        guard idleSide(of: item) != side, canPlace(item, on: side) else { return }
        var left = idleLeft.filter { $0 != item.rawValue }
        var right = idleRight.filter { $0 != item.rawValue }
        if side == .left { left.append(item.rawValue) }
        if side == .right { right.append(item.rawValue) }
        // Saving both keeps them in step, including a right side that was still the default.
        idleLeft = left
        idleRight = right
    }

    // MARK: Status animations
    @Published var showSoundStatus: Bool = SettingsManager.value("showSoundStatus", true) { didSet { save(showSoundStatus, "showSoundStatus") } }
    @Published var showBrightnessStatus: Bool = SettingsManager.value("showBrightnessStatus", true) {
        didSet { save(showBrightnessStatus, "showBrightnessStatus") }
    }
    @Published var showStatusPercent: Bool = SettingsManager.value("showStatusPercent", false) {
        didSet { save(showStatusPercent, "showStatusPercent") }
    }
    @Published var showFocusAnimations: Bool = SettingsManager.value("showFocusAnimations", true) {
        didSet { save(showFocusAnimations, "showFocusAnimations") }
    }
    @Published var focusAnimationDuration: Double = SettingsManager.value("focusAnimationDuration", 2) {
        didSet { save(focusAnimationDuration, "focusAnimationDuration") }
    }
    @Published var showNetworkStatus: Bool = SettingsManager.value("showNetworkStatus", true) {
        didSet { save(showNetworkStatus, "showNetworkStatus") }
    }

    // MARK: Features
    @Published var mirrorNotifications: Bool = SettingsManager.value("mirrorNotifications", true) {
        didSet { save(mirrorNotifications, "mirrorNotifications") }
    }
    @Published var showCalls: Bool = SettingsManager.value("showCalls", true) { didSet { save(showCalls, "showCalls") } }
    @Published var nameBrowserCalls: Bool = SettingsManager.value("nameBrowserCalls", true) {
        didSet { save(nameBrowserCalls, "nameBrowserCalls") }
    }
    @Published var showCallerPhoto: Bool = SettingsManager.value("showCallerPhoto", true) {
        didSet { save(showCallerPhoto, "showCallerPhoto") }
    }
    @Published var hideSystemBanners: Bool = SettingsManager.value("hideSystemBanners", true) {
        didSet { save(hideSystemBanners, "hideSystemBanners") }
    }
    @Published var fetchPhoneAppIcons: Bool = SettingsManager.value("fetchPhoneAppIcons", true) {
        didSet { save(fetchPhoneAppIcons, "fetchPhoneAppIcons") }
    }
    @Published var enableClipboard: Bool = SettingsManager.value("enableClipboard", true) { didSet { save(enableClipboard, "enableClipboard") } }
    @Published var persistClipboard: Bool = SettingsManager.value("persistClipboard", false) { didSet { save(persistClipboard, "persistClipboard") } }
    @Published var clipboardLimit: Int = SettingsManager.value("clipboardLimit", 40) { didSet { save(clipboardLimit, "clipboardLimit") } }
    @Published var sensitiveClipboardAction = SensitiveClipboardAction(
        rawValue: SettingsManager.value("sensitiveClipboardAction", "")
    ) ?? .keepInMemory {
        didSet { save(sensitiveClipboardAction.rawValue, "sensitiveClipboardAction") }
    }
    @Published var hideSensitiveClipboard: Bool = SettingsManager.value("hideSensitiveClipboard", true) {
        didSet { save(hideSensitiveClipboard, "hideSensitiveClipboard") }
    }
    /// How long a sensitive item stays in the history. 0 means until Cutout quits.
    @Published var sensitiveClipboardMinutes: Int = SettingsManager.value("sensitiveClipboardMinutes", 15) {
        didSet { save(sensitiveClipboardMinutes, "sensitiveClipboardMinutes") }
    }
    @Published var clearSensitiveOnLock: Bool = SettingsManager.value("clearSensitiveOnLock", true) {
        didSet { save(clearSensitiveOnLock, "clearSensitiveOnLock") }
    }
    @Published var warnWhenSensitiveSkipped: Bool = SettingsManager.value("warnWhenSensitiveSkipped", true) {
        didSet { save(warnWhenSensitiveSkipped, "warnWhenSensitiveSkipped") }
    }
    /// How many rows of files the shelf shows under the island: 1 or 2.
    @Published var shelfRows: Int = min(max(SettingsManager.value("shelfRows", 1), 1), 2) {
        didSet { save(shelfRows, "shelfRows") }
    }
    @Published var enableScreenshots: Bool = SettingsManager.value("enableScreenshots", true) {
        didSet { save(enableScreenshots, "enableScreenshots") }
    }
    /// Screenshots copied to the clipboard (Control-Command-Shift-4) are saved and announced.
    @Published var saveClipboardScreenshots: Bool = SettingsManager.value("saveClipboardScreenshots", true) {
        didSet { save(saveClipboardScreenshots, "saveClipboardScreenshots") }
    }
    /// How long those are kept, in minutes. 0 keeps them until they are removed by hand.
    @Published var clipboardScreenshotMinutes: Int = SettingsManager.value("clipboardScreenshotMinutes", 15) {
        didSet { save(clipboardScreenshotMinutes, "clipboardScreenshotMinutes") }
    }
    /// Whether projects nobody has touched for a while give back the space of their rebuildable folders.
    @Published var autoOffloadProjects: Bool = SettingsManager.value("autoOffloadProjects", false) {
        didSet { save(autoOffloadProjects, "autoOffloadProjects") }
    }
    @Published var projectOffloadDays: Int = SettingsManager.value("projectOffloadDays", 14) {
        didSet { save(projectOffloadDays, "projectOffloadDays") }
    }
    /// Puts a project's folders back as soon as it is opened in an editor or a terminal.
    @Published var restoreProjectsOnOpen: Bool = SettingsManager.value("restoreProjectsOnOpen", true) {
        didSet { save(restoreProjectsOnOpen, "restoreProjectsOnOpen") }
    }
    /// Colors of groups and projects in the Project Browser, as hex.
    @Published var groupColorHex: String = SettingsManager.value("groupColorHex", "#0A84FF") {
        didSet { save(groupColorHex, "groupColorHex") }
    }
    @Published var projectColorHex: String = SettingsManager.value("projectColorHex", "#B39DFF") {
        didSet { save(projectColorHex, "projectColorHex") }
    }
    /// Empty means "follow the macOS screenshot location".
    @Published var screenshotFolderPath: String = SettingsManager.value("screenshotFolderPath", "") {
        didSet { save(screenshotFolderPath, "screenshotFolderPath") }
    }
    @Published var enableWeather: Bool = SettingsManager.value("enableWeather", true) { didSet { save(enableWeather, "enableWeather") } }
    @Published var temperatureUnit = TemperatureUnit(rawValue: SettingsManager.value("temperatureUnit", "")) ??
        (Locale.current.measurementSystem == .us ? .fahrenheit : .celsius) {
        didSet { save(temperatureUnit.rawValue, "temperatureUnit") }
    }
    @Published var enableSystemMonitor: Bool = SettingsManager.value("enableSystemMonitor", true) {
        didSet { save(enableSystemMonitor, "enableSystemMonitor") }
    }
    @Published var enableBluetooth: Bool = SettingsManager.value("enableBluetooth", true) { didSet { save(enableBluetooth, "enableBluetooth") } }
    @Published var enableQuickActions: Bool = SettingsManager.value("enableQuickActions", true) {
        didSet { save(enableQuickActions, "enableQuickActions") }
    }

    // MARK: Passwords
    @Published var enablePasswords: Bool = SettingsManager.value("enablePasswords", true) {
        didSet { save(enablePasswords, "enablePasswords") }
    }
    @Published var vaultAutoLockMinutes: Int = SettingsManager.value("vaultAutoLockMinutes", 5) {
        didSet { save(vaultAutoLockMinutes, "vaultAutoLockMinutes") }
    }
    @Published var vaultLockOnKeyRemoval: Bool = SettingsManager.value("vaultLockOnKeyRemoval", true) {
        didSet { save(vaultLockOnKeyRemoval, "vaultLockOnKeyRemoval") }
    }
    @Published var vaultClipboardSeconds: Int = SettingsManager.value("vaultClipboardSeconds", 30) {
        didSet { save(vaultClipboardSeconds, "vaultClipboardSeconds") }
    }

    // MARK: Menu & timer
    /// Raw values of the pages in the island's menu, in order.
    @Published var menuTabs: [String] = SettingsManager.value("menuTabs", IslandTab.defaultMenu.map(\.rawValue)) {
        didSet { save(menuTabs, "menuTabs") }
    }
    /// Paths of the apps on the Quick Launch page, in order.
    @Published var quickLaunchApps: [String] = SettingsManager.value("quickLaunchApps", [String]()) {
        didSet { save(quickLaunchApps, "quickLaunchApps") }
    }
    @Published var customTimerMinutes: Int = SettingsManager.value("customTimerMinutes", 25) {
        didSet { save(customTimerMinutes, "customTimerMinutes") }
    }

    /// Adds Prompter, once, to a menu that was customized before the page existed.
    func addPrompterToSavedMenu() {
        let key = "addedPrompterToMenu"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        // A new install starts with the default menu, which leaves this page for the user to add.
        guard Self.store.object(forKey: "menuTabs") != nil else { return }

        var tabs = orderedMenu
        guard !tabs.contains(.prompter), tabs.count < IslandTab.menuLimit else { return }
        let index = tabs.firstIndex(of: .clipboard).map { $0 + 1 } ?? tabs.count
        tabs.insert(.prompter, at: index)
        menuTabs = tabs.map(\.rawValue)
    }

    /// Adds Passwords, once, to a menu with room for it that was saved before the page existed.
    func addPasswordsToSavedMenu() {
        let key = "addedPasswordsToMenu"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard Self.store.object(forKey: "menuTabs") != nil else { return }

        var tabs = orderedMenu
        guard !tabs.contains(.passwords), tabs.count < IslandTab.menuLimit else { return }
        let index = tabs.firstIndex(of: .clipboard).map { $0 + 1 } ?? tabs.count
        tabs.insert(.passwords, at: index)
        menuTabs = tabs.map(\.rawValue)
    }

    /// False when the feature behind a page has been switched off.
    func isAvailable(_ tab: IslandTab) -> Bool {
        switch tab {
        case .home, .music, .timer, .shelf, .prompter, .settings, .launch, .customize: return true
        case .clipboard: return enableClipboard
        case .passwords: return enablePasswords
        case .screenshots: return enableScreenshots
        case .weather: return enableWeather
        case .system: return enableSystemMonitor
        case .devices: return enableBluetooth
        case .actions: return enableQuickActions
        }
    }

    /// The saved menu with Home guaranteed to be there. Customize is added by the menu bar itself.
    var orderedMenu: [IslandTab] {
        var seen = Set<IslandTab>()
        var tabs = menuTabs.compactMap(IslandTab.init(rawValue:)).filter { $0 != .customize && seen.insert($0).inserted }
        if !tabs.contains(.home) { tabs.insert(.home, at: 0) }
        return tabs
    }

    var visibleMenu: [IslandTab] {
        orderedMenu.filter { isAvailable($0) }
    }

    func toggleInMenu(_ tab: IslandTab) {
        guard tab != .home, tab != .customize else { return }
        var tabs = orderedMenu
        if let index = tabs.firstIndex(of: tab) {
            tabs.remove(at: index)
        } else if tabs.count < IslandTab.menuLimit {
            tabs.append(tab)
        }
        menuTabs = tabs.map(\.rawValue)
    }

    func moveInMenu(_ tab: IslandTab, by offset: Int) {
        var tabs = orderedMenu
        guard let index = tabs.firstIndex(of: tab), tabs.indices.contains(index + offset) else { return }
        tabs.swapAt(index, index + offset)
        menuTabs = tabs.map(\.rawValue)
    }

    func resetMenu() {
        menuTabs = IslandTab.defaultMenu.map(\.rawValue)
    }

    // MARK: Agent alerts (property names match what AgentEventManager reads)
    @Published var enableCodexApprovalAlertSound: Bool = SettingsManager.value("agentApprovalSound", false) {
        didSet { save(enableCodexApprovalAlertSound, "agentApprovalSound") }
    }
    @Published var enableCodexCompletedAlertSound: Bool = SettingsManager.value("agentCompletedSound", false) {
        didSet { save(enableCodexCompletedAlertSound, "agentCompletedSound") }
    }
    @Published var codexCompletedAlertDuration: Double = SettingsManager.value("agentCompletedDuration", 2.2) {
        didSet { save(codexCompletedAlertDuration, "agentCompletedDuration") }
    }

    @Published private(set) var launchAtLoginError: String?

    private func applyLaunchAtLogin() {
        let isEnabled = SMAppService.mainApp.status == .enabled
        guard launchAtLogin != isEnabled else { return }

        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
    }
}
