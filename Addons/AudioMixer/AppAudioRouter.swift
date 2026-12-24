//
//  AppAudioRouter.swift
//  Cutout
//
//  Remembers the output and level chosen for each player, and keeps a tap running for the ones
//  that need it. An app left at full volume on the Mac's own output isn't touched at all.
//
//  This goes by app: two tabs of one browser share its setting.
//

import AppKit
import Combine
import CoreAudio

@MainActor
final class AppAudioRouter: ObservableObject {
    struct Route: Codable, Equatable {
        /// Nil follows the Mac's output.
        var outputUID: String?
        var volume: Double = 1

        var isDefault: Bool { outputUID == nil && volume >= 0.999 }
    }

    enum Problem: Equatable {
        case needsPermission, failed

        var message: String {
            switch self {
            case .needsPermission: return "Allow system audio recording for Cutout in Privacy & Security."
            case .failed: return "This app's sound couldn't be moved."
            }
        }
    }

    @Published private(set) var routes: [String: Route] = [:]
    @Published private(set) var problems: [String: Problem] = [:]

    private struct Running {
        let tap: AppAudioTap
        let processes: [AudioObjectID]
        let outputUID: String
    }

    private static let defaultsKey = "appAudioRoutes"
    /// A tap stays this long after its app goes quiet, so that pausing and resuming is seamless.
    /// Longer would keep the Mac from sleeping.
    private static let idleSeconds: TimeInterval = 30

    private var running: [String: Running] = [:]
    private var lastPlayed: [String: Date] = [:]
    private var lastVolume: [String: Double] = [:]
    private var idleCheck: Task<Void, Never>?
    private var listener: AudioObjectPropertyListenerBlock?
    private var wakeObserver: NSObjectProtocol?
    private var recorderObservers: [NSObjectProtocol] = []
    private var watchedProcesses: Set<AudioObjectID> = []
    private var isAsking = false
    private let controlQueue = DispatchQueue(label: "com.swondi.cutout.app-audio-control")
    private let defaults = UserDefaults.standard

    func start() {
        if let data = defaults.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([String: Route].self, from: data) {
            routes = saved.filter { !$0.value.isDefault }
        }
        if !routes.isEmpty {
            watch()
            reconcile()
        }
    }

    /// Gives every app its sound back.
    func shutDown() {
        idleCheck?.cancel()
        let taps = running.values.map(\.tap)
        running = [:]
        controlQueue.sync { taps.forEach { $0.stop() } }
    }

    func route(for app: String) -> Route { routes[app] ?? Route() }

    /// Every player back to the Mac's output at full volume.
    func resetAll() {
        routes = [:]
        problems = [:]
        defaults.removeObject(forKey: Self.defaultsKey)
        reconcile()
    }

    func setVolume(_ volume: Double, for app: String) {
        var route = route(for: app)
        route.volume = min(max(volume, 0), 1)
        if route.volume > 0.01 { lastVolume[app] = route.volume }
        set(route, for: app)
    }

    func toggleMute(_ app: String) {
        setVolume(route(for: app).volume > 0.01 ? 0 : lastVolume[app] ?? 1, for: app)
    }

    func setOutput(_ uid: String?, for app: String) {
        var route = route(for: app)
        route.outputUID = uid
        set(route, for: app)
    }

    private func set(_ route: Route, for app: String) {
        guard !app.isEmpty, route != self.route(for: app) else { return }
        routes[app] = route.isDefault ? nil : route
        defaults.set(try? JSONEncoder().encode(routes), forKey: Self.defaultsKey)
        // Chosen just now, so it is tried even if the app is paused.
        lastPlayed[app] = Date()
        watch()

        // Dragging the slider only changes the level of a tap that is already right.
        if let current = running[app], !route.isDefault, current.outputUID == outputUID(for: route) {
            current.tap.setVolume(route.volume)
            return
        }
        reconcile()
    }

    // MARK: - Keeping the taps right

    /// The chosen output, or the Mac's while the chosen one isn't connected.
    private func outputUID(for route: Route) -> String? {
        if let uid = route.outputUID, Self.device(uid: uid) != nil { return uid }
        return Self.defaultOutputUID()
    }

