//
//  Inspector.swift
//  Cutout
//
//  Everything about one channel that doesn't need to be on the strip: gain, pan, stereo
//  link, loudness, effects and each cable it sends.
//

import SwiftUI

struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).mixerGroup()
        }
    }
}

struct ParamRow: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var resting: Double
    var format: (Double) -> String
    var tint: Color = MX.blue

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(MX.labelFont).frame(width: 62, alignment: .leading)
            Fader(value: $value, range: range, resting: resting, vertical: false, tint: tint)
            Text(format(value)).font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .frame(width: 52, alignment: .trailing)
                .foregroundStyle(.secondary)
        }
    }
}

struct Inspector: View {
    @ObservedObject var engine: AudioEngine
    @ObservedObject var layout: MixerLayout
    let endpoint: String
    @State private var editingEffects = false

    private var s: ChannelSettings { engine.config.channel(endpoint) }
    private var isDevice: Bool { Endpoint.isDevice(endpoint) }

    private func change(_ edit: @escaping (inout ChannelSettings) -> Void) { engine.edit { $0.updateChannel(endpoint, edit) } }

    private var kind: String {
        if endpoint.hasPrefix("app:") { return "Application" }
        if endpoint.hasPrefix("in:") { return "Input" }
        if endpoint.hasPrefix("bus:") { return "Bus" }
        if endpoint.hasPrefix("clip:") { return "Sound" }
        return "Output"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    ChannelIcon(engine: engine, endpoint: endpoint, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(engine.name(of: endpoint)).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        Text(kind).font(MX.detailFont).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { layout.selected = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain).help("Close the inspector")
                }

                if let id = Endpoint.value(endpoint, prefix: "bus:"), let bus = engine.config.buses.first(where: { $0.id == id }) {
                    TextField("Name", text: Binding(get: { bus.name }, set: { v in engine.edit { c in if let i = c.buses.firstIndex(where: { $0.id == id }) { c.buses[i].name = v } } }))
                        .textFieldStyle(.roundedBorder)
                }

                InspectorSection(title: "Level") {
                    ParamRow(title: s.isLinked ? "Volume" : "Left", value: Binding(get: { s.volume }, set: { v in engine.setVolume(v, for: endpoint) }), range: 0...1, resting: 1, format: { "\(Int($0 * 100))%" }, tint: s.mute ? .gray : MX.blue)
                    if !s.isLinked {
                        ParamRow(title: "Right", value: Binding(get: { s.volumeRight ?? s.volume }, set: { v in change { $0.volumeRight = v } }), range: 0...1, resting: 1, format: { "\(Int($0 * 100))%" })
                    }
                    ParamRow(title: "Boost", value: Binding(get: { s.boostDB }, set: { v in change { $0.boostDB = v.rounded() } }), range: 0...12, resting: 0, format: { "+\(Int($0)) dB" }, tint: MX.warn)
                    ParamRow(title: "Pan", value: Binding(get: { s.pan }, set: { v in change { $0.pan = abs(v) < 0.04 ? 0 : v } }), range: -1...1, resting: 0,
                             format: { $0 == 0 ? "Center" : "\(Int(abs($0) * 100)) \($0 < 0 ? "L" : "R")" })
                    ParamRow(title: "Balance", value: Binding(get: { s.balance }, set: { v in change { $0.balance = abs(v) < 0.04 ? 0 : v } }), range: -1...1, resting: 0,
                             format: { $0 == 0 ? "Even" : "\(Int(abs($0) * 100)) \($0 < 0 ? "L" : "R")" })
                    Toggle("Link left and right", isOn: Binding(get: { s.isLinked }, set: { linked in change { $0.volumeRight = linked ? nil : $0.volume } }))
                    Toggle("Play as mono", isOn: Binding(get: { s.mono }, set: { v in change { $0.mono = v } }))
                }
                .toggleStyle(.switch).controlSize(.small)

                if isDevice, let uid = Endpoint.value(endpoint, prefix: "dev:"), let info = engine.device(uid: uid), info.needsSoftwareVolume {
                    InspectorSection(title: "Volume Control") {
                        Toggle("Control the volume in software", isOn: Binding(
                            get: { engine.config.device(uid).softwareVolume },
                            set: { v in engine.edit { var d = $0.devices[uid] ?? DeviceSettings(); d.softwareVolume = v; $0.devices[uid] = d == DeviceSettings() ? nil : d } }))
                            .toggleStyle(.switch).controlSize(.small)
                        Text("This output has no volume of its own. Cutout plays the Mac's sound through itself so the slider can work.")
                            .font(MX.detailFont).foregroundStyle(.secondary)
                    }
                }

                InspectorSection(title: "Loudness") {
                    LiveLevels(engine: engine, endpoint: endpoint) { reading, resetClip in
                        VStack(spacing: 6) {
                            loudnessRow("Peak", "\(formatDB(reading.levels.peakDB)) dB", accent: reading.clipped ? MX.record : nil)
                            loudnessRow("Highest peak", "\(formatDB(DSP.db(reading.levels.maxPeak))) dB")
                            loudnessRow("Momentary", "\(formatDB(reading.levels.momentary)) LUFS")
                            loudnessRow("Short-term", "\(formatDB(reading.levels.shortTerm)) LUFS")
                            loudnessRow("Integrated", "\(formatDB(reading.levels.integrated)) LUFS")
                            HStack {
                                Spacer()
                                Button("Reset") { resetClip(); engine.bank.meter(endpoint)?.reset() }.controlSize(.small)
                            }
                        }
                    }
                }

                InspectorSection(title: "Effects") {
                    if s.effects.isEmpty {
                        Button("Add Effects…") { editingEffects = true }.controlSize(.small)
                    } else {
                        ForEach(s.effects) { effect in
                            HStack(spacing: 6) {
                                Circle().fill(effect.bypass ? Color.secondary : MX.signal).frame(width: 6, height: 6)
                                Text(effect.kind.title).font(MX.labelFont).foregroundStyle(effect.bypass ? .secondary : .primary)
                            }
                        }
                    }
                    if !s.effects.isEmpty { Button("Edit Effects…") { editingEffects = true }.controlSize(.small) }
                }

                if !isDevice || !engine.incoming(to: endpoint).isEmpty {
                    InspectorSection(title: "Routing") { routing }
                }
            }
            .padding(16)
        }
        .background(.background.opacity(0.4))
        .sheet(isPresented: $editingEffects) { EffectsEditor(engine: engine, endpoint: endpoint) }
    }

    private func loudnessRow(_ title: String, _ value: String, accent: Color? = nil) -> some View {
        HStack { Text(title).font(MX.labelFont); Spacer(); Text(value).font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit()).foregroundStyle(accent ?? .secondary) }
    }

    @ViewBuilder
    private var routing: some View {
        if !isDevice {
            let routes = engine.routes(from: endpoint)
            if routes.isEmpty {
                Label("Plays on the System Output", systemImage: "arrow.right").font(MX.detailFont).foregroundStyle(.secondary)
            }
            ForEach(routes) { route in RouteEditor(engine: engine, connectionID: route.id, showSource: false) }
            RouteChip(engine: engine, endpoint: endpoint)
        }
        let incoming = engine.incoming(to: endpoint)
        if !incoming.isEmpty {
            Text(isDevice ? "Heard here" : "Receives").font(MX.detailFont).foregroundStyle(.secondary)
            ForEach(incoming) { route in RouteEditor(engine: engine, connectionID: route.id, showSource: true) }
        }
    }
}

