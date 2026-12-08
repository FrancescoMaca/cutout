//
//  PerformanceRun.swift
//  Cutout
//
//  Puts the island through its states with the Testing page's made-up data, and measures what
//  each one costs. It runs once, in a copy started from the project's build folder, when there
//  is a file called `perf-request` next to it. The results go to `perf-report.txt`.
//

import AppKit

@MainActor
final class PerformanceRun {
    private let environment: AppEnvironment
    private let model: IslandModel
    private let report: URL
    private var lines: [String] = []

    private var testing: TestingCenter { environment.testing }

    /// Nil unless a run was asked for.
    static func startIfRequested(environment: AppEnvironment, model: IslandModel) -> Task<Void, Never>? {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent()
        let request = folder.appendingPathComponent("perf-request")
        guard folder.lastPathComponent == "build",
              FileManager.default.fileExists(atPath: request.path) else { return nil }
        // Asked for once. The next launch is an ordinary one.
        try? FileManager.default.removeItem(at: request)

        let performance = PerformanceRun(environment: environment, model: model,
                                         report: folder.appendingPathComponent("perf-report.txt"))
        return Task { await performance.run() }
    }

    private init(environment: AppEnvironment, model: IslandModel, report: URL) {
        self.environment = environment
        self.model = model
        self.report = report
    }

    // MARK: - The run

    private func run() async {
        // Launching costs far more than anything after it, so that is left out.
        await wait(20)
        guard !Task.isCancelled else { return }

        // For the steps below to hold on to.
        let model = self.model
        let testing = self.testing

        let delay = testing.delay
        let sky = testing.sky
        testing.delay = 0
        testing.reset()
        model.close()

        let settings = environment.settings
        lines = [
            "Cutout performance run, \(Date())",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "theme: \(settings.islandTheme), edge color: \(settings.edgeColor)",
            "real player at the start: has a song \(environment.music.hasNowPlayingContent), "
                + "playing \(environment.music.isPlaying)",
            "CPU is this process only, as a percentage of one core. Helpers aren't counted.",
            ""
        ]
        save()

        await measure("closed, as found", seconds: 30)

        testing.playSong(.normal)
        await measure("closed, test song", seconds: 30)

        await measurePage(.home, "open: home")
        await measurePage(.music, "open: music, test song")

        testing.startTimer(.stopwatch)
        await measurePage(.timer, "open: timer, stopwatch running")

        if settings.enableWeather {
            testing.sky = .rain
            testing.showWeather()
            await measurePage(.weather, "open: weather, rain")
            testing.sky = .storm
            testing.updateWeather()
            await measurePage(.weather, "open: weather, thunderstorm")
        }
        if settings.enableSystemMonitor {
            await measurePage(.system, "open: system monitor")
        }

        model.close()
        testing.startCall(elapsed: 65)
        await measure("closed, song + stopwatch + call", seconds: 30)
        testing.endCall()
        testing.removeTimers()

        let pages: [IslandTab] = [.home, .music, .timer]
        await measure("opening and closing every second", seconds: 30, settle: 0) { second in
            if second % 2 == 0 {
                model.open(pages[(second / 2) % pages.count])
                model.isPinned = true
            } else {
                model.close()
            }
        }

        model.close()
        await measure("popups, one every 4 seconds", seconds: 48, settle: 2) { second in
            guard second % 4 == 0 else { return }
            switch (second / 4) % 6 {
            case 0: testing.showNotification(.long)
            case 1: testing.showDevice(hasLongName: false)
            case 2: testing.showIndicator(.volume)
            case 3: testing.showIndicator(.brightness)
            case 4: testing.showNetwork(.wifiConnected)
            default: testing.showCharging()
            }
        }

        testing.reset()
        model.close()
        await measure("closed, after all of it", seconds: 30, settle: 8)

        testing.sky = sky
        testing.delay = delay
        lines.append("")
        lines.append(Task.isCancelled ? "STOPPED EARLY" : "FINISHED")
        save()

        environment.notifications.received.send(IslandNotification(
            id: "cutout-performance-done", appName: "Cutout", title: "Performance test finished",
            subtitle: "", body: "You can use your Mac again.", isFromPhone: false))
    }

    private func measurePage(_ tab: IslandTab, _ name: String) async {
        model.open(tab)
        // Otherwise it closes by itself with the pointer elsewhere.
        model.isPinned = true
        await measure(name, seconds: 15)
    }

    /// - Parameters:
    ///   - settle: Seconds to leave out while the island gets into position.
    ///   - step: Called before each second that is measured.
    private func measure(_ name: String, seconds: Int, settle: Int = 3,
                                  step: ((Int) -> Void)? = nil) async {
        await wait(settle)
        guard !Task.isCancelled else { return }

        let start = Usage.now()
        var last = start
        var busiest = 0.0
        var largest = start.memory
        var wasPointedAt = false

        for second in 0..<seconds {
            step?(second)
            await wait(1)
            guard !Task.isCancelled else { return }
            let next = Usage.now()
            busiest = max(busiest, next.percentage(since: last))
            largest = max(largest, next.memory)
            wasPointedAt = wasPointedAt || model.isHovered
            last = next
        }

        let elapsed = max(last.time - start.time, 0.001)
        let wakeups = Double(last.wakeups &- start.wakeups) / elapsed
        var line = name.padding(toLength: 36, withPad: " ", startingAt: 0)
        line += String(format: " cpu avg %5.1f%%  busiest second %5.1f%%", last.percentage(since: start), busiest)
        line += String(format: "  memory %6.1f MB (most %6.1f)", last.memory, largest)
        line += String(format: "  wakeups/s %6.0f", wakeups)
        line += "  ended \(model.mode)"
        if model.mode == .expanded { line += " on \(model.selectedTab.rawValue)" }
        if wasPointedAt { line += "  POINTER WAS ON THE ISLAND" }
        lines.append(line)
        save()
    }

    private func wait(_ seconds: Int) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// Saved after every step, so that a run cut short still says something.
    private func save() {
        try? lines.joined(separator: "\n").write(to: report, atomically: true, encoding: .utf8)
    }
}

/// What this process has used so far.
private struct Usage {
    /// Seconds since the Mac started, not counting sleep.
    let time: Double
    let processor: Double
    /// In megabytes, counted the way Activity Monitor counts it.
    let memory: Double
    let wakeups: UInt64

    func percentage(since earlier: Usage) -> Double {
        (processor - earlier.processor) / max(time - earlier.time, 0.001) * 100
    }

    static func now() -> Usage {
        var resources = rusage()
        getrusage(RUSAGE_SELF, &resources)
        let user = Double(resources.ru_utime.tv_sec) + Double(resources.ru_utime.tv_usec) / 1_000_000
        let system = Double(resources.ru_stime.tv_sec) + Double(resources.ru_stime.tv_usec) / 1_000_000

        var memory = task_vm_info_data_t()
        var memoryCount = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &memory) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(memoryCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &memoryCount)
            }
        }

        var power = task_power_info_data_t()
        var powerCount = mach_msg_type_number_t(
            MemoryLayout<task_power_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &power) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(powerCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), $0, &powerCount)
            }
        }

        return Usage(
            time: Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000,
            processor: user + system,
            memory: Double(memory.phys_footprint) / 1_048_576,
            wakeups: power.task_interrupt_wakeups
        )
    }
}
