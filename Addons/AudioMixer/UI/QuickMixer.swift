//
//  QuickMixer.swift
//  Cutout
//
//  The small mixer in the island: the master, whatever is playing, a recording's status and the
//  replay buffer's save button, with a way into the full window.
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
                if !engine.profiles.isEmpty {
                    Menu {
                        ForEach(engine.profiles) { profile in
                            Button { engine.applyProfile(profile.id) } label: { Label(profile.name, systemImage: engine.activeProfile == profile.id ? "checkmark" : "") }
                        }
                    } label: { Image(systemName: "square.stack.3d.up") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24).help("Presets")
                }
                Button(action: openWindow) { Image(systemName: "slider.vertical.3") }.buttonStyle(.plain).help("Open the mixer")
            }

            if let reason = engine.pausedReason {
                Text(reason).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            } else if let problem = engine.problems.first(where: { !$0.key.hasPrefix("note") })?.value {
                Text(problem).font(.system(size: 11)).foregroundStyle(MX.warn).fixedSize(horizontal: false, vertical: true)
            }

            if let recording = engine.recordings.first {
                HStack(spacing: 8) {
                    Circle().fill(MX.record).frame(width: 8, height: 8)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(Duration.seconds(Date().timeIntervalSince(recording.started)).formatted(.time(pattern: .minuteSecond))).font(.system(size: 12, weight: .medium).monospacedDigit())
                    }
                    Text(engine.recordings.count == 1 ? engine.name(of: recording.endpoint) : "\(engine.recordings.count) tracks").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    Spacer()
                    Button { engine.stopAllRecordings() } label: { Image(systemName: "stop.fill").foregroundStyle(MX.record) }.buttonStyle(.plain).help("Stop recording")
                }
                .padding(8).background(MX.record.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            }

            if let uid = engine.defaultOutputUID, engine.device(uid: uid) != nil { row(Endpoint.device(uid), master: true) }
            let playing = engine.apps.filter(\.isPlaying)
            ForEach(playing.prefix(3)) { row($0.endpoint, master: false) }
            if playing.isEmpty && engine.pausedReason == nil { Text("Nothing is playing").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)) }

            HStack(spacing: 8) {
                if engine.replayIsRunning {
                    Button { engine.saveReplay(seconds: 30) } label: { Label("Save Last 30 s", systemImage: "gobackward.30") }
                        .buttonStyle(.plain).font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 4).background(.white.opacity(0.12), in: Capsule())
                }
                if engine.recordings.isEmpty {
                    Button { engine.startRecording(Endpoint.defaultOutput) } label: { Label("Record", systemImage: "record.circle") }
                        .buttonStyle(.plain).font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 4).background(.white.opacity(0.12), in: Capsule())
                }
                if !engine.clipsPlaying.isEmpty {
                    Button { engine.stopAllClips() } label: { Label("Stop Sounds", systemImage: "stop.fill") }
                        .buttonStyle(.plain).font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 4).background(MX.record.opacity(0.4), in: Capsule())
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
    }

    private func row(_ endpoint: String, master: Bool) -> some View {
        let s = engine.config.channel(endpoint)
        return LiveLevels(engine: engine, endpoint: endpoint) { reading, _ in
            HStack(spacing: 8) {
                ChannelIcon(engine: engine, endpoint: endpoint, size: 22)
                VStack(spacing: 3) {
                    Fader(value: Binding(get: { s.volume }, set: { engine.setVolume($0, for: endpoint) }), vertical: false, tint: s.mute ? .gray : MX.blue).frame(height: 16)
                    MeterView(reading: reading, vertical: false, thickness: 3, showClip: false)
                }
                Button { engine.setMute(!s.mute, for: endpoint) } label: {
                    Image(systemName: s.mute ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 11)).foregroundStyle(s.mute ? MX.record : .white.opacity(0.8))
                }.buttonStyle(.plain).frame(width: 18).help(s.mute ? "Unmute" : "Mute")
            }
        }
    }
}
