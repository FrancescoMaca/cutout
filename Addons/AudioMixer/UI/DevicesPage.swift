//
//  Devices.swift
//  Cutout
//
//  Every device the Mac has: outputs, inputs, virtual devices and combined ones, each with its
//  own icon, a default switch that never changes the row's layout, and the technical details
//  one click away.
//

import AppKit
import SwiftUI

struct DevicesView: View {
    @ObservedObject var engine: AudioEngine
    @State private var creating = false
    @State private var expanded: Set<String> = []

    private var visible: [AudioDeviceInfo] { engine.devices.filter { !$0.isPrivate } }
    private func plain(_ d: AudioDeviceInfo) -> Bool { d.transport != .virtual && d.transport != .aggregate }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                group("Outputs", "hifispeaker.fill", visible.filter { $0.isOutput && plain($0) })
                group("Inputs", "mic.fill", visible.filter { $0.isInput && plain($0) })
                group("Virtual Devices", "cube.transparent", visible.filter { $0.transport == .virtual }, tint: MX.purple,
                      empty: "No virtual devices are installed. Apps like BlackHole add them, and they show up here.")
                combined
                if let problem = engine.problems["note.aggregate"] { Banner(text: problem, symbol: "exclamationmark.triangle.fill") }
            }
            .padding(22)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $creating) { CombinedDeviceSheet(engine: engine) }
    }

    private func group(_ title: String, _ symbol: String, _ list: [AudioDeviceInfo], tint: Color = .secondary, empty: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(MX.sectionFont).foregroundStyle(tint == .secondary ? .primary : tint)
            if list.isEmpty {
                Text(empty ?? "None connected.").font(MX.detailFont).foregroundStyle(.secondary).padding(.vertical, 4)
            } else {
                VStack(spacing: 1) {
                    ForEach(list) { device in
                        DeviceRow(engine: engine, device: device, expanded: Binding(get: { expanded.contains(device.uid + title) }, set: { on in
                            if on { expanded.insert(device.uid + title) } else { expanded.remove(device.uid + title) } }),
                                  role: title == "Inputs" ? .input : (title == "Outputs" ? .output : .both))
                    }
                }
                .mixerGroup()
            }
        }
    }

    private var combined: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Combined Devices", systemImage: "square.stack.3d.up.fill").font(MX.sectionFont)
                Spacer()
                Button { creating = true } label: { Label("New Combined Device", systemImage: "plus") }
            }
            let list = visible.filter { $0.transport == .aggregate }
            if list.isEmpty {
                Text("A combined device plays to several outputs at once, or joins several devices into one.").font(MX.detailFont).foregroundStyle(.secondary).padding(.vertical, 4)
            } else {
                VStack(spacing: 1) {
                    ForEach(list) { device in
                        DeviceRow(engine: engine, device: device, expanded: Binding(get: { expanded.contains(device.uid + "c") }, set: { on in
                            if on { expanded.insert(device.uid + "c") } else { expanded.remove(device.uid + "c") } }), role: .both)
                    }
                }
                .mixerGroup()
            }
        }
    }
}

enum DeviceRole { case output, input, both }

/// "Default" and "Set Default" are the same control in two states, so nothing moves.
struct DefaultControl: View {
    let label: String
    let isDefault: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isDefault { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                Text(isDefault ? label : "Set \(label)").font(.system(size: 11, weight: .medium))
            }
            .frame(width: 118, height: 24)
            .foregroundStyle(isDefault ? Color.white : MX.blue)
            .background(isDefault ? MX.blue : MX.blue.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDefault)
        .animation(.easeOut(duration: 0.12), value: isDefault)
        .help(isDefault ? "This is the Mac's current \(label.lowercased())" : "Make this the Mac's \(label.lowercased())")
    }
}

struct DeviceRow: View {
    @ObservedObject var engine: AudioEngine
    let device: AudioDeviceInfo
    @Binding var expanded: Bool
    let role: DeviceRole

