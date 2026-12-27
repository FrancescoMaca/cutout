//
//  Mixer.swift
//  Cutout
//
//  The mixer: channels in groups, a master that is always in view, and an inspector for
//  everything past volume, meter, mute, solo and where it goes.
//

import AppKit
import SwiftUI

/// How the mixer is arranged. This is about the window, not the sound, so it isn't part of undo.
@MainActor
final class MixerLayout: ObservableObject {
    struct Saved: Codable {
        var pinned: [String] = []
        var hidden: [String] = []
        var collapsed: [String] = []
        var order: [String] = []
        var hideInactive = false
    }

    @Published var saved: Saved { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: "audioMixerLayout") } }
    @Published var selected: String?

    init() {
        saved = UserDefaults.standard.data(forKey: "audioMixerLayout").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    func isPinned(_ e: String) -> Bool { saved.pinned.contains(e) }
    func togglePin(_ e: String) { if let i = saved.pinned.firstIndex(of: e) { saved.pinned.remove(at: i) } else { saved.pinned.append(e) } }
    func hide(_ e: String) { if !saved.hidden.contains(e) { saved.hidden.append(e) }; if selected == e { selected = nil } }
    func show(_ e: String) { saved.hidden.removeAll { $0 == e } }
    func toggleGroup(_ g: String) { if let i = saved.collapsed.firstIndex(of: g) { saved.collapsed.remove(at: i) } else { saved.collapsed.append(g) } }

    func sorted(_ list: [String]) -> [String] {
        let rank = Dictionary(uniqueKeysWithValues: saved.order.enumerated().map { ($1, $0) })
        return list.enumerated().sorted { a, b in
            let pa = isPinned(a.element), pb = isPinned(b.element)
            if pa != pb { return pa }
            let ra = rank[a.element] ?? Int.max, rb = rank[b.element] ?? Int.max
            if ra != rb { return ra < rb }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// Puts `moving` where `target` is.
    func move(_ moving: String, before target: String, within list: [String]) {
        guard moving != target else { return }
        var order = sorted(list)
        guard let from = order.firstIndex(of: moving) else { return }
        order.remove(at: from)
        let to = order.firstIndex(of: target) ?? order.count
        order.insert(moving, at: to)
        saved.order = order + saved.order.filter { !order.contains($0) }
    }
}

struct MixerGroupModel: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let tint: Color
    let endpoints: [String]
}

struct MixerView: View {
    @ObservedObject var engine: AudioEngine
    @ObservedObject var layout: MixerLayout

    private var masterUID: String? { engine.defaultOutputUID }

    private var groups: [MixerGroupModel] {
        let config = engine.config
        // Applications
        var apps = engine.apps.map(\.endpoint)
        for key in config.strips.keys where key.hasPrefix("app:") && !apps.contains(key) { apps.append(key) }
        let playing = Set(engine.apps.filter(\.isPlaying).map(\.endpoint))
        if layout.saved.hideInactive {
            apps = apps.filter { playing.contains($0) || layout.isPinned($0) || selectedIs($0) }
        }
        // Inputs
        let realInputs = engine.inputs.filter { !$0.isPrivate && $0.transport != .virtual && $0.transport != .aggregate }
        let virtualInputs = engine.inputs.filter { !$0.isPrivate && ($0.transport == .virtual || $0.transport == .aggregate) }
        let clips = config.clips.map { Endpoint.clip($0.id) }
        let buses = config.buses.map { Endpoint.bus($0.id) }
        let outputs = engine.outputs.filter { !$0.isPrivate && $0.uid != masterUID }.map { Endpoint.device($0.uid) }

        func prepare(_ list: [String]) -> [String] { layout.sorted(list.filter { !layout.saved.hidden.contains($0) }) }
        return [
            MixerGroupModel(id: "apps", title: "Applications", symbol: "app.fill", tint: MX.blue, endpoints: prepare(apps)),
            MixerGroupModel(id: "inputs", title: "Inputs", symbol: "mic.fill", tint: .gray, endpoints: prepare(realInputs.map { Endpoint.input($0.uid) })),
            MixerGroupModel(id: "virtual", title: "Virtual Sources", symbol: "cube.transparent", tint: MX.purple,
                            endpoints: prepare(virtualInputs.map { Endpoint.input($0.uid) } + clips)),
            MixerGroupModel(id: "buses", title: "Buses", symbol: "arrow.triangle.merge", tint: MX.purple, endpoints: prepare(buses)),
            MixerGroupModel(id: "outputs", title: "Outputs", symbol: "hifispeaker.fill", tint: .gray, endpoints: prepare(outputs))
        ].filter { !$0.endpoints.isEmpty }
    }

    private func selectedIs(_ e: String) -> Bool { layout.selected == e }

    var body: some View {
        VStack(spacing: 0) {
            statusBanners
            HStack(spacing: 0) {
                ScrollView(.horizontal) {
                    if groups.isEmpty {
                        EmptyState(symbol: "speaker.wave.2", title: "Nothing is playing",
                                   message: "Apps appear here when they make sound. Inputs and outputs are listed as soon as they're connected.")
                            .frame(width: 560, height: 360)
                    } else {
                        HStack(alignment: .top, spacing: 18) {
                            ForEach(groups) { group in groupView(group) }
                        }
                        .padding(.horizontal, 18).padding(.vertical, 14)
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                }
                .scrollIndicators(.automatic)

                Divider()
                masterView
                if let selected = layout.selected, engine.hasChannel(selected) {
                    Divider()
                    Inspector(engine: engine, layout: layout, endpoint: selected)
                        .frame(width: 280)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.18), value: layout.selected)
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private var statusBanners: some View {
        VStack(spacing: 6) {
            if let reason = engine.pausedReason { Banner(text: reason, symbol: "pause.circle.fill", tint: MX.warn) }
            ForEach(engine.problems.sorted(by: { $0.key < $1.key }), id: \.key) { _, message in
                Banner(text: message, symbol: "exclamationmark.triangle.fill", tint: MX.warn)
            }
        }
        .padding(.horizontal, engine.pausedReason == nil && engine.problems.isEmpty ? 0 : 14)
        .padding(.top, engine.pausedReason == nil && engine.problems.isEmpty ? 0 : 10)
    }

    private func groupView(_ group: MixerGroupModel) -> some View {
        let collapsed = layout.saved.collapsed.contains(group.id)
        return VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeOut(duration: 0.18)) { layout.toggleGroup(group.id) } } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(collapsed ? 0 : 90))
                    Text(group.title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6)
                    if collapsed { Text("\(group.endpoints.count)").font(.system(size: 10)).foregroundStyle(.tertiary) }
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(collapsed ? "Show \(group.title)" : "Collapse \(group.title)")

            if !collapsed {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(group.endpoints, id: \.self) { endpoint in
                        ChannelStrip(engine: engine, layout: layout, endpoint: endpoint, groupMembers: group.endpoints)
                    }
                }
                .frame(maxHeight: .infinity)
                .transition(.opacity)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var masterView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("MASTER").font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
            if let uid = masterUID, engine.device(uid: uid) != nil {
                ChannelStrip(engine: engine, layout: layout, endpoint: Endpoint.device(uid), groupMembers: [], isMaster: true)
            } else {
                Text("No output").font(MX.detailFont).foregroundStyle(.secondary).frame(width: 110, height: 200)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 14)
        .frame(maxHeight: .infinity, alignment: .top)
        .help("The Mac's default output. Its fader sets the volume of everything that plays there.")
    }
}

struct Banner: View {
    let text: String
    let symbol: String
    var tint: Color = MX.warn
    var body: some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 12))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .symbolRenderingMode(.multicolor)
    }
}

