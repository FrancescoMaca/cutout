//
//  AudioMixerAddon.swift
//  Cutout
//
//  The Audio Mixer's way in. It owns the engine, gives the music page a level and an output for
//  each player, puts a small mixer in the island and opens the full window. Without this add-on
//  Cutout never touches an app's sound.
//

import AppKit
import Combine
import SwiftUI

@objc(CutoutAudioMixerAddon)
final class AudioMixerAddon: NSObject, CutoutAddon {
    private var engine: AudioEngine?
    private var window: MixerWindowController?
    private var host: CutoutAddonHost?
    private var defaultsObserver: NSObjectProtocol?
    private var noticeObserver: Any?

    func start(host: CutoutAddonHost) {
        self.host = host
        let engine = AudioEngine()
        self.engine = engine
        window = MixerWindowController(engine: engine)
        engine.start()
        noticeObserver = engine.$notice.sink { [weak self] notice in
            if notice != nil { self?.host?.showToast("toast") }
        }
        // Every app setting fires this, many times a second at times, so only a change to one of the
        // audio settings may reconcile the engine.
        var last = AudioSettings.fingerprint
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak engine] _ in
            MainActor.assumeIsolated {
                let now = AudioSettings.fingerprint
                guard now != last else { return }
                last = now
                engine?.reconcile()
            }
        }
    }

    func stop() {
        // Every app gets its sound back.
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        noticeObserver = nil
        window?.close()
        window = nil
        engine?.shutDown()
        engine = nil
    }

    func uninstall() {
        let defaults = UserDefaults.standard
        for key in ["appAudioRoutes", "audioAggregates", "audioEngineEnabled", "audioPauseForRecorders", "audioRecordingFormat",
                    "audioRecordingsFolder", "audioReplayEnabled", "audioReplaySeconds", "audioReplaySource", "audioAPIEnabled", "audioIslandMeters"] {
            defaults.removeObject(forKey: key)
        }
        try? FileManager.default.removeItem(at: AudioPaths().root)
    }

    func perform(action: String) {
        switch action {
        case "reset":
            engine?.replaceConfig(AudioConfig())
        case "menu.window", "window", "toggle":
            window?.show()
        default:
            break
        }
    }

    func settingsState() -> [String: Any] { [:] }

    func settingsPage() -> [[String: Any]] {
        [
            [
                "items": [
                    ["type": "button", "title": "Mixer", "detail": "Levels, routing, devices, effects, recording and the soundboard.", "label": "Open Mixer", "action": "window"],
                    ["type": "toggle", "key": "audioEngineEnabled", "title": "Process audio", "detail": "Turn off to give every app its sound back untouched.", "default": true],
                    ["type": "toggle", "key": "audioPauseForRecorders", "title": "Step aside for recorders", "detail": "While OBS and other screen or audio recorders are open, leave audio alone.", "default": true],
                    ["type": "choice", "key": "audioRecordingFormat", "title": "Recording format",
                     "options": RecordingFormat.allCases.map { ["value": $0.rawValue, "title": $0.title] }, "default": RecordingFormat.flac.rawValue, "style": "menu"]
                ]
            ],
            [
                "title": "Reset",
                "items": [
                    ["type": "button", "title": "Everything", "label": "Reset All", "confirmLabel": "Reset Now", "destructive": true, "action": "reset"]
                ],
                "footer": [
                    "An app that is left at full volume on the Mac's output isn't touched at all. For the others Cutout moves the sound to a device of its own and plays it again, so leave this add-on out if you record or produce audio. While OBS and a few other recorders are open, Cutout leaves audio alone."
                ]
            ]
        ]
    }

    func contributions() -> [[String: Any]] {
        [["slot": AddonContribution.tab, "id": "quick", "title": "Audio", "symbol": "slider.vertical.3", "width": 360.0, "height": 230.0],
         ["slot": AddonContribution.menuItem, "id": "window", "title": "Audio Mixer…"],
         ["slot": AddonContribution.toast, "id": "toast", "width": 220.0, "height": 40.0],
         ["slot": AddonContribution.musicVolume, "id": "volume"],
         ["slot": AddonContribution.musicOutput, "id": "output"]]
    }

    func view(for id: String) -> Any? {
        guard let engine else { return nil }
        if id == "toast" { return AnyView(ToastView(engine: engine)) }
        guard id == "quick" else { return nil }
        return AnyView(QuickMixer(engine: engine, openWindow: { [weak self] in self?.window?.show() }))
    }

    func view(for id: String, context: [String: Any]) -> Any? {
        guard let engine, let player = context["player"] as? String else { return nil }
        let name = context["playerName"] as? String ?? ""
        switch id {
        case "volume":
            return AnyView(MixerVolumeRow(
                engine: engine, endpoint: Endpoint.app(player), name: name,
                icon: context["icon"] as? NSImage, tint: context["tint"] as? Color ?? .white))
        case "output":
            let devices = (context["devices"] as? [[String: String]] ?? []).compactMap { item -> MixerDevice? in
                guard let uid = item["uid"], let name = item["name"] else { return nil }
                return MixerDevice(uid: uid, name: name)
            }
            return AnyView(MixerOutputSection(engine: engine, endpoint: Endpoint.app(player), name: name, devices: devices))
        default:
            return nil
        }
    }
}

struct ToastView: View {
    @ObservedObject var engine: AudioEngine
    var body: some View {
        Label(engine.notice ?? "", systemImage: "checkmark.circle.fill")
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MixerDevice: Identifiable {
    let uid: String
    let name: String
    var id: String { uid }
}

/// This player's own level, a share of what the Mac is set to.
private struct MixerVolumeRow: View {
    @ObservedObject var engine: AudioEngine
    let endpoint: String
    let name: String
    let icon: NSImage?
    let tint: Color
    @State private var lastVolume = 1.0

    var body: some View {
        Group {
            if let problem = engine.problems.first(where: { $0.key.hasPrefix("permission") })?.value ?? engine.problems.values.first {
                Text(problem)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let settings = engine.config.channel(endpoint)
                let volume = settings.mute ? 0 : settings.volume
                MusicVolumeControl(
                    volume: volume,
                    isMuted: volume <= 0.01,
                    waveformColor: tint,
                    icon: icon,
                    name: name.isEmpty ? "This app" : name,
                    onVolumeChange: { value in
                        if value > 0.01 { lastVolume = value }
                        engine.edit { $0.updateChannel(endpoint) { $0.setVolume(value); $0.mute = false } }
                    },
                    onToggleMute: {
                        if volume > 0.01 { lastVolume = volume; engine.setVolume(0, for: endpoint) }
                        else { engine.edit { $0.updateChannel(endpoint) { $0.setVolume(lastVolume); $0.mute = false } } }
                    }
                )
            }
        }
        .frame(height: 24)
    }
}

/// The part of the output menu that is for one player.
private struct MixerOutputSection: View {
    @ObservedObject var engine: AudioEngine
    let endpoint: String
    let name: String
    let devices: [MixerDevice]

    var body: some View {
        Section("Only \(name)") {
            Toggle("Same as the Mac", isOn: Binding(
                get: { engine.singleRoute(of: endpoint) == nil },
                set: { _ in engine.route(endpoint, to: nil) }
            ))
            ForEach(devices) { device in
                Toggle(device.name, isOn: Binding(
                    get: { engine.singleRoute(of: endpoint) == device.uid },
                    set: { _ in engine.route(endpoint, to: device.uid) }
                ))
            }
        }
    }
}
