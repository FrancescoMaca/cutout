//
//  ScreenshotRun.swift
//  Cutout
//
//  Puts the island into each of its pages and popups with the Testing page's made-up data, so
//  that the README's pictures can be taken without showing anyone's own songs, clipboard or files.
//  It runs once, in a copy started from the project's build folder, when there is a file called
//  `shot-request` next to it. Before each state it writes the state's name to `shot-state.txt` and
//  waits for the taker of the pictures to create `shot-ack`, so each state is held until it has
//  been captured.
//

import AppKit

@MainActor
final class ScreenshotRun {
    private let environment: AppEnvironment
    private let model: IslandModel
    private let folder: URL

    private var testing: TestingCenter { environment.testing }

    static func startIfRequested(environment: AppEnvironment, model: IslandModel) -> Task<Void, Never>? {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent()
        let request = folder.appendingPathComponent("shot-request")
        guard folder.lastPathComponent == "build",
              FileManager.default.fileExists(atPath: request.path) else { return nil }
        try? FileManager.default.removeItem(at: request)
        let run = ScreenshotRun(environment: environment, model: model, folder: folder)
        return Task { await run.run() }
    }

    private init(environment: AppEnvironment, model: IslandModel, folder: URL) {
        self.environment = environment
        self.model = model
        self.folder = folder
    }

    private func run() async {
        try? await Task.sleep(for: .seconds(15))
        let testing = self.testing
        testing.delay = 0
        environment.calendar.useSampleEvents()
        testing.reset()
        model.close()
        testing.playSong(.normal)
        testing.startTimer(.stopwatch)
        testing.sky = .rain
        testing.showWeather()
        await hold("closed-music", pause: 3)

        for (name, tab) in [("home", IslandTab.home), ("music", .music), ("timer", .timer), ("shelf", .shelf),
                            ("prompter", .prompter), ("settings", .settings), ("weather-rain", .weather)] {
            await page(name, tab)
        }
        testing.sky = .storm
        testing.updateWeather()
        await page("weather-storm", .weather)
        for (name, tab) in [("system", IslandTab.system), ("devices", .devices), ("actions", .actions),
                            ("launch", .launch), ("customize", .customize)] {
            await page(name, tab)
        }

        model.isPinned = false
        model.close()
        testing.removeTimers()
        testing.stopSong()
        await popup("call") { testing.startCall(elapsed: 65) }
        testing.endCall()
        await popup("notification") { testing.showNotification(.long) }
        await popup("device") { testing.showDevice(.earbuds) }
        await popup("volume") { testing.showIndicator(.volume) }
        await popup("charging") { testing.showCharging() }
        await popup("agent-approval") { testing.showAgentAlert(.accessRequest) }
        testing.dismissAgentAlert()
        await popup("agent-done") { testing.showAgentAlert(.completed) }
        testing.dismissAgentAlert()

        testing.reset()
        model.close()
        await hold("finished", pause: 1)
    }

    private func page(_ name: String, _ tab: IslandTab) async {
        model.open(tab)
        // Otherwise it closes by itself with the pointer elsewhere.
        model.isPinned = true
        await hold(name, pause: 3)
    }

    private func popup(_ name: String, _ show: () -> Void) async {
        model.close()
        try? await Task.sleep(for: .seconds(2))
        show()
        await hold(name, pause: 2)
    }

    /// Lets the state settle, names it, and waits until it has been captured.
    private func hold(_ name: String, pause: Int) async {
        try? await Task.sleep(for: .seconds(pause))
        let ack = folder.appendingPathComponent("shot-ack")
        try? FileManager.default.removeItem(at: ack)
        try? name.write(to: folder.appendingPathComponent("shot-state.txt"), atomically: true, encoding: .utf8)
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: ack.path) {
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return }
        }
    }
}