    @State private var hardwareVolume: Float = 1
    @State private var metering = false
    @State private var renaming = false
    @State private var alias = ""

    private var showsOutput: Bool { device.isOutput && role != .input }
    private var showsInput: Bool { device.isInput && role != .output }
    private var uses: Int {
        engine.config.connections.filter { $0.enabled && $0.to == Endpoint.device(device.uid) }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                DeviceIcon(device: device, output: showsOutput, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(engine.displayName(device)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        if engine.aliases[device.uid] != nil { Image(systemName: "pencil.line").font(.system(size: 9)).foregroundStyle(.tertiary).help("Shown with a name you chose. The device is called \(device.name).") }
                        if uses > 0 { StatusPill(text: "In use", color: MX.signal) }
                    }
                    Text(subtitle).font(MX.detailFont).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                controls
                VStack(spacing: 5) {
                    if showsOutput { DefaultControl(label: "Output", isDefault: engine.defaultOutputUID == device.uid) { engine.setDefaultOutput(device.uid); engine.refreshDevices() } }
                    if showsInput { DefaultControl(label: "Input", isDefault: engine.defaultInputUID == device.uid) { engine.setDefaultInput(device.uid); engine.refreshDevices() } }
                }
                Button { withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() } } label: {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 18, height: 28)
                }.buttonStyle(.plain).help("Details")
            }
            .padding(.horizontal, 12).padding(.vertical, 10)

            if expanded { details.transition(.opacity) }
        }
        .contextMenu {
            Button("Rename…") { alias = engine.aliases[device.uid] ?? ""; renaming = true }
            if engine.aliases[device.uid] != nil { Button("Use the Device's Own Name") { engine.setAlias(nil, for: device.uid) } }
        }
        .alert("Rename \(device.name)", isPresented: $renaming) {
            TextField("Name", text: $alias)
            Button("Save") { engine.setAlias(alias, for: device.uid) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Only Cutout shows this name.") }
        .task { if let id = AudioDevices.device(uid: device.uid) { hardwareVolume = AudioDevices.hardwareVolume(id) ?? 1 } }
        .onDisappear { if metering { engine.releaseMonitor(Endpoint.input(device.uid)); metering = false } }
    }

    private var subtitle: String {
        var parts = [device.transport.rawValue]
        if showsOutput && showsInput { parts.append("\(device.inputChannels) in, \(device.outputChannels) out") }
        else { let n = showsOutput ? device.outputChannels : device.inputChannels; parts.append("\(n) channel\(n == 1 ? "" : "s")") }
        parts.append(String(format: "%.1f kHz", device.sampleRate / 1000))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 10) {
            if showsInput && role != .output && !showsOutput {
                if metering {
                    LiveLevels(engine: engine, endpoint: Endpoint.input(device.uid)) { reading, _ in
                        MeterView(reading: reading, vertical: false, thickness: 5, showClip: false).frame(width: 90)
                    }
                }
                Button {
                    if metering { engine.releaseMonitor(Endpoint.input(device.uid)) } else { engine.requestMonitor(Endpoint.input(device.uid)) }
                    metering.toggle()
                } label: { Image(systemName: metering ? "waveform.circle.fill" : "waveform.circle").font(.system(size: 17)).foregroundStyle(metering ? MX.signal : .secondary) }
                    .buttonStyle(.plain).help(metering ? "Stop listening to this input" : "Show this input's level. macOS asks for microphone access the first time.")
            }
            if showsOutput {
                if device.hasHardwareVolume {
                    Slider(value: Binding(get: { Double(hardwareVolume) }, set: { v in hardwareVolume = Float(v); if let id = AudioDevices.device(uid: device.uid) { _ = AudioDevices.setHardwareVolume(id, Float(v)) } }), in: 0...1)
                        .controlSize(.small).frame(width: 120)
                } else {
                    let software = engine.config.device(device.uid).softwareVolume
                    if software {
                        Slider(value: Binding(get: { engine.config.device(device.uid).channel.volume }, set: { engine.setVolume($0, for: Endpoint.device(device.uid)) }), in: 0...1)
                            .controlSize(.small).frame(width: 120)
                    }
                    Toggle("Software volume", isOn: Binding(get: { software }, set: { v in
                        engine.edit { var d = $0.devices[device.uid] ?? DeviceSettings(); d.softwareVolume = v; $0.devices[device.uid] = d == DeviceSettings() ? nil : d } }))
                        .toggleStyle(.switch).controlSize(.mini).font(MX.detailFont)
                        .help("This output has no volume control of its own. Cutout plays the Mac's sound through itself to give it one.")
                }
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                detail("Name", device.name)
                if !device.manufacturer.isEmpty { detail("Maker", device.manufacturer) }
                detail("Connection", device.transport.rawValue)
                detail("Channels", "\(device.inputChannels) in, \(device.outputChannels) out")
                detail("Buffer", "\(device.bufferFrames) frames")
                detail("Latency", String(format: "%d frames (%.1f ms)", device.latencyFrames, Double(device.latencyFrames) / max(device.sampleRate, 1) * 1000))
                detail("Identifier", device.uid)
                GridRow {
                    Text("Sample rate").foregroundStyle(.secondary)
                    rates
                }
            }
            .font(MX.detailFont)
            if let spec = engine.aggregates.first(where: { $0.id == device.uid }) {
                Text("Made by Cutout: \(spec.stacked ? "multi-output" : "aggregate") of \(spec.members.map { engine.device(uid: $0).map(engine.displayName) ?? "a missing device" }.joined(separator: ", ")). The clock comes from \(engine.device(uid: spec.main).map(engine.displayName) ?? "its first device").")
                    .font(MX.detailFont).foregroundStyle(.secondary)
                Button("Delete This Device", role: .destructive) { engine.removeAggregate(spec.id) }.controlSize(.small)
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 12).padding(.leading, 48)
    }

    private func detail(_ key: String, _ value: String) -> some View {
        GridRow { Text(key).foregroundStyle(.secondary); Text(value).textSelection(.enabled) }
    }

    @ViewBuilder
    private var rates: some View {
        if let id = AudioDevices.device(uid: device.uid) {
            let list = AudioDevices.supportedSampleRates(id)
            if list.count > 1 {
                Picker("", selection: Binding(get: { device.sampleRate }, set: { v in AudioDevices.setSampleRate(id, v); engine.refreshDevices() })) {
                    ForEach(list, id: \.self) { Text(String(format: "%g kHz", $0 / 1000)).tag($0) }
                }.labelsHidden().controlSize(.small).fixedSize()
            } else { Text(String(format: "%g kHz", device.sampleRate / 1000)) }
        }
    }
}

