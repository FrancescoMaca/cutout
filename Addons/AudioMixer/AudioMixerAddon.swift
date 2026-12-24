//
//  AudioMixerAddon.swift
//  Cutout
//
//  The Audio Mixer's way in: a level and an output for each player, placed on the music page.
//  Without this add-on Cutout never touches an app's sound.
//

import AppKit
import SwiftUI

@objc(CutoutAudioMixerAddon)
final class AudioMixerAddon: NSObject, CutoutAddon {
    private var router: AppAudioRouter?

    func start(host: CutoutAddonHost) {
        let router = AppAudioRouter()
        self.router = router
        router.start()
    }

    func stop() {
        // Every app gets its sound back.
        router?.shutDown()
        router = nil
    }

    func uninstall() {
        UserDefaults.standard.removeObject(forKey: "appAudioRoutes")
    }

    func perform(action: String) {
        if action == "reset" { router?.resetAll() }
    }

    func settingsState() -> [String: Any] { [:] }

    func settingsPage() -> [[String: Any]] {
        [[
            "items": [
                ["type": "button", "title": "Players", "label": "Reset All", "confirmLabel": "Reset Now",
                 "destructive": true, "action": "reset"]
            ],
            "footer": [
                "Each player on the music page gets its own volume, and its own speakers if you choose some, from the output button and the volume slider.",
                "An app that is left at full volume on the Mac's output isn't touched at all. For the others Cutout moves the sound to a device of its own and plays it again, so leave this add-on out if you record or produce audio. While OBS and a few other recorders are open, Cutout leaves audio alone."
            ]
        ]]
    }

    func contributions() -> [[String: Any]] {
        [["slot": AddonContribution.musicVolume, "id": "volume"],
         ["slot": AddonContribution.musicOutput, "id": "output"]]
    }

    func view(for id: String, context: [String: Any]) -> Any? {
        guard let router, let player = context["player"] as? String else { return nil }
        let name = context["playerName"] as? String ?? ""
        switch id {
        case "volume":
            return AnyView(MixerVolumeRow(
                router: router, player: player, name: name,
                icon: context["icon"] as? NSImage, tint: context["tint"] as? Color ?? .white))
        case "output":
            let devices = (context["devices"] as? [[String: String]] ?? []).compactMap { item -> MixerDevice? in
                guard let uid = item["uid"], let name = item["name"] else { return nil }
                return MixerDevice(uid: uid, name: name)
            }
            return AnyView(MixerOutputSection(router: router, player: player, name: name, devices: devices))
        default:
            return nil
        }
    }
}

struct MixerDevice: Identifiable {
    let uid: String
    let name: String
    var id: String { uid }
}

/// This player's own level, a share of what the Mac is set to.
private struct MixerVolumeRow: View {
    @ObservedObject var router: AppAudioRouter
    let player: String
    let name: String
    let icon: NSImage?
    let tint: Color

    var body: some View {
        Group {
            if let problem = router.problems[player] {
                Text(problem.message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let volume = router.route(for: player).volume
                MusicVolumeControl(
                    volume: volume,
                    isMuted: volume <= 0.01,
                    waveformColor: tint,
                    icon: icon,
                    name: name.isEmpty ? "This app" : name,
                    onVolumeChange: { router.setVolume($0, for: player) },
                    onToggleMute: { router.toggleMute(player) }
                )
            }
        }
        .frame(height: 24)
    }
}

/// The part of the output menu that is for one player.
private struct MixerOutputSection: View {
    @ObservedObject var router: AppAudioRouter
    let player: String
    let name: String
    let devices: [MixerDevice]

    var body: some View {
        Section("Only \(name)") {
            Toggle("Same as the Mac", isOn: Binding(
                get: { router.route(for: player).outputUID == nil },
                set: { _ in router.setOutput(nil, for: player) }
            ))
            ForEach(devices) { device in
                Toggle(device.name, isOn: Binding(
                    get: { router.route(for: player).outputUID == device.uid },
                    set: { _ in router.setOutput(device.uid, for: player) }
                ))
            }
        }
    }
}
