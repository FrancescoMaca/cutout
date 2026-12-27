//
//  QuickMixer.swift
//  Cutout
//
//  The small mixer in the island: whatever is playing, with a level and a meter, and a way into
//  the full window.
//

import SwiftUI

struct QuickMixer: View {
    @ObservedObject var engine: AudioEngine
    let openWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Audio").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Open Mixer", action: openWindow).buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            }
            if let reason = engine.pausedReason {
                Text(reason).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }
            ForEach(engine.problems.sorted(by: { $0.key < $1.key }).prefix(2), id: \.key) { _, message in
                Text(message).font(.system(size: 11)).foregroundStyle(.orange)
            }
            let playing = engine.apps.filter(\.isPlaying)
            if playing.isEmpty && engine.pausedReason == nil {
                Text("Nothing is playing.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            }
            ForEach(playing.prefix(4)) { app in
                row(app.endpoint, name: app.name)
            }
            if let uid = engine.defaultOutputUID, let device = engine.device(uid: uid) {
                Divider().opacity(0.3)
                row(Endpoint.device(uid), name: device.name)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
    }

    private func row(_ endpoint: String, name: String) -> some View {
        let s = engine.config.channel(endpoint)
        return LiveLevels(engine: engine, endpoint: endpoint) { levels in
            HStack(spacing: 8) {
                Text(name).font(.system(size: 11)).lineLimit(1).frame(width: 90, alignment: .leading)
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { s.volume }, set: { engine.setVolume($0, for: endpoint) }), in: 0...1).controlSize(.mini)
                    LevelBar(levels: levels, thickness: 3)
                }
                Button { engine.setMute(!s.mute, for: endpoint) } label: {
                    Image(systemName: s.mute ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 11))
                        .foregroundStyle(s.mute ? .red : .white.opacity(0.8))
                }.buttonStyle(.plain).frame(width: 18)
            }
        }
    }
}