// MARK: Creating one

struct CombinedDeviceSheet: View {
    @ObservedObject var engine: AudioEngine
    @Environment(\.dismiss) private var dismiss
    @State private var stacked = true
    @State private var name = ""
    @State private var picked: [String] = []
    @State private var main: String?
    @State private var drift = true

    private var candidates: [AudioDeviceInfo] {
        engine.devices.filter { !$0.isPrivate && $0.transport != .aggregate && (stacked ? $0.isOutput : true) }
    }
    private var clock: String? { main.flatMap { picked.contains($0) ? $0 : nil } ?? picked.first }
    private var members: [AudioDeviceInfo] { picked.compactMap { engine.device(uid: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New Combined Device").font(.system(size: 17, weight: .semibold))

            HStack(spacing: 12) {
                kindCard(true, "square.on.square", "Multi-Output", "Plays the same sound on several outputs at once, like speakers and headphones together.")
                kindCard(false, "square.stack.3d.up", "Aggregate", "Joins several devices into one with all of their channels, to use many inputs and outputs together.")
            }

            TextField(stacked ? "Name, like Speakers + Headphones" : "Name, like Studio", text: $name).textFieldStyle(.roundedBorder)

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("DEVICES").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(candidates) { device in
                                Button { toggle(device.uid) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: picked.contains(device.uid) ? "checkmark.circle.fill" : "circle").foregroundStyle(picked.contains(device.uid) ? MX.blue : .secondary)
                                        DeviceIcon(device: device, output: device.isOutput, size: 24)
                                        Text(engine.displayName(device)).lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(6).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(height: 190).mixerGroup()
                }
                preview
            }

            DisclosureGroup("Advanced") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Clock", selection: Binding(get: { clock ?? "" }, set: { main = $0 })) {
                        ForEach(members) { Text(engine.displayName($0)).tag($0.uid) }
                    }
                    .disabled(picked.count < 2)
                    Toggle("Correct drift on the other devices", isOn: $drift).toggleStyle(.switch).controlSize(.small)
                    Text("Devices keep their own clocks, and clocks drift apart. One device sets the pace and the others are nudged to follow, which keeps long recordings in sync.")
                        .font(MX.detailFont).foregroundStyle(.secondary)
                }.padding(.top, 6)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") {
                    let order = picked.filter { $0 == clock } + picked.filter { $0 != clock }
                    if engine.createAggregate(name: name.isEmpty ? (stacked ? "Multi-Output" : "Aggregate") : name, members: order, main: clock, stacked: stacked, drift: drift) { dismiss() }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(picked.count < 2)
            }
        }
        .padding(22).frame(width: 640)
        .onChange(of: stacked) { picked = picked.filter { uid in candidates.contains { $0.uid == uid } } }
    }

    private func toggle(_ uid: String) { if let i = picked.firstIndex(of: uid) { picked.remove(at: i) } else { picked.append(uid) } }

    private func kindCard(_ isStacked: Bool, _ symbol: String, _ title: String, _ detail: String) -> some View {
        Button { stacked = isStacked } label: {
            HStack(alignment: .top, spacing: 10) {
                IconBadge(symbol: symbol, color: stacked == isStacked ? MX.blue : .gray, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(MX.sectionFont)
                    Text(detail).font(MX.detailFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(stacked == isStacked ? MX.blue.opacity(0.10) : MX.fill, in: RoundedRectangle(cornerRadius: MX.radius))
            .overlay(RoundedRectangle(cornerRadius: MX.radius).stroke(stacked == isStacked ? MX.blue : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("RESULT").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                if members.isEmpty {
                    Text("Choose at least two devices.").font(MX.detailFont).foregroundStyle(.secondary)
                } else {
                    HStack { Image(systemName: stacked ? "square.on.square" : "square.stack.3d.up").foregroundStyle(MX.blue); Text(name.isEmpty ? (stacked ? "Multi-Output" : "Aggregate") : name).font(MX.sectionFont) }
                    ForEach(members) { device in
                        HStack(spacing: 6) {
                            DeviceIcon(device: device, output: device.isOutput, size: 18)
                            Text(engine.displayName(device)).font(MX.detailFont).lineLimit(1)
                            Spacer()
                            if device.uid == clock { StatusPill(text: "Clock", color: MX.blue) } else if drift { StatusPill(text: "Drift fix") }
                        }
                    }
                    Divider()
                    Text(stacked ? "Everything played to it plays on all \(members.count) devices." :
                            "\(members.map(\.inputChannels).reduce(0, +)) input and \(members.map(\.outputChannels).reduce(0, +)) output channels in one device.")
                        .font(MX.detailFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").font(MX.detailFont).foregroundStyle(MX.warn).symbolRenderingMode(.multicolor) }
                }
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading).mixerGroup()
        }
        .frame(width: 270)
    }

    private var warnings: [String] {
        var list: [String] = []
        if Set(members.map { Int($0.sampleRate) }).count > 1 { list.append("The devices run at different rates. The clock device sets the rate for all.") }
        if members.contains(where: { $0.transport == .bluetooth }) && members.count > 1 { list.append("Bluetooth adds delay, so it will lag behind the others.") }
        return list
    }
}
