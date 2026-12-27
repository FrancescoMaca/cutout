//
//  AudioStorage.swift
//  Cutout
//
//  Where the audio add-on keeps what it knows, and how it picks up what the old per-app routing
//  remembered.
//

import Foundation

struct AudioPaths {
    let root: URL

    init() {
        // A way to run the windows on their own, without touching what is really saved.
        if let override = ProcessInfo.processInfo.environment["CUTOUT_AUDIO_ROOT"] {
            root = URL(fileURLWithPath: override, isDirectory: true)
            return
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("Cutout/Audio", isDirectory: true)
    }

    var config: URL { root.appendingPathComponent("config.json") }
    var profiles: URL { root.appendingPathComponent("profiles.json") }
    var rules: URL { root.appendingPathComponent("rules.json") }
    var ruleLog: URL { root.appendingPathComponent("rule-log.json") }
    var clips: URL { root.appendingPathComponent("Clips", isDirectory: true) }
}

enum AudioStore {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func write<T: Encodable>(_ value: T, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func loadConfig(_ paths: AudioPaths) -> AudioConfig? { load(AudioConfig.self, from: paths.config) }
    static func save(_ config: AudioConfig, _ paths: AudioPaths) { write(config, to: paths.config) }
}

enum AudioMigration {
    /// What the add-on's first version remembered: a level and an output for each app.
    private struct OldRoute: Codable {
        var outputUID: String?
        var volume: Double = 1
    }

    static func fromAppRoutes() -> AudioConfig? {
        guard let data = UserDefaults.standard.data(forKey: "appAudioRoutes"),
              let old = try? JSONDecoder().decode([String: OldRoute].self, from: data), !old.isEmpty else { return nil }
        var config = AudioConfig()
        for (bundle, route) in old {
            let endpoint = Endpoint.app(bundle)
            config.updateChannel(endpoint) { $0.setVolume(route.volume) }
            if let uid = route.outputUID { config.connections.append(Connection(from: endpoint, to: Endpoint.device(uid))) }
        }
        return config
    }
}
