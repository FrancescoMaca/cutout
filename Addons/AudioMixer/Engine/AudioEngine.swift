//
//  AudioEngine.swift
//  Cutout
//
//  The one place the audio state lives. It owns the configuration, works out which graphs have to
//  run from it, starts and stops them as apps, devices and settings change, and gives everything
//  else (the island, the windows on every display, automation, the local API) the same view of it.
//
//  An app that has nothing changed is never touched, and nothing runs at all while the add-on is
//  off, while a screen recorder is open, or while the Mac sleeps: the Mac's sound is then exactly
//  what it would be without Cutout.
//

import AppKit
import AVFoundation
import Combine
import CoreAudio

struct AppSource: Identifiable, Equatable {
    let id: String          // the bundle id
    var name: String
    var isPlaying: Bool
    var isLive: Bool        // has audio processes right now
    var endpoint: String { Endpoint.app(id) }
}

struct AudioEvent {
    let name: String
    let info: [String: Any]
}

@MainActor
final class AudioEngine: ObservableObject {
    // MARK: State everyone reads

    @Published private(set) var config = AudioConfig()
    @Published private(set) var devices: [AudioDeviceInfo] = []
    @Published private(set) var apps: [AppSource] = []
    @Published var problems: [String: String] = [:]
    @Published private(set) var pausedReason: String?
    /// Bumped when the shape of what is running changes, so windows can redraw routing.
    @Published private(set) var graphRevision = 0
    @Published var recordings: [ActiveRecording] = []
    @Published var clipsPlaying: Set<String> = []

    let events = PassthroughSubject<AudioEvent, Never>()
    let bank = MeterBank()
    let paths = AudioPaths()

    // MARK: Running things

    final class Active {
        let plan: DestinationPlan
        let runner: DestinationRunner
        let name: String
        let key: String
        var failure: String?
        var retryAfter = Date.distantPast
        init(plan: DestinationPlan, runner: DestinationRunner, name: String, key: String) {
            self.plan = plan; self.runner = runner; self.name = name; self.key = key
        }
    }

    private(set) var active: [String: Active] = [:]
    private(set) var monitor: Active?
    /// Every graph that is running, for the things that listen to channels.
    var graphs: [RenderGraph] { active.values.map(\.runner.graph) + [monitor?.runner.graph].compactMap { $0 } }
    private let controlQueue = DispatchQueue(label: "com.swondi.cutout.audio-engine-control", qos: .userInitiated)
    private var lastPlayed: [String: Date] = [:]
    private var knownDeviceUIDs: Set<String> = []
    private var playingApps: Set<String> = []
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var processListener: AudioObjectPropertyListenerBlock?
    private var watchedProcesses: Set<AudioObjectID> = []
    private var observers: [NSObjectProtocol] = []
    private var recorderObservers: [NSObjectProtocol] = []
    private var expiry: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var isAsking = false
    private var started = false
    private var metersVisible = 0
    /// Sources somebody wants to hear or record even though nothing about them is changed.
    private var monitorRequests: [String: Int] = [:]
    var clipPlayers = ClipPlayers()
    var network: NetworkAudio?
    var replay: [String: ReplayBuffer] = [:]
    var fileRecordings: [UUID: FileRecording] = [:]
    var clipTimer: Task<Void, Never>?
    @Published var aggregates: [AggregateSpec] = []
    @Published var virtualDevices: [VirtualSpec] = []
    @Published var driverStatus: DriverStatus = .notInstalled
    @Published var driverBusy = false
    var lastVirtualPush: Date = .distantPast
    @Published var profiles: [AudioProfile] = []
    @Published var aliases: [String: String] = UserDefaults.standard.dictionary(forKey: "audioDeviceAliases") as? [String: String] ?? [:]
    @Published var notice: String?
    @Published var activeProfile: UUID?
    @Published var shortcutProblems: [String] = []
    @Published var canUndo = false
    @Published var canRedo = false
    var lastStructure = ""
    var undoStack: [AudioConfig] = []
    var redoStack: [AudioConfig] = []
    var lastEditAt = Date.distantPast
    let hotkeys = HotKeys()
    let waveforms = WaveformCache()
    var shortcutTargets: [UInt32: ShortcutTarget] = [:]

