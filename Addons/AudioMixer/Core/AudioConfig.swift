//
//  AudioConfig.swift
//  Cutout
//
//  Everything the person has set up, as data: the level and effects of each source, the buses,
//  what is connected to what, and the settings of each device. This is the single source of truth.
//  The engine, the windows on every display, profiles, automation and the local API all read and
//  change this one value and nothing else holds a copy.
//

import Foundation

/// Where sound comes from and goes, by name: "app:com.spotify.client", "dev:<uid>", "bus:<id>".
nonisolated enum Endpoint {
    static let defaultOutput = "dev:default"
    static let rest = "system:rest"

    static func app(_ bundle: String) -> String { "app:" + bundle }
    static func input(_ uid: String) -> String { "in:" + uid }
    static func clip(_ id: String) -> String { "clip:" + id }
    static func network(_ id: String) -> String { "net:" + id }
    static func bus(_ id: String) -> String { "bus:" + id }
    static func device(_ uid: String) -> String { "dev:" + uid }

    static func value(_ endpoint: String, prefix: String) -> String? {
        endpoint.hasPrefix(prefix) ? String(endpoint.dropFirst(prefix.count)) : nil
    }

    static func isSource(_ endpoint: String) -> Bool {
        endpoint.hasPrefix("app:") || endpoint.hasPrefix("in:") || endpoint.hasPrefix("clip:")
            || endpoint.hasPrefix("net:") || endpoint == rest
    }
    static func isBus(_ endpoint: String) -> Bool { endpoint.hasPrefix("bus:") }
    static func isDevice(_ endpoint: String) -> Bool { endpoint.hasPrefix("dev:") }
}

/// How a level, mute, pan and effects apply to one thing that carries sound: a source, a bus or a
/// device.
nonisolated struct ChannelSettings: Codable, Equatable {
    /// The slider, 0 to 1. The gain is its square, because hearing isn't linear.
    var volume = 1.0
    /// Set when the right side has a level of its own (the channels are unlinked).
    var volumeRight: Double?
    /// Extra gain above the slider's full, up to 12 dB.
    var boostDB = 0.0
    var mute = false
    var solo = false
    /// -1 is all left, 1 is all right: moves the whole stereo image.
    var pan = 0.0
    /// -1 turns the right side down, 1 turns the left side down.
    var balance = 0.0
    var mono = false
    var effects: [EffectSpec] = []

    var isLinked: Bool { volumeRight == nil }

    /// Nothing is changed: no tap is needed for a source like this.
    var isNeutral: Bool { self == ChannelSettings() }

    /// The gain of each side, from the slider, the boost, balance and the mute.
    func gains(silenced: Bool = false) -> (left: Float, right: Float) {
        if mute || silenced { return (0, 0) }
        let boost = Float(pow(10, boostDB / 20))
        let left = Float(volume * volume) * boost
        let right = Float((volumeRight ?? volume) * (volumeRight ?? volume)) * boost
        let balanceLeft = Float(balance > 0 ? 1 - balance : 1), balanceRight = Float(balance < 0 ? 1 + balance : 1)
        return (left * balanceLeft, right * balanceRight)
    }

    mutating func setVolume(_ value: Double) {
        volume = min(max(value, 0), 1)
        if volumeRight != nil { volumeRight = volume }
    }
}

nonisolated enum ChannelMap: String, Codable, CaseIterable, Identifiable {
    case stereo, swapped, leftToBoth, rightToBoth, mono, leftOnly, rightOnly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .stereo: return "Stereo"
        case .swapped: return "Swap Left and Right"
        case .leftToBoth: return "Left to Both"
        case .rightToBoth: return "Right to Both"
        case .mono: return "Mono"
        case .leftOnly: return "Left Only"
        case .rightOnly: return "Right Only"
        }
    }
}

/// One cable.
nonisolated struct Connection: Codable, Identifiable, Equatable {
    var id = UUID()
    var from: String
    var to: String
    var gainDB = 0.0
    var delayMs = 0.0
    var map = ChannelMap.stereo
    var mute = false
    var effects: [EffectSpec] = []
    /// A cable that is switched off keeps its gain, delay and channels, and is left out of what runs.
    var enabled = true

    var gain: Float { mute ? 0 : Float(pow(10, gainDB / 20)) }
}

extension Connection {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        from = try c.decode(String.self, forKey: .from)
        to = try c.decode(String.self, forKey: .to)
        gainDB = try c.decodeIfPresent(Double.self, forKey: .gainDB) ?? 0
        delayMs = try c.decodeIfPresent(Double.self, forKey: .delayMs) ?? 0
        map = try c.decodeIfPresent(ChannelMap.self, forKey: .map) ?? .stereo
        mute = try c.decodeIfPresent(Bool.self, forKey: .mute) ?? false
        effects = try c.decodeIfPresent([EffectSpec].self, forKey: .effects) ?? []
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

nonisolated struct Bus: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var settings = ChannelSettings()
    /// A mix-minus: these sources are not heard on this bus even when something routes them to it.
    var excludes: [String] = []
}

