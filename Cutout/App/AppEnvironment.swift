import AppKit
import Combine

/// Owns every manager, and starts or stops the optional ones as settings change.
@MainActor
final class AppEnvironment {
    let settings = SettingsManager()

    let music = MusicManager()
    let audioOutput = AudioOutputMonitor()
    let appAudio = AppAudioRouter()
    let battery = BatteryManager()
    let brightness = BrightnessManager()
    let focus = FocusManager()
    let network = NetworkStatusManager()

    lazy var agents = AgentEventManager(settingsManager: settings)
    let claudeHooks = ClaudeHookIntegrationManager()
    let codexHooks = CodexHookIntegrationManager()
    let cursorHooks = CursorHookIntegrationManager()

    lazy var clipboard = ClipboardManager(settings: settings)
    lazy var screenshots = ScreenshotManager(settings: settings)
    lazy var projects = ProjectManager(settings: settings)
    lazy var weather = WeatherManager(settings: settings)
    let monitor = SystemMonitor()
    let fans = FanController()
    let bluetooth = BluetoothManager()
    let keepAwake = KeepAwakeManager()
    let mediaKeys = MediaKeyInterceptor()
    let launcher = AppLauncherManager()
    let shortcuts = ShortcutsManager()
    let timer = TimerManager()
    let shelf = ShelfManager()
    let fileJobs = FileJobCenter()
    let calendar = CalendarManager()
    let camera = CameraManager()
    let prompter = PrompterManager()
    let lyrics = LyricsStore()
    lazy var notchLyrics = NotchLyrics(music: music, settings: settings, store: lyrics)
    let notifications = NotificationMirror()
    let calls = CallMonitor()
    let discord = DiscordManager()
    lazy var vault = VaultManager(settings: settings)
    lazy var testing = TestingCenter(environment: self)
    lazy var spotlight = SpotlightController(settings: settings)

    private lazy var settingsWindow = SettingsWindowController(environment: self)
    /// The island, set once it exists.
    weak var island: IslandModel?
    private var cancellables = Set<AnyCancellable>()

    /// Opens the island on the Passwords page.
    func openVault() {
        guard let island else { return }
        vault.refresh()
        vault.noteActivity()
        island.open(.passwords)
        island.holdOpen = true
        island.setVaultPoppedOut(vault.phase == .noVault)
    }

    func openSettings(highlighting setting: SettingID? = nil) {
        settingsWindow.show(highlighting: setting)
    }

    /// Asks for what a newly added idle item needs, and loads its data right away.
    func prepareIdleItem(_ item: IdleItem) {
        switch item {
        case .weather:
            weather.refresh()
        case .event:
            calendar.refresh()
            if calendar.access == .notAsked { calendar.requestAccess() }
        default:
            break
        }
    }

    /// Each publisher sends its current value on subscribe, so this also does the initial start.
    func startFeatures() {
        // What a tool makes goes on the shelf, ready to drag out.
        fileJobs.onFiles = { [weak shelf = self.shelf] urls in shelf?.add(urls) }
        audioOutput.onOutputChange = { [weak music = self.music] in music?.outputDeviceChanged() }
        audioOutput.start()
        appAudio.start()
        projects.start()
        settings.addPrompterToSavedMenu()
        settings.addPasswordsToSavedMenu()
        fans.restore()
        settings.$enableClipboard
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled { self.clipboard.start() } else { self.clipboard.stop() }
            }
            .store(in: &cancellables)

        settings.$enableScreenshots
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled { self.screenshots.start() } else { self.screenshots.stop() }
            }
            .store(in: &cancellables)

        settings.$enableBluetooth
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled { self.bluetooth.start() } else { self.bluetooth.stop() }
            }
            .store(in: &cancellables)

        // The audio tap only runs while music is playing and the bars are wanted.
        music.$isPlaying
            .combineLatest(settings.$showMusic, settings.$reactiveBars)
            .receive(on: DispatchQueue.main)
            .sink { isPlaying, showsMusic, reactive in
                if showsMusic && reactive {
                    AudioLevelMonitor.shared.setActive(isPlaying)
                } else {
                    AudioLevelMonitor.shared.shutDown()
                }
            }
            .store(in: &cancellables)

        // CPU, memory and network are only sampled in the background while an idle item shows them.
        settings.$idleLeft
            .combineLatest(settings.$idleRight)
            .map { left, right in
                (left + right).compactMap(IdleItem.init(rawValue:)).contains { $0.needsSystemSampling }
            }
            .removeDuplicates()
            .sink { [weak self] needed in self?.monitor.setSampling(needed, for: .idle) }
            .store(in: &cancellables)

        settings.$nameBrowserCalls
            .removeDuplicates()
            .sink { [weak self] enabled in self?.calls.setNamesBrowserCalls(enabled) }
            .store(in: &cancellables)

        settings.$showCallerPhoto
            .removeDuplicates()
            .sink { [weak self] enabled in self?.calls.setShowsCallerPhoto(enabled) }
            .store(in: &cancellables)

        // With push to talk or a switched device the mic can close while you're still in the
        // channel, so Discord's own word keeps the call showing.
        calls.stillOnCall = { [weak discord = self.discord] call in discord?.isDescribing(call) ?? false }

        settings.$showCalls
            .removeDuplicates()
            .sink { [weak self] enabled in
                if enabled { self?.calls.start() } else { self?.calls.stop() }
                self?.discord.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // The island's indicator needs to hear of a key that macOS never gets to see.
        mediaKeys.onHandled = { isBrightness in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { ManualSystemControlMonitor.shared.noteHandledKey(isBrightness: isBrightness) }
            }
        }
        settings.$replaceSystemPopups
            .combineLatest(settings.$showSoundStatus, settings.$showBrightnessStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] replace, sound, brightness in
                self?.mediaKeys.configure(volume: replace && sound, brightness: replace && brightness)
            }
            .store(in: &cancellables)

        settings.$hideSystemBanners
            .removeDuplicates()
            .sink { [weak self] hides in self?.notifications.setHidesBanners(hides) }
            .store(in: &cancellables)

        settings.$fetchPhoneAppIcons
            .removeDuplicates()
            .sink { [weak self] fetches in self?.notifications.setFetchesPhoneAppIcons(fetches) }
            .store(in: &cancellables)

        settings.$mirrorNotifications
            .removeDuplicates()
            .sink { [weak self] enabled in
                if enabled { self?.notifications.start() } else { self?.notifications.stop() }
            }
            .store(in: &cancellables)

        settings.$enableQuickActions
            .removeDuplicates()
            .sink { [weak self] enabled in
                // With the tab hidden there would be no way to switch keep awake off.
                if !enabled { self?.keepAwake.deactivate() }
            }
            .store(in: &cancellables)
    }

    func stopFeatures() {
        // Locking also takes a copied password off the clipboard.
        vault.lock()
        cancellables.removeAll()
        clipboard.stop()
        screenshots.stop()
        projects.stop()
        bluetooth.stop()
        monitor.stopAll()
        fans.shutDown()
        camera.stop()
        notifications.stop()
        calls.stop()
        discord.setEnabled(false)
        AudioLevelMonitor.shared.shutDown()
        keepAwake.deactivate()
        mediaKeys.configure(volume: false, brightness: false)
    }
}