extension AudioEngine {
    /// Whether the endpoint is something that still exists to be inspected.
    func hasChannel(_ endpoint: String) -> Bool {
        if let uid = Endpoint.value(endpoint, prefix: "dev:") { return uid == "default" || device(uid: uid) != nil }
        if let uid = Endpoint.value(endpoint, prefix: "in:") { return device(uid: uid) != nil }
        if let id = Endpoint.value(endpoint, prefix: "bus:") { return config.buses.contains { $0.id == id } }
        if let id = Endpoint.value(endpoint, prefix: "clip:") { return config.clips.contains { $0.id == id } }
        return true
    }

    /// The connections that leave a channel.
    func routes(from endpoint: String) -> [Connection] { config.connections.filter { $0.from == endpoint } }

    /// A short phrase for where a channel's sound goes.
    func routeSummary(of endpoint: String) -> (text: String, explicit: Bool) {
        let all = routes(from: endpoint)
        let on = all.filter(\.enabled)
        if on.isEmpty {
            if endpoint.hasPrefix("in:") { return (all.isEmpty ? "Not routed" : "Routes off", false) }
            return (all.isEmpty ? "Default" : "Default · off", false)
        }
        let names = on.map { name(of: $0.to) }
        if names.count <= 2 { return (names.joined(separator: " + "), true) }
        return ("\(names[0]) + \(names.count - 1) more", true)
    }
}