nonisolated struct DeviceSettings: Codable, Equatable {
    var channel = ChannelSettings()
    /// For outputs that have no volume of their own (HDMI, DisplayPort): all of the Mac's sound
    /// is played through Cutout, so its level can be set here.
    var softwareVolume = false
}

nonisolated struct SoundClip: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var path: String
    var volume = 1.0
    var loop = false
    /// A shortcut that plays it, like "⌃⌥1".
    var shortcut: String?
    var color = "blue"
    var symbol = "waveform"
    var favorite = false
    var category = ""
    var mode = ClipMode.restart
    var trimStart = 0.0
    var trimEnd = 0.0
    var fadeIn = 0.0
    var fadeOut = 0.0
    var speed = 1.0

    var shape: PlaybackShape { PlaybackShape(start: trimStart, end: trimEnd, fadeIn: fadeIn, fadeOut: fadeOut, speed: speed) }
}

/// What pressing a pad does while it is already playing, and when it ends.
nonisolated enum ClipMode: String, Codable, CaseIterable, Identifiable {
    case restart, once, toggle, hold
    var id: String { rawValue }
    var title: String {
        switch self {
        case .restart: return "Restart"
        case .once: return "Play Once"
        case .toggle: return "Play / Stop"
        case .hold: return "Hold to Play"
        }
    }
    var detail: String {
        switch self {
        case .restart: return "Pressing it again starts over."
        case .once: return "Pressing it again does nothing until it ends."
        case .toggle: return "Pressing it again stops it."
        case .hold: return "Plays while the pad or shortcut is held."
        }
    }
}

extension SoundClip {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop) ?? false
        shortcut = try c.decodeIfPresent(String.self, forKey: .shortcut)
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? "blue"
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "waveform"
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        mode = try c.decodeIfPresent(ClipMode.self, forKey: .mode) ?? .restart
        trimStart = try c.decodeIfPresent(Double.self, forKey: .trimStart) ?? 0
        trimEnd = try c.decodeIfPresent(Double.self, forKey: .trimEnd) ?? 0
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 0
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
    }
}

nonisolated struct AudioConfig: Codable, Equatable {
    var version = 1
    var strips: [String: ChannelSettings] = [:]
    var buses: [Bus] = []
    var connections: [Connection] = []
    var devices: [String: DeviceSettings] = [:]
    var clips: [SoundClip] = []

    func strip(_ endpoint: String) -> ChannelSettings { strips[endpoint] ?? ChannelSettings() }
    func bus(_ endpoint: String) -> Bus? {
        guard let id = Endpoint.value(endpoint, prefix: "bus:") else { return nil }
        return buses.first { $0.id == id }
    }
    func device(_ uid: String) -> DeviceSettings { devices[uid] ?? DeviceSettings() }

    /// The settings of anything that carries sound, by its endpoint.
    func channel(_ endpoint: String) -> ChannelSettings {
        if Endpoint.isBus(endpoint) { return bus(endpoint)?.settings ?? ChannelSettings() }
        if let uid = Endpoint.value(endpoint, prefix: "dev:") { return device(uid).channel }
        return strip(endpoint)
    }

    mutating func updateChannel(_ endpoint: String, _ change: (inout ChannelSettings) -> Void) {
        if let id = Endpoint.value(endpoint, prefix: "bus:") {
            guard let index = buses.firstIndex(where: { $0.id == id }) else { return }
            change(&buses[index].settings)
        } else if let uid = Endpoint.value(endpoint, prefix: "dev:") {
            var settings = devices[uid] ?? DeviceSettings()
            change(&settings.channel)
            devices[uid] = settings == DeviceSettings() ? nil : settings
        } else {
            var settings = strips[endpoint] ?? ChannelSettings()
            change(&settings)
            strips[endpoint] = settings.isNeutral ? nil : settings
        }
    }

    /// True if anything is soloed, in which case everything else is heard only if it is soloed too.
    var soloActive: Bool {
        strips.values.contains { $0.solo } || buses.contains { $0.settings.solo }
    }
}

// MARK: - Plan

/// What has to run for one output device: which sources to hear, which buses to mix, and which
/// cables join them.
nonisolated struct DestinationPlan: Equatable {
    var deviceUID: String
    var sources: [String]
    /// Bus endpoints, in the order they have to be processed: a bus comes after the ones feeding it.
    var buses: [String]
    var edges: [Connection]
    /// Edges that go straight to the device, as the graph's last step.
    var masterEdges: [Connection] { edges.filter { $0.to == Endpoint.device(deviceUID) } }

    /// What changes the shape of the running graph. The numbers are not part of it.
    var signature: [String] {
        ["dev:" + deviceUID] + sources.sorted() + buses + edges.map { "\($0.id)>\($0.from)>\($0.to)" }
    }
}

