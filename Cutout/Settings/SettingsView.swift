import SwiftUI

/// The page beside the sidebar.
struct SettingsView: View {
    @ObservedObject var navigation: SettingsNavigation
    let settings: SettingsManager
    let weather: WeatherManager
    let calendar: CalendarManager
    let prepareIdleItem: (IdleItem) -> Void
    let notifications: NotificationMirror
    let calls: CallMonitor
    let discord: DiscordManager
    let claude: ClaudeHookIntegrationManager
    let codex: CodexHookIntegrationManager
    let cursor: CursorHookIntegrationManager
    let vault: VaultManager
    let openVault: () -> Void
    let testing: TestingCenter
    let projects: ProjectManager
    @ObservedObject var addons: AddonManager

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    init(navigation: SettingsNavigation, settings: SettingsManager, weather: WeatherManager,
         calendar: CalendarManager, prepareIdleItem: @escaping (IdleItem) -> Void,
         notifications: NotificationMirror, calls: CallMonitor,
         discord: DiscordManager, claude: ClaudeHookIntegrationManager,
         codex: CodexHookIntegrationManager, cursor: CursorHookIntegrationManager,
         vault: VaultManager, openVault: @escaping () -> Void, testing: TestingCenter, projects: ProjectManager,
         addons: AddonManager) {
        self.navigation = navigation
        self.settings = settings
        self.weather = weather
        self.calendar = calendar
        self.prepareIdleItem = prepareIdleItem
        self.notifications = notifications
        self.calls = calls
        self.discord = discord
        self.claude = claude
        self.codex = codex
        self.cursor = cursor
        self.vault = vault
        self.openVault = openVault
        self.testing = testing
        self.projects = projects
        self.addons = addons
    }

    var body: some View {
        ZStack {
            page
                // Each page starts at the top, and fades in over the last one.
                .id(navigation.destination)
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: navigation.destination)
        .environment(\.settingsFocus, navigation.focus)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var page: some View {
        switch navigation.category {
        case .general:
            GeneralSettingsPage(settings: settings)
        case .customization:
            AppearanceSettingsPage(settings: settings)
        case .idle:
            IdleSettingsPage(settings: settings, weather: weather, calendar: calendar, prepare: prepareIdleItem)
        case .music:
            MusicSettingsPage(settings: settings)
        case .animations:
            IndicatorsSettingsPage(settings: settings)
        case .calls:
            CallsSettingsPage(settings: settings, calls: calls, discord: discord)
        case .notifications:
            NotificationsSettingsPage(settings: settings, notifications: notifications)
        case .features:
            FeaturesSettingsPage(settings: settings)
        case .defaultApps:
            DefaultAppsSettingsPage(settings: settings)
        case .passwords:
            PasswordsSettingsPage(settings: settings, vault: vault, openVault: openVault)
        case .weather:
            WeatherSettingsPage(settings: settings, weather: weather)
        case .agents:
            AgentsSettingsPage(settings: settings, claude: claude, codex: codex, cursor: cursor)
        case .projects:
            ProjectsSettingsPage(settings: settings, projects: projects)
        case .testing:
            TestingSettingsPage(testing: testing, addons: addons)
        case .addons:
            AddonsSettingsPage(addons: addons)
        case .addon:
            if let addon = addons.installed.first(where: { $0.id == navigation.addonID }) {
                AddonSettingsPage(addons: addons, addon: addon)
            }
        }
    }
}