extension AudioEngine {
    func incoming(to endpoint: String) -> [Connection] { config.connections.filter { $0.to == endpoint } }
}

/// One cable: switch it, mute it, set its gain, delay and channels, or remove it.
struct RouteEditor: View {
    @ObservedObject var engine: AudioEngine
    let connectionID: UUID
    var showSource: Bool
    @State private var open: Bool

    init(engine: AudioEngine, connectionID: UUID, showSource: Bool, expanded: Bool = false) {
        self.engine = engine; self.connectionID = connectionID; self.showSource = showSource
        _open = State(initialValue: expanded)
    }

    private var index: Int? { engine.config.connections.firstIndex { $0.id == connectionID } }

    private func edit(_ change: @escaping (inout Connection) -> Void) {
        engine.edit { if let i = $0.connections.firstIndex(where: { $0.id == connectionID }) { change(&$0.connections[i]) } }
    }

    var body: some View {
        if let index {
            let c = engine.config.connections[index]
            let other = showSource ? c.from : c.to
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(get: { c.enabled }, set: { v in edit { $0.enabled = v } })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        .help(c.enabled ? "Switch this route off. Its settings are kept." : "Switch this route on")
                    ChannelIcon(engine: engine, endpoint: other, size: 20)
                    Text(engine.name(of: other)).font(MX.labelFont).lineLimit(1)
                        .foregroundStyle(c.enabled ? .primary : .secondary)
                    Spacer()
                    if c.mute { StatusPill(text: "Muted", color: MX.warn) }
                    Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: { Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)).font(.system(size: 10, weight: .bold)) }
                        .buttonStyle(.plain).help("Gain, delay and channels")
                }
                if open {
                    VStack(alignment: .leading, spacing: 8) {
                        ParamRow(title: "Gain", value: Binding(get: { c.gainDB }, set: { v in edit { $0.gainDB = v.rounded() } }), range: -30...12, resting: 0, format: { String(format: "%+.0f dB", $0) })
                        ParamRow(title: "Delay", value: Binding(get: { c.delayMs }, set: { v in edit { $0.delayMs = v.rounded() } }), range: 0...500, resting: 0, format: { "\(Int($0)) ms" })
                        Picker("Channels", selection: Binding(get: { c.map }, set: { v in edit { $0.map = v } })) {
                            ForEach(ChannelMap.allCases) { Text($0.title).tag($0) }
                        }.controlSize(.small)
                        HStack {
                            Toggle("Mute", isOn: Binding(get: { c.mute }, set: { v in edit { $0.mute = v } })).toggleStyle(.switch).controlSize(.mini)
                            Spacer()
                            Button("Reset") { edit { $0.gainDB = 0; $0.delayMs = 0; $0.map = .stereo } }.controlSize(.small)
                                .disabled(c.gainDB == 0 && c.delayMs == 0 && c.map == .stereo).help("Put gain, delay and channels back")
                        }
                        Text("Switching a route off stops it and keeps its settings. Muting keeps it connected but silent.")
                            .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                        Divider()
                        Button("Delete Route…", role: .destructive) { engine.removeRoute(connectionID) }.controlSize(.small)
                    }
                    .padding(.leading, 4)
                }
            }
        }
    }
}