nonisolated enum RoutingPlan {
    /// The graph to run, given what is connected. `outputs` are the uids of the devices that are
    /// there right now. A cable to one that isn't falls back to `defaultOutput`.
    static func make(_ config: AudioConfig, defaultOutput: String?, outputs: Set<String>) -> [String: DestinationPlan] {
        guard let defaultOutput else { return [:] }

        func resolved(_ endpoint: String) -> String? {
            guard Endpoint.isDevice(endpoint) else { return endpoint }
            if endpoint == Endpoint.defaultOutput { return Endpoint.device(defaultOutput) }
            let uid = String(endpoint.dropFirst(4))
            return outputs.contains(uid) ? endpoint : Endpoint.device(defaultOutput)
        }

        // The cables as they will be run: devices resolved, nothing out of nothing, no loops.
        var edges: [Connection] = []
        for var connection in config.connections where connection.enabled {
            guard let to = resolved(connection.to), connection.from != to else { continue }
            if Endpoint.isBus(connection.from), config.bus(connection.from) == nil { continue }
            if Endpoint.isBus(to) {
                guard let bus = config.bus(to) else { continue }
                // A mix-minus: this bus never carries what it was told to leave out.
                if bus.excludes.contains(connection.from) { continue }
            }
            connection.to = to
            edges.append(connection)
        }

        // An app that has settings but no cable, and a bus that goes nowhere, play to the default output.
        // A microphone or other input with settings and no cable stays silent: it was never going
        // to be heard, and changing its level must not start playing it.
        let defaultDevice = Endpoint.device(defaultOutput)
        for (endpoint, settings) in config.strips where Endpoint.value(endpoint, prefix: "app:") != nil && !settings.isNeutral {
            if !edges.contains(where: { $0.from == endpoint }) {
                edges.append(Connection(id: stableID(endpoint), from: endpoint, to: defaultDevice))
            }
        }
        for bus in config.buses {
            let endpoint = Endpoint.bus(bus.id)
            if !edges.contains(where: { $0.from == endpoint }), edges.contains(where: { $0.to == endpoint }) {
                edges.append(Connection(id: stableID(endpoint), from: endpoint, to: defaultDevice))
            }
        }

        // A clip always has somewhere to play, and an output without a volume of its own, when it is
        // the default, takes everything the Mac plays so Cutout can set its level.
        for clip in config.clips where !edges.contains(where: { $0.from == Endpoint.clip(clip.id) }) {
            edges.append(Connection(id: stableID(Endpoint.clip(clip.id)), from: Endpoint.clip(clip.id), to: defaultDevice))
        }
        if config.device(defaultOutput).softwareVolume {
            edges.append(Connection(id: stableID(Endpoint.rest), from: Endpoint.rest, to: defaultDevice))
        }

        // Loops are cut: a cable that would close one is left out.
        edges = acyclic(edges)

        // Each device that receives anything gets the part of the graph that reaches it.
        var plans: [String: DestinationPlan] = [:]
        let devices = Set(edges.map(\.to).filter(Endpoint.isDevice))
        for device in devices {
            let uid = String(device.dropFirst(4))
            var included: [Connection] = []
            var frontier = [device]
            var seen = Set<String>()
            while let node = frontier.popLast() {
                guard seen.insert(node).inserted else { continue }
                for edge in edges where edge.to == node {
                    included.append(edge)
                    frontier.append(edge.from)
                }
            }
            let sources = Set(included.map(\.from).filter(Endpoint.isSource)).sorted()
            guard !sources.isEmpty else { continue }
            let busNodes = Set(included.map(\.from).filter(Endpoint.isBus)).union(included.map(\.to).filter(Endpoint.isBus))
            plans[uid] = DestinationPlan(deviceUID: uid, sources: sources, buses: order(busNodes, edges: included), edges: included)
        }
        return plans
    }

    private static func stableID(_ text: String) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        for (index, byte) in text.utf8.enumerated() { bytes[index % 16] = bytes[index % 16] &* 31 &+ byte &+ UInt8(truncatingIfNeeded: index) }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// Buses with those feeding them first.
    private static func order(_ buses: Set<String>, edges: [Connection]) -> [String] {
        var ordered: [String] = []
        var remaining = buses
        while !remaining.isEmpty {
            let ready = remaining.filter { bus in
                !edges.contains { $0.to == bus && remaining.contains($0.from) }
            }.sorted()
            if ready.isEmpty { ordered += remaining.sorted(); break }
            ordered += ready
            remaining.subtract(ready)
        }
        return ordered
    }

    /// Drops any cable that would make a loop between buses, keeping the earlier ones.
    static func acyclic(_ edges: [Connection]) -> [Connection] {
        var kept: [Connection] = []
        for edge in edges {
            if Endpoint.isBus(edge.from), Endpoint.isBus(edge.to), reaches(edge.to, edge.from, in: kept) { continue }
            kept.append(edge)
        }
        return kept
    }

    private static func reaches(_ start: String, _ target: String, in edges: [Connection]) -> Bool {
        var seen = Set<String>()
        var stack = [start]
        while let node = stack.popLast() {
            if node == target { return true }
            guard seen.insert(node).inserted else { continue }
            stack += edges.filter { $0.from == node }.map(\.to)
        }
        return false
    }
}
