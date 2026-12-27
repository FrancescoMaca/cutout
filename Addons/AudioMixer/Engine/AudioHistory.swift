//
//  AudioHistory.swift
//  Cutout
//
//  Undo and redo, saved presets, what a cable may and may not connect, and the shortcuts and pad
//  behaviour that sit on top of the engine.
//

import AppKit
import Foundation

enum ShortcutTarget: Equatable {
    case clip(String)
    case action(AudioAction)
}

/// Peaks of each clip's file for drawing, made once in the background.
@MainActor
final class WaveformCache: ObservableObject {
    struct Entry { var peaks: [Float]; var duration: Double }
    @Published private(set) var entries: [String: Entry] = [:]
    private var loading: Set<String> = []

    func entry(for clip: SoundClip) -> Entry? { entry(path: clip.path, key: clip.id + clip.path) }

    func entry(path: String, key: String? = nil) -> Entry? {
        let key = key ?? path
        if let entry = entries[key] { return entry }
        guard !loading.contains(key) else { return nil }
        loading.insert(key)
        Task.detached(priority: .utility) {
            let result = AudioFileLoader.read(URL(fileURLWithPath: path), sampleRate: nil, maxFrames: 48000 * 60 * 20).map { samples -> Entry in
                let count = 200
                let per = max(samples.left.count / count, 1)
                let peaks = (0..<count).map { column -> Float in
                    let from = min(column * per, max(samples.left.count - 1, 0)), to = min(from + per, samples.left.count)
                    var peak: Float = 0
                    var i = from
                    while i < to { peak = max(peak, abs(samples.left[i]), abs(samples.right[i])); i += 1 }
                    return peak
                }
                return Entry(peaks: peaks, duration: samples.duration)
            }
            await MainActor.run { [weak self] in
                self?.loading.remove(key)
                self?.entries[key] = result ?? Entry(peaks: [], duration: 0)
            }
        }
        return nil
    }
}

extension AudioEngine {
    // MARK: Undo and redo

    /// Called with the configuration as it was just before a change. Changes that follow one
    /// another closely, like dragging a slider, are one step.
    func remember(_ old: AudioConfig) {
        let now = Date()
        if undoStack.isEmpty || now.timeIntervalSince(lastEditAt) > 0.7 {
            undoStack.append(old)
            if undoStack.count > 100 { undoStack.removeFirst() }
        }
        lastEditAt = now
        redoStack = []
        canUndo = !undoStack.isEmpty
        canRedo = false
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(config)
        lastEditAt = .distantPast
        setWithoutHistory(previous)
        canUndo = !undoStack.isEmpty
        canRedo = true
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(config)
        lastEditAt = .distantPast
        setWithoutHistory(next)
        canUndo = true
        canRedo = !redoStack.isEmpty
    }

    private func setWithoutHistory(_ new: AudioConfig) {
        let saved = (undoStack, redoStack)
        replaceConfig(new)
        // replaceConfig records; this was a step through the history, not a new change.
        (undoStack, redoStack) = saved
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        clipPlayers.update(config.clips)
        refreshShortcuts()
    }

    // MARK: Presets

    private func saveProfiles() { AudioStore.write(profiles, to: paths.profiles) }

    @discardableResult
    func saveProfile(named name: String) -> AudioProfile {
        var profile = AudioProfile(name: name)
        profile.strips = config.strips
        profile.buses = config.buses
        profile.connections = config.connections
        profile.devices = config.devices
        profile.clips = config.clips
        profile.defaultOutput = defaultOutputUID
        profile.defaultInput = defaultInputUID
        for device in devices { profile.deviceNames[device.uid] = device.name }
        profiles.append(profile)
        activeProfile = profile.id
        saveProfiles()
        return profile
    }