    private func reconcile() {
        let all = AudioProcesses.all()
        watch(processes: all)
        let defaultUID = Self.defaultOutputUID()
        var needsIdleCheck = false

        for app in Set(routes.keys).union(running.keys) {
            let route = route(for: app)
            let processes = all.filter { AudioProcesses.belongs($0, to: app) }.sorted()
            if processes.contains(where: AudioProcesses.isPlaying) {
                lastPlayed[app] = Date()
            } else if lastPlayed[app] != nil {
                needsIdleCheck = true
            }
            let isRecent = lastPlayed[app].map { Date().timeIntervalSince($0) < Self.idleSeconds } ?? false
            let uid = outputUID(for: route)
            // At full volume on the output it would use anyway, there is nothing to do.
            let changesSomething = route.volume < 0.999 || uid != defaultUID

            guard !route.isDefault, changesSomething, isRecent, !RecorderGuard.isActive, !processes.isEmpty, let uid else {
                stopTap(app)
                continue
            }

            if let current = running[app], current.processes == processes, current.outputUID == uid {
                current.tap.setVolume(route.volume)
            } else {
                startTap(app, processes: processes, outputUID: uid, volume: route.volume)
            }
        }

        idleCheck?.cancel()
        if needsIdleCheck && !running.isEmpty {
            idleCheck = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.idleSeconds + 1))
                guard !Task.isCancelled else { return }
                self?.reconcile()
            }
        }
    }

    private func startTap(_ app: String, processes: [AudioObjectID], outputUID: String, volume: Double) {
        switch AudioCapturePermission.status {
        case .granted:
            break
        case .denied:
            problems[app] = .needsPermission
            stopTap(app)
            return
        case .notAsked:
            guard !isAsking else { return }
            isAsking = true
            AudioCapturePermission.request { [weak self] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.isAsking = false
                        self?.reconcile()
                    }
                }
            }
            return
        }

        stopTap(app)
        let tap = AppAudioTap()
        tap.setVolume(volume)
        running[app] = Running(tap: tap, processes: processes, outputUID: outputUID)
        let name = NSRunningApplication.runningApplications(withBundleIdentifier: app).first?.localizedName ?? app

        controlQueue.async { [weak self] in
            let started = tap.start(processes: processes, outputUID: outputUID, name: name)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.running[app]?.tap === tap else { return }
                    if started {
                        self.problems[app] = nil
                    } else {
                        // Kept in `running`, so that it isn't tried again until something changes.
                        self.problems[app] = .failed
                    }
                }
            }
        }
    }

    private func stopTap(_ app: String) {
        if routes[app] == nil { problems[app] = nil }
        guard let old = running.removeValue(forKey: app) else { return }
        controlQueue.async { old.tap.stop() }
    }

    // MARK: - Watching for changes

    /// Nothing is watched until a player has been given a setting of its own.
    private func watch() {
        guard listener == nil else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.reconcile() }
        }
        self.listener = listener

        for selector in [kAudioHardwarePropertyProcessObjectList,
                         kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDevices] {
            var address = AudioProcesses.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
        watch(processes: AudioProcesses.all())
        recorderObservers = RecorderGuard.observe { [weak self] in self?.reconcile() }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                for app in Array(self.running.keys) { self.stopTap(app) }
                self.reconcile()
            }
        }
    }

    /// Says when each program starts or stops making sound.
    private func watch(processes: [AudioObjectID]) {
        guard let listener else { return }
        for process in processes where !watchedProcesses.contains(process) {
            for selector in [kAudioProcessPropertyIsRunning, kAudioProcessPropertyIsRunningOutput] {
                var address = AudioProcesses.address(selector)
                AudioObjectAddPropertyListenerBlock(process, &address, .main, listener)
            }
        }
        // A program that has gone takes its listeners with it.
        watchedProcesses = Set(processes)
    }

    // MARK: - Devices

    static func uid(of device: AudioDeviceID) -> String? {
        var address = AudioProcesses.address(kAudioDevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func device(uid: String) -> AudioDeviceID? {
        var address = AudioProcesses.address(kAudioHardwarePropertyTranslateUIDToDevice)
        var name = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        return status == noErr && device != AudioDeviceID(kAudioObjectUnknown) ? device : nil
    }

    private static func defaultOutputUID() -> String? {
        var address = AudioProcesses.address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr, device != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        return uid(of: device)
    }
}
