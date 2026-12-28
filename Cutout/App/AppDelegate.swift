import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let environment = AppEnvironment()
    private lazy var model = IslandModel(environment: environment)
    private lazy var fileDrag = FileDragMonitor(
        screen: { [weak self] in self?.windowController.currentScreen() },
        isShelfOpen: { [weak self] in self?.model.isShelfShown == true },
        onChange: { [weak self] active in self?.model.fileDragChanged(active) })
    private lazy var windowController = NotchWindowController(environment: environment, model: model)
    private lazy var menuBarController = MenuBarController(environment: environment, model: model)
    private var startupTask: Task<Void, Never>?
    private var performanceRun: Task<Void, Never>?

    /// Opening Cutout again from Finder or Spotlight opens its settings. The island's own panel
    /// always counts as a visible window, so that flag says nothing here.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        environment.openSettings()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // The model subscribes to events, so create it before anything starts publishing.
        windowController.show()
        menuBarController.install()

        fileDrag.start()
        environment.agents.start()
        environment.music.start()
        environment.network.start()
        environment.startFeatures()
        environment.addons.context.screen = { [weak self] in self?.windowController.currentScreen() }
        environment.addons.context.island = { [weak self] in self?.model }
        environment.addons.context.pinnedSpace = { [weak self] in self?.windowController.pinnedSpace }
        environment.addons.context.openSettings = { [weak environment] id in environment?.openSettings(addon: id) }
        environment.addons.context.isInstalled = { [weak environment] id in environment?.addons.isInstalled(id) ?? false }
        environment.addons.context.perform = { [weak environment] action, id in environment?.addons.perform(action, on: id) }
        environment.addons.start()

        // These two touch private system services, so give the window a moment first.
        startupTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.environment.focus.start()

            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self.environment.brightness.start()
            await DefaultApps.reapply(self.environment.settings.defaultAppRules)
        }

        performanceRun = PerformanceRun.startIfRequested(environment: environment, model: model)
            ?? ScreenshotRun.startIfRequested(environment: environment, model: model)
    }

    func applicationWillTerminate(_ notification: Notification) {
        startupTask?.cancel()
        performanceRun?.cancel()
        environment.addons.stopAll()
        environment.stopFeatures()
        environment.music.stop()
        environment.agents.stop()
        environment.focus.stop()
        environment.brightness.stop()
        environment.network.stop()
    }
}