    private static let idleSeconds: TimeInterval = 30

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        config = AudioStore.loadConfig(paths) ?? AudioMigration.fromAppRoutes() ?? AudioConfig()
        profiles = AudioStore.load([AudioProfile].self, from: paths.profiles) ?? []
        refreshShortcuts()
        restoreAggregates()
        loadVirtualDevices()
        devices = visibleDevices()
        knownDeviceUIDs = Set(devices.map(\.uid))

        deviceListener = AudioDevices.observe { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.devicesChanged() } }
        }
        let processListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.reconcile() }
        }
        self.processListener = processListener
        var address = AudioProcesses.address(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, processListener)

        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopAll() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stopAll()
                // Devices take a moment to come back.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(1.5))
                    self?.devicesChanged()
                }
            }
        })
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let launched = note.name == NSWorkspace.didLaunchApplicationNotification
                MainActor.assumeIsolated {
                    if let id = app?.bundleIdentifier {
                        self?.events.send(AudioEvent(name: launched ? "appLaunched" : "appQuit", info: ["app": id, "name": app?.localizedName ?? id]))
                    }
                    self?.reconcile()
                }
            })
        }
        recorderObservers = RecorderGuard.observe { [weak self] in self?.reconcile() }
        reconcile()
    }

    /// Everything stops and every app has its sound back.
    func shutDown() {
        stopAll()
        for recording in recordings { stopRecording(recording.id) }
        for (_, buffer) in replay { buffer.stop() }
        replay = [:]
        clipPlayers.stopAll()
        hotkeys.clear()
        network?.shutDown()
        saveNow()
        destroyAggregates()
        if let deviceListener { AudioDevices.stopObserving(deviceListener) }
        deviceListener = nil
        if let processListener {
            var address = AudioProcesses.address(kAudioHardwarePropertyProcessObjectList)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, processListener)
        }
        processListener = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        recorderObservers = []
        expiry?.cancel()
        started = false
    }

    // MARK: Changing the configuration

    /// Every change anywhere goes through here.
    func edit(_ change: (inout AudioConfig) -> Void) {
        var new = config
        change(&new)
        guard new != config else { return }
        remember(config)
        config = new
        scheduleSave()
        apply()
        clipPlayers.update(config.clips)
    }

    func replaceConfig(_ new: AudioConfig) {
        guard new != config else { return }
        remember(config)
        config = new
        clipPlayers.update(config.clips)
        scheduleSave()
        reconcile()
    }

    /// New numbers for what is running; a new shape when the routing changed.
    private func apply() {
        for item in active.values { item.runner.graph.update(config) }
        monitor?.runner.graph.update(config)
        // Moving a slider changes numbers the running graphs already take live. Only a change
        // to what is connected needs everything looked at again.
        let key = Self.structureKey(config)
        if key == lastStructure { return }
        lastStructure = key
        reconcile()
    }

    /// What decides which graphs run: the cables, the buses and which sources are touched at all.
    nonisolated static func structureKey(_ config: AudioConfig) -> String {
        var parts: [String] = []
        for c in config.connections { parts.append("\(c.id)\(c.from)>\(c.to)\(c.enabled)") }
        for b in config.buses { parts.append("bus\(b.id)\(b.excludes.joined(separator: ","))") }
        // Only an app changes what runs when its settings stop being neutral; an input's level is just a number.
        for (key, value) in config.strips.sorted(by: { $0.key < $1.key }) where key.hasPrefix("app:") { parts.append("\(key)\(value.isNeutral)") }
        for (key, value) in config.devices.sorted(by: { $0.key < $1.key }) { parts.append("d\(key)\(value.softwareVolume)") }
        for c in config.clips { parts.append("c\(c.id)") }
        return parts.joined(separator: "|")
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        AudioStore.save(config, paths)
    }

    // MARK: Convenience edits

    func setVolume(_ volume: Double, for endpoint: String) { edit { $0.updateChannel(endpoint) { $0.setVolume(volume) } } }
    func setMute(_ mute: Bool, for endpoint: String) { edit { $0.updateChannel(endpoint) { $0.mute = mute } } }
    func setSolo(_ solo: Bool, for endpoint: String) { edit { $0.updateChannel(endpoint) { $0.solo = solo } } }

    /// Sends a source to one device only (or nil for the Mac's output).
    func route(_ source: String, to deviceUID: String?) {
        edit { config in
            config.connections.removeAll { $0.from == source && Endpoint.isDevice($0.to) }
            if let deviceUID { config.connections.append(Connection(from: source, to: Endpoint.device(deviceUID))) }
        }
    }

    /// The single device a source is sent to, if it is sent to exactly one by name.
    func singleRoute(of source: String) -> String? {
        let routes = config.connections.filter { $0.from == source && Endpoint.isDevice($0.to) }
        guard routes.count == 1, routes[0].to != Endpoint.defaultOutput else { return nil }
        return Endpoint.value(routes[0].to, prefix: "dev:")
    }

    // MARK: Asking about it

    func levels(of endpoint: String) -> Levels { bank.meter(endpoint)?.levels ?? Levels() }
    func resetMeters() { for endpoint in meterEndpoints { bank.meter(endpoint)?.reset() } }

    private var meterEndpoints: [String] {
        Array(active.values.flatMap { item in item.runner.graph.sources.map(\.endpoint) + item.runner.graph.buses.map(\.endpoint) + [item.runner.graph.master.endpoint] })
    }

    func device(uid: String) -> AudioDeviceInfo? { devices.first { $0.uid == uid } }
    func displayName(_ device: AudioDeviceInfo) -> String {
        if let alias = aliases[device.uid] { return alias }
        // Two devices with one name (two identical monitors) are told apart by number.
        let same = devices.filter { !$0.isPrivate && $0.name == device.name }.map(\.uid).sorted()
        if same.count > 1, let index = same.firstIndex(of: device.uid) { return "\(device.name) (\(index + 1))" }
        return device.name
    }
    func setAlias(_ alias: String?, for uid: String) {
        let trimmed = alias?.trimmingCharacters(in: .whitespaces)
        aliases[uid] = (trimmed?.isEmpty ?? true) ? nil : trimmed
        UserDefaults.standard.set(aliases, forKey: "audioDeviceAliases")
    }
    var outputs: [AudioDeviceInfo] { devices.filter(\.isOutput) }
    var inputs: [AudioDeviceInfo] { devices.filter(\.isInput) }
    var defaultOutputUID: String? { AudioDevices.defaultUID(output: true) }
    var defaultInputUID: String? { AudioDevices.defaultUID(output: false) }

    func name(of endpoint: String) -> String {
        if let bundle = Endpoint.value(endpoint, prefix: "app:") {
            return apps.first { $0.id == bundle }?.name ?? appName(bundle)
        }
        if let uid = Endpoint.value(endpoint, prefix: "in:") { return device(uid: uid).map(displayName) ?? aliases[uid] ?? "Input" }
        if let id = Endpoint.value(endpoint, prefix: "clip:") { return config.clips.first { $0.id == id }?.name ?? "Clip" }
        if let id = Endpoint.value(endpoint, prefix: "bus:") { return config.buses.first { $0.id == id }?.name ?? "Bus" }
        if endpoint == Endpoint.defaultOutput { return "System Output" }
        if endpoint == Endpoint.rest { return "Everything Else" }
        if let uid = Endpoint.value(endpoint, prefix: "dev:") { return device(uid: uid).map(displayName) ?? aliases[uid] ?? "Device" }
        if let id = Endpoint.value(endpoint, prefix: "net:") { return network?.peerName(id) ?? "Network"  }
        return endpoint
    }

    private static var nameCache: [String: String] = [:]
    private static var realApps: [String: Bool] = [:]

    /// System services (the sound the keyboard makes, for one) aren't apps with a volume of their own.
    private func isRealApp(_ bundle: String) -> Bool {
        if let known = Self.realApps[bundle] { return known }
        let result = !bundle.hasPrefix("com.apple.audio.")
            && (NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil
                || !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty)
        Self.realApps[bundle] = result
        return result
    }

    private func appName(_ bundle: String) -> String {
        if let cached = Self.nameCache[bundle] { return cached }
        let name = lookUpAppName(bundle)
        Self.nameCache[bundle] = name
        return name
    }

    private func lookUpAppName(_ bundle: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundle
    }

    /// Windows that draw meters say so, so that apps that aren't being changed are only listened
    /// to while somebody can see the meters.
    func meterViewAppeared() { metersVisible += 1; if metersVisible == 1 { reconcile() } }
    func meterViewDisappeared() { metersVisible = max(0, metersVisible - 1); if metersVisible == 0 { reconcile() } }

    func requestMonitor(_ endpoint: String) { monitorRequests[endpoint, default: 0] += 1; reconcile() }
    func releaseMonitor(_ endpoint: String) {
        monitorRequests[endpoint, default: 0] -= 1
        if monitorRequests[endpoint] ?? 0 <= 0 { monitorRequests[endpoint] = nil }
        reconcile()
    }

    // MARK: Devices

    private func visibleDevices() -> [AudioDeviceInfo] {
        AudioDevices.all().filter { !$0.isCutoutInternal }
    }

    func refreshDevices() { devicesChanged() }

    func devicesChanged() {
        let new = visibleDevices()
        let newUIDs = Set(new.map(\.uid))
        for uid in newUIDs.subtracting(knownDeviceUIDs) {
            events.send(AudioEvent(name: "deviceConnected", info: ["uid": uid, "name": new.first { $0.uid == uid }?.name ?? uid]))
        }
        for uid in knownDeviceUIDs.subtracting(newUIDs) {
            events.send(AudioEvent(name: "deviceDisconnected", info: ["uid": uid, "name": devices.first { $0.uid == uid }?.name ?? uid]))
        }
        if new != devices { devices = new }
        knownDeviceUIDs = newUIDs
        syncVirtualDevices()
        if let output = defaultOutputUID { events.send(AudioEvent(name: "outputChanged", info: ["uid": output])) }
        reconcile()
    }

    @discardableResult func setDefaultOutput(_ uid: String) -> Bool { AudioDevices.setDefault(uid: uid, output: true) }
    @discardableResult func setDefaultInput(_ uid: String) -> Bool { AudioDevices.setDefault(uid: uid, output: false) }

    // MARK: Reconciling

    var isPaused: Bool { pausedReason != nil }

    private func pauseReason() -> String? {
        if !AudioSettings.engineEnabled { return "Audio processing is turned off." }
        if AudioSettings.pauseForRecorders && RecorderGuard.isActive {
            return "A screen or audio recorder is open, so Cutout is leaving audio alone."
        }
        return nil
    }

    private func refreshApps(processes: [AudioObjectID]) {
        var found: [String: (playing: Bool, live: Bool)] = [:]
        for process in processes {
            guard let owner = AudioProcesses.owner(of: process), isRealApp(owner), AudioProcesses.isActive(process) || AudioProcesses.isPlaying(process) else { continue }
            let playing = AudioProcesses.isPlaying(process)
            let old = found[owner] ?? (false, false)
            found[owner] = (old.playing || playing, true)
        }
        for (owner, state) in found where state.playing { lastPlayed[owner] = Date() }
        for id in Set(config.strips.keys).union(config.connections.map(\.from)) {
            if let bundle = Endpoint.value(id, prefix: "app:"), found[bundle] == nil { found[bundle] = (false, false) }
        }

        let list = found.map { AppSource(id: $0.key, name: appName($0.key), isPlaying: $0.value.playing, isLive: $0.value.live) }
            .sorted { ($0.isPlaying ? 0 : 1, $0.name.lowercased()) < ($1.isPlaying ? 0 : 1, $1.name.lowercased()) }
        if list != apps { apps = list }

        let nowPlaying = Set(list.filter(\.isPlaying).map(\.id))
        for id in nowPlaying.subtracting(playingApps) { events.send(AudioEvent(name: "appStartsPlaying", info: ["app": id, "name": appName(id)])) }
        for id in playingApps.subtracting(nowPlaying) { events.send(AudioEvent(name: "appStopsPlaying", info: ["app": id, "name": appName(id)])) }
        playingApps = nowPlaying
    }

    private func watch(_ processes: [AudioObjectID]) {
        guard let processListener else { return }
        for process in processes where !watchedProcesses.contains(process) {
            for selector in [kAudioProcessPropertyIsRunning, kAudioProcessPropertyIsRunningOutput] {
                var address = AudioProcesses.address(selector)
                AudioObjectAddPropertyListenerBlock(process, &address, .main, processListener)
            }
        }
        watchedProcesses = Set(processes)
    }

    func reconcile() {
        guard started else { return }
        let processes = AudioProcesses.all()
        watch(processes)
        refreshApps(processes: processes)

        pausedReason = pauseReason()
        if isPaused { stopAll(); return }

        let outputUIDs = Set(outputs.filter { !$0.isPrivate }.map(\.uid))
        let defaultUID = defaultOutputUID
        var plans = RoutingPlan.make(config, defaultOutput: defaultUID, outputs: outputUIDs)

        // Which sources can be heard right now.
        var feeds: [String: SourceFeed] = [:]
        var handledProcesses = Set<AudioObjectID>()
        var needsExpiryCheck = false
        func feed(for endpoint: String) -> SourceFeed? {
            if let cached = feeds[endpoint] { return cached }
            var result: SourceFeed?
            if let bundle = Endpoint.value(endpoint, prefix: "app:") {
                let own = processes.filter { AudioProcesses.belongs($0, to: bundle) }.sorted()
                let playing = own.contains(where: AudioProcesses.isPlaying)
                let recent = lastPlayed[bundle].map { Date().timeIntervalSince($0) < Self.idleSeconds } ?? false
                if !playing && lastPlayed[bundle] != nil { needsExpiryCheck = true }
                // Tapped for a while after it goes quiet, so pausing and resuming is seamless.
                if !own.isEmpty && (playing || recent) { result = SourceFeed(endpoint: endpoint, processes: own) }
            } else if let uid = Endpoint.value(endpoint, prefix: "in:") {
                if device(uid: uid) != nil, inputPermission() { result = SourceFeed(endpoint: endpoint, inputUID: uid) }
            } else if let id = Endpoint.value(endpoint, prefix: "clip:") {
                if let clip = config.clips.first(where: { $0.id == id }), clipPlayers.isArmed(id) { result = SourceFeed(endpoint: endpoint, pull: clipPlayers.puller(for: clip, sampleRate: 0)) }
            } else if let id = Endpoint.value(endpoint, prefix: "net:") {
                if let source = network?.receiver(id) { result = SourceFeed(endpoint: endpoint, pull: source) }
            }
            feeds[endpoint] = result
            return result
        }

        // The apps handled in graphs, so that "everything else" leaves them out.
        for plan in plans.values { for source in plan.sources { if let f = feed(for: source) { handledProcesses.formUnion(f.processes) } } }

        for (uid, var plan) in plans {
            plan.sources = plan.sources.filter { source in source == Endpoint.rest || feed(for: source) != nil }
            plan.edges = plan.edges.filter { !Endpoint.isSource($0.from) || plan.sources.contains($0.from) }
            if plan.sources.isEmpty { plans[uid] = nil } else { plans[uid] = plan }
        }

        // The sound that isn't covered: apps that aren't heard separately, for software volume.
        let ownProcess = AudioProcesses.current()
        let excluded = Array(handledProcesses) + [ownProcess].compactMap { $0 }

        if AudioCapturePermission.status == .notAsked, !plans.isEmpty || monitorWanted() {
            askForPermission()
            return
        }
        if AudioCapturePermission.status == .denied, !plans.isEmpty {
            for plan in plans.values { problems[plan.deviceUID] = "Allow system audio recording for Cutout in Privacy & Security." }
            stopAll()
            return
        }

        // Feedback: a microphone straight into the speakers beside it.
        for (uid, plan) in plans {
            if let risk = feedbackRisk(plan: plan) {
                problems[uid] = risk
                plans[uid] = nil
            }
        }

        var shapeChanged = false
        for uid in Set(active.keys).subtracting(plans.keys) {
            stop(uid)
            shapeChanged = true
        }
        problems = problems.filter { plans[$0.key] != nil || $0.key.hasPrefix("permission") || $0.key.hasPrefix("note") }

        for (uid, plan) in plans {
            let key = signature(of: plan, feeds: feeds)
            if let current = active[uid], current.key == key {
                if current.failure != nil, Date() >= current.retryAfter { stop(uid) } else { continue }
            } else if active[uid] != nil {
                stop(uid)
            }
            guard let info = device(uid: uid) ?? AudioDevices.device(uid: uid).flatMap(AudioDevices.info) else { continue }
            startDestination(plan: plan, key: key, info: info, feeds: feeds, excluded: excluded)
            shapeChanged = true
        }

        if reconcileMonitor(plans: plans, feeds: feeds, processes: processes, defaultUID: defaultUID) { shapeChanged = true }
        if shapeChanged { graphRevision += 1; reattachRecorders() }

        expiry?.cancel()
        if needsExpiryCheck {
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.idleSeconds + 1))
                guard !Task.isCancelled else { return }
                self?.reconcile()
            }
        }
    }

    private func signature(of plan: DestinationPlan, feeds: [String: SourceFeed]) -> String {
        var parts = plan.signature
        for source in plan.sources { parts.append("\(source)=\(feeds[source]?.processes.map(String.init).joined(separator: ",") ?? "")") }
        return parts.joined(separator: "|")
    }

    private func startDestination(plan: DestinationPlan, key: String, info: AudioDeviceInfo, feeds: [String: SourceFeed], excluded: [AudioObjectID]) {
        let rate = Float(info.sampleRate)
        let graph = RenderGraph(plan: plan, config: config, sampleRate: rate, bank: bank)
        let runner = DestinationRunner(graph: graph, deviceUID: plan.deviceUID, sampleRate: info.sampleRate)
        let item = Active(plan: plan, runner: runner, name: info.name, key: key)
        active[plan.deviceUID] = item

        var list: [SourceFeed] = []
        for source in plan.sources {
            if source == Endpoint.rest { list.append(SourceFeed(endpoint: source, excluded: excluded)); continue }
            guard var feed = feeds[source] else { list.append(SourceFeed(endpoint: source)); continue }
            if let id = Endpoint.value(source, prefix: "clip:"), let clip = config.clips.first(where: { $0.id == id }) {
                feed.pull = clipPlayers.puller(for: clip, sampleRate: info.sampleRate)
            }
            list.append(feed)
        }
        let uid = plan.deviceUID
        let name = info.name
        controlQueue.async { [weak self] in
            let error = runner.start(feeds: list, muting: true, name: name)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.active[uid] === item else { return }
                    if let error {
                        item.failure = error
                        item.retryAfter = Date().addingTimeInterval(8)
                        self.problems[uid] = error
                    } else {
                        self.problems[uid] = nil
                        self.reattachRecorders()
                        self.watchRate(of: uid)
                    }
                    self.graphRevision += 1
                }
            }
        }
    }

    private func stop(_ uid: String) {
        guard let item = active.removeValue(forKey: uid) else { return }
        controlQueue.async { item.runner.stop() }
    }

    func stopAll() {
        for uid in Array(active.keys) { stop(uid) }
        if let monitor {
            let runner = monitor.runner
            controlQueue.async { runner.stop() }
            self.monitor = nil
        }
        graphRevision += 1
    }

    /// A device that changes its sample rate needs a graph built for the new one.
    private var rateListeners: [String: AudioObjectPropertyListenerBlock] = [:]
    private func watchRate(of uid: String) {
        guard rateListeners[uid] == nil, let device = AudioDevices.device(uid: uid) else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let item = self.active[uid], let info = AudioDevices.info(device),
                          abs(Float(info.sampleRate) - item.runner.graph.sampleRate) > 1 else { return }
                    self.stop(uid)
                    self.reconcile()
                }
            }
        }
        var address = AudioDevices.address(kAudioDevicePropertyNominalSampleRate)
        AudioObjectAddPropertyListenerBlock(device, &address, .main, block)
        rateListeners[uid] = block
    }

    // MARK: The listening graph

    private func monitorWanted() -> Bool { metersVisible > 0 || !monitorRequests.isEmpty }

    /// Apps that aren't being changed can still be metered and recorded. They are listened to
    /// without being muted, by a graph that plays nothing.
    private func reconcileMonitor(plans: [String: DestinationPlan], feeds: [String: SourceFeed], processes: [AudioObjectID], defaultUID: String?) -> Bool {
        guard monitorWanted(), let defaultUID, let info = device(uid: defaultUID) ?? AudioDevices.device(uid: defaultUID).flatMap(AudioDevices.info) else {
            if let monitor {
                let runner = monitor.runner
                controlQueue.async { runner.stop() }
                self.monitor = nil
                return true
            }
            return false
        }

        let handled = Set(plans.values.flatMap(\.sources))
        var wanted: [String] = []
        var monitorFeeds: [SourceFeed] = []
        for app in apps where app.isPlaying && !handled.contains(app.endpoint) {
            let own = processes.filter { AudioProcesses.belongs($0, to: app.id) }.sorted()
            guard !own.isEmpty else { continue }
            wanted.append(app.endpoint)
            monitorFeeds.append(SourceFeed(endpoint: app.endpoint, processes: own))
        }
        for (endpoint, count) in monitorRequests where count > 0 {
            guard let uid = Endpoint.value(endpoint, prefix: "in:"), !handled.contains(endpoint), device(uid: uid) != nil,
                  AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { continue }
            wanted.append(endpoint)
            monitorFeeds.append(SourceFeed(endpoint: endpoint, inputUID: uid))
        }
        let key = zip(wanted, monitorFeeds).map { "\($0)=\($1.processes.map(String.init).joined(separator: ","))\($1.inputUID ?? "")" }.joined(separator: "|") + "@" + defaultUID
        if let monitor, monitor.key == key { return false }

        if let monitor {
            let runner = monitor.runner
            controlQueue.async { runner.stop() }
            self.monitor = nil
        }
        guard !wanted.isEmpty, AudioCapturePermission.status == .granted else { return true }

        let plan = DestinationPlan(deviceUID: defaultUID, sources: wanted, buses: [], edges: [])
        let graph = RenderGraph(plan: plan, config: config, sampleRate: Float(info.sampleRate), bank: bank)
        graph.playsSound = false
        let runner = DestinationRunner(graph: graph, deviceUID: defaultUID, sampleRate: info.sampleRate)
        let item = Active(plan: plan, runner: runner, name: info.name, key: key)
        monitor = item
        let list = monitorFeeds
        controlQueue.async { [weak self] in
            let error = runner.start(feeds: list, muting: false, name: "Meters")
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.monitor === item else { return }
                    item.failure = error
                    self.reattachRecorders()
                    self.graphRevision += 1
                }
            }
        }
        return true
    }

    // MARK: Permission and safety

    private func askForPermission() {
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
    }

    private func inputPermission() -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self.reconcile() } }
            }
            return false
        default:
            problems["permission.microphone"] = "Allow microphone access for Cutout in Privacy & Security to use inputs."
            return false
        }
    }

    /// A microphone played to the speakers next to it howls. Headphones are fine.
    private func feedbackRisk(plan: DestinationPlan) -> String? {
        guard let output = device(uid: plan.deviceUID), output.transport == .builtIn else { return nil }
        guard plan.sources.contains(where: { $0.hasPrefix("in:") }) else { return nil }
        guard let id = AudioDevices.device(uid: plan.deviceUID), AudioDevices.dataSource(id, output: true) == AudioDevices.speakerSource else { return nil }
        for source in plan.sources {
            if let uid = Endpoint.value(source, prefix: "in:"), device(uid: uid)?.transport == .builtIn {
                return "The built-in microphone is routed to the built-in speakers, which would feed back. Use headphones."
            }
        }
        return nil
    }
}