    /// Writes the current arrangement over a preset.
    func updateProfile(_ id: UUID) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        var profile = profiles[index]
        profile.strips = config.strips; profile.buses = config.buses; profile.connections = config.connections
        profile.devices = config.devices; profile.clips = config.clips; profile.date = Date()
        profile.defaultOutput = defaultOutputUID; profile.defaultInput = defaultInputUID
        for device in devices { profile.deviceNames[device.uid] = device.name }
        profiles[index] = profile
        saveProfiles()
    }

    func applyProfile(_ id: UUID) {
        guard let profile = profiles.first(where: { $0.id == id }) else { return }
        var new = config
        if let strips = profile.strips { new.strips = strips }
        if let buses = profile.buses { new.buses = buses }
        if let connections = profile.connections { new.connections = connections }
        if let devices = profile.devices { new.devices = devices }
        if let clips = profile.clips { new.clips = clips }
        replaceConfig(new)
        if let output = profile.defaultOutput, device(uid: output) != nil, output != defaultOutputUID { setDefaultOutput(output) }
        if let input = profile.defaultInput, device(uid: input) != nil, input != defaultInputUID { setDefaultInput(input) }
        activeProfile = id
        refreshDevices()
        events.send(AudioEvent(name: "profileApplied", info: ["name": profile.name]))
    }

    func renameProfile(_ id: UUID, to name: String) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = name
        saveProfiles()
    }

    func deleteProfile(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        if activeProfile == id { activeProfile = nil }
        saveProfiles()
    }

    /// Names which devices a preset needs that aren't connected.
    func missingDevices(in profile: AudioProfile) -> [String] {
        var uids = Set<String>()
        for connection in profile.connections ?? [] { if let uid = Endpoint.value(connection.to, prefix: "dev:"), uid != "default" { uids.insert(uid) } }
        for (key, _) in profile.devices ?? [:] { uids.insert(key) }
        return uids.filter { device(uid: $0) == nil }.map { profile.deviceNames[$0] ?? $0 }.sorted()
    }

    // MARK: Routes

    /// Switches a cable on or off, making it first if it isn't there. Its settings are kept.
    func toggleRoute(from: String, to: String) {
        if connectionProblem(from: from, to: to) != nil, !config.connections.contains(where: { $0.from == from && $0.to == to }) { return }
        edit { config in
            if let i = config.connections.firstIndex(where: { $0.from == from && $0.to == to }) { config.connections[i].enabled.toggle() }
            else { config.connections.append(Connection(from: from, to: to)) }
        }
    }

    /// Points an existing cable at somewhere else, keeping its gain, delay and channels.
    @discardableResult
    func moveRoute(_ id: UUID, to destination: String) -> String? {
        guard let cable = config.connections.first(where: { $0.id == id }) else { return nil }
        if cable.to == destination { return nil }
        if let problem = connectionProblem(from: cable.from, to: destination, ignoring: id) { return problem }
        edit { if let i = $0.connections.firstIndex(where: { $0.id == id }) { $0.connections[i].to = destination } }
        return nil
    }

    func disconnectAll(_ endpoint: String) { edit { $0.connections.removeAll { $0.from == endpoint || $0.to == endpoint } } }

    func removeRoute(_ id: UUID) { edit { $0.connections.removeAll { $0.id == id } } }

    func removeBus(_ id: String) {
        edit {
            $0.buses.removeAll { $0.id == id }
            $0.connections.removeAll { $0.from == Endpoint.bus(id) || $0.to == Endpoint.bus(id) }
        }
    }

    // MARK: What may be connected

    /// Why a cable from one thing to another can't be made, or nil when it can.
    func connectionProblem(from: String, to: String, ignoring: UUID? = nil) -> String? {
        if from == to { return "A channel can't be sent to itself." }
        if !Endpoint.isSource(from) && !Endpoint.isBus(from) { return "Only sources and buses can send sound." }
        if !Endpoint.isBus(to) && !Endpoint.isDevice(to) { return "Sound can only be sent to a bus or an output." }
        if config.connections.contains(where: { $0.from == from && $0.to == to && $0.id != ignoring }) { return ignoring == nil ? nil : "Already connected there." }
        let edges = config.connections.filter { $0.enabled && $0.id != ignoring } + [Connection(from: from, to: to)]
        if RoutingPlan.acyclic(edges).count < edges.count { return "That would send the sound around in a circle." }
        // What goes into a virtual device comes straight back out of the same device's input, so the
        // two ends are one point for the purpose of finding circles.
        if !virtualDevices.isEmpty {
            var next: [String: [String]] = [:]
            for edge in edges { next[edge.from, default: []].append(edge.to) }
            for device in virtualDevices { next["dev:" + device.id, default: []].append("in:" + device.id) }
            var seen = Set<String>()
            var stack = [to]
            while let node = stack.popLast() {
                if node == from { return "That would send the sound around in a circle through a virtual device." }
                if seen.insert(node).inserted { stack.append(contentsOf: next[node] ?? []) }
            }
        }
        if let uid = Endpoint.value(from, prefix: "in:"), let input = device(uid: uid), input.transport == .builtIn {
            let outputUID = Endpoint.value(to, prefix: "dev:").map { $0 == "default" ? defaultOutputUID : $0 } ?? nil
            if let outputUID, let output = device(uid: outputUID), output.transport == .builtIn,
               let id = AudioDevices.device(uid: outputUID), AudioDevices.dataSource(id, output: true) == AudioDevices.speakerSource {
                return "The built-in microphone into the built-in speakers would feed back. Use headphones."
            }
        }
        return nil
    }

    // MARK: Pads

    /// What pressing a pad does, by its mode.
    func pressClip(_ id: String) {
        guard let clip = config.clips.first(where: { $0.id == id }) else { return }
        let playing = clipsPlaying.contains(id)
        switch clip.mode {
        case .once: if !playing { startPad(clip) }
        case .toggle: if playing { stopClip(id) } else { startPad(clip) }
        case .restart, .hold: startPad(clip)
        }
    }

    func releaseClip(_ id: String) {
        if config.clips.first(where: { $0.id == id })?.mode == .hold { stopClip(id) }
    }

    private func startPad(_ clip: SoundClip) {
        if AudioSettings.exclusiveClips { for other in clipsPlaying where other != clip.id { stopClip(other) } }
        playClip(clip.id)
    }

    // MARK: Shortcuts

    func shortcut(for action: AudioAction) -> Shortcut? {
        let table = UserDefaults.standard.dictionary(forKey: "audioShortcuts") as? [String: String] ?? [:]
        return Shortcut(text: table[action.rawValue])
    }

    func setShortcut(_ shortcut: Shortcut?, for action: AudioAction) {
        var table = UserDefaults.standard.dictionary(forKey: "audioShortcuts") as? [String: String] ?? [:]
        table[action.rawValue] = shortcut?.text
        UserDefaults.standard.set(table, forKey: "audioShortcuts")
        refreshShortcuts()
    }

    func setShortcut(_ shortcut: Shortcut?, forClip id: String) {
        edit { config in if let i = config.clips.firstIndex(where: { $0.id == id }) { config.clips[i].shortcut = shortcut?.text } }
        refreshShortcuts()
    }

    /// Everything that has a shortcut, registered again.
    func refreshShortcuts() {
        var table: [UInt32: Shortcut] = [:]
        var targets: [UInt32: ShortcutTarget] = [:]
        var next: UInt32 = 1
        for clip in config.clips {
            if let shortcut = Shortcut(text: clip.shortcut) { table[next] = shortcut; targets[next] = .clip(clip.id); next += 1 }
        }
        for action in AudioAction.allCases {
            if let shortcut = shortcut(for: action) { table[next] = shortcut; targets[next] = .action(action); next += 1 }
        }
        shortcutTargets = targets
        hotkeys.onPress = { [weak self] id in MainActor.assumeIsolated { self?.shortcutPressed(id) } }
        hotkeys.onRelease = { [weak self] id in MainActor.assumeIsolated { self?.shortcutReleased(id) } }
        let failed = hotkeys.set(table)
        shortcutProblems = failed.compactMap { id in
            switch targets[id] {
            case .clip(let clipID): return config.clips.first { $0.id == clipID }.map { "\($0.name): \(table[id]?.display ?? "") is taken by another app." }
            case .action(let action): return "\(action.title): \(table[id]?.display ?? "") is taken by another app."
            case nil: return nil
            }
        }
    }

    private func shortcutPressed(_ id: UInt32) {
        switch shortcutTargets[id] {
        case .clip(let clip): pressClip(clip)
        case .action(let action): run(action)
        case nil: break
        }
    }

    private func shortcutReleased(_ id: UInt32) {
        if case .clip(let clip) = shortcutTargets[id] { releaseClip(clip) }
    }

    func run(_ action: AudioAction) {
        switch action {
        case .muteAll:
            guard let uid = defaultOutputUID else { return }
            setMute(!config.channel(Endpoint.device(uid)).mute, for: Endpoint.device(uid))
        case .stopClips: stopAllClips()
        case .saveReplay: saveReplay()
        case .toggleRecording:
            if let first = recordings.first { stopRecording(first.id) } else { startRecording(Endpoint.defaultOutput) }
        case .undo: undo()
        case .redo: redo()
        }
    }
}
