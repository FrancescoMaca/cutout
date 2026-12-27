//
//  MixerView.swift
//  Cutout
//
//  The mixer: a strip for each app, input, clip and bus, and for each output at the end.
//

import SwiftUI

struct MixerView: View {
    @ObservedObject var engine: AudioEngine
    @State private var effectsFor: String?

    private var sourceEndpoints: [String] {
        var list = engine.apps.map(\.endpoint)
        let known = Set(list)
        for key in engine.config.strips.keys where key.hasPrefix("app:") && !known.contains(key) { list.append(key) }
        list += engine.inputs.filter { !$0.isPrivate }.map { Endpoint.input($0.uid) }
        list += engine.config.clips.map { Endpoint.clip($0.id) }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            if let reason = engine.pausedReason { Banner(text: reason, symbol: "pause.circle") }
            ForEach(engine.problems.sorted(by: { $0.key < $1.key }), id: \.key) { _, message in
                Banner(text: message, symbol: "exclamationmark.triangle")
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(sourceEndpoints, id: \.self) { endpoint in
                        Strip(engine: engine, endpoint: endpoint, showRoute: true, onEffects: { effectsFor = endpoint })
                    }
                    if !engine.config.buses.isEmpty {
                        Divider()
                        ForEach(engine.config.buses) { bus in
                            Strip(engine: engine, endpoint: Endpoint.bus(bus.id), showRoute: false, onEffects: { effectsFor = Endpoint.bus(bus.id) })
                        }
                    }
                    Divider()
                    ForEach(engine.outputs.filter { !$0.isPrivate }) { device in
                        Strip(engine: engine, endpoint: Endpoint.device(device.uid), showRoute: false, onEffects: { effectsFor = Endpoint.device(device.uid) })
                    }
                }
                .padding(14)
            }
            if sourceEndpoints.isEmpty {
                Text("Play something and it shows up here.").foregroundStyle(.secondary).padding()
            }
        }
        .sheet(item: Binding(get: { effectsFor.map { Wrapped(id: $0) } }, set: { effectsFor = $0?.id })) { item in
            EffectsEditor(engine: engine, endpoint: item.id)
        }
    }
}

struct Wrapped: Identifiable { let id: String }

struct Banner: View {
    let text: String
    let symbol: String
    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.15))
    }
}

/// One vertical channel strip.
struct Strip: View {
    @ObservedObject var engine: AudioEngine
    let endpoint: String
    var showRoute: Bool
    var onEffects: () -> Void

    private var settings: ChannelSettings { engine.config.channel(endpoint) }
    private var isDevice: Bool { Endpoint.isDevice(endpoint) }

    var body: some View {
        let s = settings
        VStack(spacing: 8) {
            Text(engine.name(of: endpoint))
                .font(.caption.weight(.semibold))
                .lineLimit(2).multilineTextAlignment(.center)
                .frame(width: 92, height: 30)

            LiveLevels(engine: engine, endpoint: endpoint) { levels in
                VStack(spacing: 4) {
                    HStack(spacing: 6) {
                        LevelBar(levels: levels, vertical: true, thickness: 6).frame(height: 150)
                        Slider(value: Binding(get: { s.volume }, set: { engine.setVolume($0, for: endpoint) }), in: 0...1)
                            .frame(width: 150).rotationEffect(.degrees(-90)).frame(width: 22, height: 150)
                    }
                    Text("\(formatDB(levels.peakDB)) dB").font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
                    Text("\(formatDB(levels.shortTerm)) LUFS").font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
                }
            }

            Text("\(Int((s.volume * 100).rounded()))%").font(.caption2.monospacedDigit())

            HStack(spacing: 4) {
                toggle("M", on: s.mute, tint: .red) { engine.setMute(!s.mute, for: endpoint) }
                if !isDevice { toggle("S", on: s.solo, tint: .yellow) { engine.setSolo(!s.solo, for: endpoint) } }
                toggle("fx", on: !s.effects.isEmpty, tint: .blue) { onEffects() }
            }

            VStack(spacing: 2) {
                Text("Boost \(Int(s.boostDB)) dB").font(.system(size: 9)).foregroundStyle(.secondary)
                Slider(value: Binding(get: { s.boostDB }, set: { v in engine.edit { $0.updateChannel(endpoint) { $0.boostDB = v } } }), in: 0...12, step: 1)
                Text(s.pan == 0 ? "Pan C" : String(format: "Pan %@%d", s.pan < 0 ? "L" : "R", Int(abs(s.pan) * 100))).font(.system(size: 9)).foregroundStyle(.secondary)
                Slider(value: Binding(get: { s.pan }, set: { v in engine.edit { $0.updateChannel(endpoint) { $0.pan = abs(v) < 0.04 ? 0 : v } } }), in: -1...1)
            }.controlSize(.mini).frame(width: 92)

            if showRoute { routeMenu }
            if isDevice, let uid = Endpoint.value(endpoint, prefix: "dev:"), let info = engine.device(uid: uid), info.needsSoftwareVolume {
                Toggle("Software volume", isOn: Binding(
                    get: { engine.config.device(uid).softwareVolume },
                    set: { v in engine.edit { var d = $0.devices[uid] ?? DeviceSettings(); d.softwareVolume = v; $0.devices[uid] = d == DeviceSettings() ? nil : d } }))
                    .font(.system(size: 9)).toggleStyle(.checkbox).controlSize(.mini)
            }
        }
        .padding(8)
        .frame(width: 116)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(isDevice ? 0.09 : 0.05)))
    }

    private func toggle(_ label: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 11, weight: .bold)).frame(width: 26, height: 20)
                .background(RoundedRectangle(cornerRadius: 4).fill(on ? tint : .white.opacity(0.12)))
                .foregroundStyle(on ? .black : .primary)
        }.buttonStyle(.plain)
    }

    private var routeMenu: some View {
        let current = engine.singleRoute(of: endpoint)
        let label = current.flatMap { engine.device(uid: $0)?.name } ?? "Mac's Output"
        return Menu {
            Button { engine.route(endpoint, to: nil) } label: { Label("Mac's Output", systemImage: current == nil ? "checkmark" : "") }
            ForEach(engine.outputs.filter { !$0.isPrivate }) { device in
                Button { engine.route(endpoint, to: device.uid) } label: { Label(device.name, systemImage: current == device.uid ? "checkmark" : "") }
            }
        } label: {
            Text(label).font(.system(size: 10)).lineLimit(1).frame(width: 84)
        }
        .menuStyle(.borderlessButton).controlSize(.small)
    }
}