// MARK: - Settings kept in the standard defaults

enum AudioSettings {
    private static var defaults: UserDefaults { .standard }

    static var engineEnabled: Bool { defaults.object(forKey: "audioEngineEnabled") as? Bool ?? true }
    static var pauseForRecorders: Bool { defaults.object(forKey: "audioPauseForRecorders") as? Bool ?? true }
    static var recordingFormat: RecordingFormat { RecordingFormat(rawValue: defaults.string(forKey: "audioRecordingFormat") ?? "") ?? .flac }
    static var recordingsFolder: URL {
        if let path = defaults.string(forKey: "audioRecordingsFolder"), !path.isEmpty { return URL(fileURLWithPath: path) }
        return FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Cutout Recordings")
    }
    static var replayEnabled: Bool { defaults.object(forKey: "audioReplayEnabled") as? Bool ?? false }
    static var replaySeconds: Int { defaults.object(forKey: "audioReplaySeconds") as? Int ?? 60 }
    static var replaySource: String { defaults.string(forKey: "audioReplaySource") ?? Endpoint.device("default") }
    static var apiEnabled: Bool { defaults.object(forKey: "audioAPIEnabled") as? Bool ?? true }
    static var exclusiveClips: Bool { defaults.bool(forKey: "audioExclusiveClips") }
    /// Every setting above in one value, to tell whether any of them changed.
    static var fingerprint: String {
        [engineEnabled, pauseForRecorders, replayEnabled, exclusiveClips, islandMeters, apiEnabled].map { $0 ? "1" : "0" }.joined()
            + "|\(recordingFormat.rawValue)|\(recordingsFolder.path)|\(replaySeconds)|\(replaySource)"
    }
    static var islandMeters: Bool { defaults.object(forKey: "audioIslandMeters") as? Bool ?? true }
}