// MARK: One channel

struct ChannelStrip: View {
    @ObservedObject var engine: AudioEngine
    @ObservedObject var layout: MixerLayout
    let endpoint: String
    let groupMembers: [String]
    var isMaster = false

    @State private var targeted = false
    @AppStorage("audioMixerDensity") private var density = "standard"
    private var compact: Bool { density == "compact" }

    private var s: ChannelSettings { engine.config.channel(endpoint) }
    private var isDevice: Bool { Endpoint.isDevice(endpoint) }
    private var selected: Bool { layout.selected == endpoint }
    private var width: CGFloat { isMaster ? 118 : (compact ? 80 : 96) }

    private var active: Bool {
        if let bundle = Endpoint.value(endpoint, prefix: "app:") { return engine.apps.first { $0.id == bundle }?.isPlaying ?? false }
        return true
    }

    private var gainText: String {
        if s.mute { return "Muted" }
        let db = s.volume <= 0.0001 ? -Float.infinity : Float(40 * log10(s.volume) + s.boostDB)
        return db.isInfinite ? "−∞ dB" : String(format: "%@%.1f dB", db > 0 ? "+" : "", db).replacingOccurrences(of: "-", with: "−")
    }

    var body: some View {
        VStack(spacing: 8) {
            header
            // Only the meter redraws with the sound, so the fader and the rest of the strip are left alone.
            HStack(alignment: .top, spacing: 4) {
                LiveLevels(engine: engine, endpoint: endpoint) { reading, resetClip in
                    MeterView(reading: reading, onResetClip: resetClip)
                        .overlay(alignment: .top) {
                            Text(reading.levels.peakDB > -90 ? formatDB(reading.levels.peakDB) : " ")
                                .font(.system(size: 8, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                                .fixedSize().frame(width: 12, height: 10).offset(y: -12)
                        }
                        .padding(.top, 12)
                }
                .frame(width: 12)
                FaderScale().frame(width: 20)
                Fader(value: Binding(get: { s.volume }, set: { engine.setVolume($0, for: endpoint) }), tint: s.mute ? .gray : MX.blue)
                    .opacity(s.mute ? 0.5 : 1)
            }
            .frame(minHeight: 120, maxHeight: .infinity)
            .padding(.bottom, 2)

            VStack(spacing: 1) {
                EditableNumber(value: Binding(get: { s.volume }, set: { engine.setVolume($0, for: endpoint) }), range: 0...1)
                if !compact { Text(gainText).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    .help("The gain this fader gives. The meter beside it shows the sound that is passing.") }
            }

            HStack(spacing: 4) {
                IconToggle(symbol: s.mute ? "speaker.slash.fill" : "speaker.wave.2.fill", isOn: s.mute, tint: MX.record,
                           help: s.mute ? "Unmute" : "Mute") { engine.setMute(!s.mute, for: endpoint) }
                if !isDevice && !compact {
                    LetterToggle(label: "S", isOn: s.solo, tint: MX.warn, help: s.solo ? "Stop soloing" : "Hear only this") { engine.setSolo(!s.solo, for: endpoint) }
                }
                IconToggle(symbol: "slider.horizontal.3", isOn: selected, tint: MX.blue,
                           help: s.effects.isEmpty ? "Show inspector" : "Show inspector. \(s.effects.count) effect\(s.effects.count == 1 ? "" : "s") on this channel", dot: !s.effects.isEmpty) {
                    layout.selected = selected ? nil : endpoint
                }
            }

            if compact && !isMaster { EmptyView() }
            else if !isDevice { RouteChip(engine: engine, endpoint: endpoint) }
            else if isMaster { Text("System Output").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).frame(height: 22) }
            else { Color.clear.frame(height: 22) }
        }
        .padding(.horizontal, 8).padding(.vertical, 10)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(selected ? MX.blue.opacity(0.10) : (isMaster ? MX.fillStrong : MX.fill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(selected ? MX.blue : (targeted ? MX.blue.opacity(0.6) : .clear), lineWidth: 1.5))
        .opacity(active || isDevice || selected ? 1 : 0.62)
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture { layout.selected = selected ? nil : endpoint }
        .contextMenu { menu }
        .draggable(endpoint) { ChannelIcon(engine: engine, endpoint: endpoint, size: 36) }
        .dropDestination(for: String.self) { items, _ in
            guard let moving = items.first, groupMembers.contains(moving) else { return false }
            layout.move(moving, before: endpoint, within: groupMembers)
            return true
        } isTargeted: { targeted = $0 && !groupMembers.isEmpty }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(engine.name(of: endpoint))
    }

    private var header: some View {
        VStack(spacing: 5) {
            ChannelIcon(engine: engine, endpoint: endpoint, size: 36)
                .overlay(alignment: .topTrailing) {
                    if layout.isPinned(endpoint) {
                        Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(.white).padding(3)
                            .background(MX.blue, in: Circle()).offset(x: 6, y: -4)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if Endpoint.value(endpoint, prefix: "app:") != nil, active {
                        Circle().fill(MX.signal).frame(width: 9, height: 9).overlay(Circle().stroke(.background, lineWidth: 1.5)).offset(x: 3, y: 3)
                    }
                }
            Text(engine.name(of: endpoint))
                .font(.system(size: 11, weight: .medium))
                .lineLimit(2).multilineTextAlignment(.center)
                .frame(height: 28, alignment: .top)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button("Show Inspector") { layout.selected = endpoint }
        if !isMaster {
            Button(layout.isPinned(endpoint) ? "Unpin" : "Pin to Front") { layout.togglePin(endpoint) }
            if !groupMembers.isEmpty, let index = groupMembers.firstIndex(of: endpoint) {
                if index > 0 { Button("Move Left") { layout.move(endpoint, before: groupMembers[index - 1], within: groupMembers) } }
                if index < groupMembers.count - 1 { Button("Move Right") { layout.move(groupMembers[index + 1], before: endpoint, within: groupMembers) } }
            }
            if Endpoint.value(endpoint, prefix: "app:") != nil || Endpoint.value(endpoint, prefix: "in:") != nil {
                Button("Hide") { layout.hide(endpoint) }
            }
        }
        Divider()
        Button("Reset Level and Mute") { engine.edit { $0.updateChannel(endpoint) { $0.setVolume(1); $0.mute = false; $0.solo = false; $0.boostDB = 0 } } }
        if let id = Endpoint.value(endpoint, prefix: "bus:") {
            Divider()
            Button("Delete Bus", role: .destructive) { engine.removeBus(id) }
        }
    }
}

/// Where a channel goes, as one line that opens a menu of every destination.
struct RouteChip: View {
    @ObservedObject var engine: AudioEngine
    let endpoint: String

    private func connection(to destination: String) -> Connection? { engine.config.connections.first { $0.from == endpoint && $0.to == destination } }

    var body: some View {
        let summary = engine.routeSummary(of: endpoint)
        Menu {
            let buses = engine.config.buses.map { Endpoint.bus($0.id) }
            let outputs = [Endpoint.defaultOutput] + engine.outputs.filter { !$0.isPrivate }.map { Endpoint.device($0.uid) }
            Section("Outputs") { ForEach(outputs, id: \.self) { item($0) } }
            if !buses.filter({ $0 != endpoint }).isEmpty {
                Section("Buses") { ForEach(buses.filter { $0 != endpoint }, id: \.self) { item($0) } }
            }
            Divider()
            Button("Use the System Output Only") { engine.edit { $0.connections.removeAll { $0.from == endpoint } } }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: summary.explicit ? "arrow.triangle.branch" : "arrow.right")
                Text(summary.text).lineLimit(1)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(summary.explicit ? MX.blue : .secondary)
            .padding(.horizontal, 7).frame(maxWidth: .infinity).frame(height: 22)
            .background((summary.explicit ? MX.blue : Color.primary).opacity(summary.explicit ? 0.14 : 0.06), in: Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("\(engine.name(of: endpoint)) plays on: \(summary.text)")
    }

    @ViewBuilder
    private func item(_ destination: String) -> some View {
        let existing = connection(to: destination)
        let problem = existing == nil ? engine.connectionProblem(from: endpoint, to: destination) : nil
        Button {
            engine.toggleRoute(from: endpoint, to: destination)
        } label: {
            if existing?.enabled == true { Label(engine.name(of: destination), systemImage: "checkmark") }
            else if existing != nil { Text("\(engine.name(of: destination)) (off)") }
            else { Text(engine.name(of: destination)) }
        }
        .disabled(problem != nil)
    }
}
