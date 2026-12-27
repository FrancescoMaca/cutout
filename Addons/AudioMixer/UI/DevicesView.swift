//
//  DevicesView.swift
//  Cutout
//
//  Every device the Mac has, which ones are the defaults, and the ones the person makes.
//

import SwiftUI

struct DevicesView: View {
    @ObservedObject var engine: AudioEngine
    @State private var newName = ""
    @State private var members: Set<String> = []
    @State private var stacked = true
    @State private var volumes: [String: Float] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("Outputs", engine.outputs.filter { !$0.isPrivate }, output: true)
                section("Inputs", engine.inputs.filter { !$0.isPrivate }, output: false)
                creator
            }.padding()
        }
    }

    private func section(_ title: String, _ list: [AudioDeviceInfo], output: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            ForEach(list) { device in
                let isDefault = (output ? engine.defaultOutputUID : engine.defaultInputUID) == device.uid
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(device.name).font(.subheadline.weight(.semibold))
                            if isDefault { Text("Default").font(.caption2.weight(.bold)).padding(.horizontal, 5).background(Capsule().fill(.green.opacity(0.4))) }
                        }
                        Text("\(device.transport.label) · \(output ? device.outputChannels : device.inputChannels) ch · \(Int(device.sampleRate)) Hz · buffer \(device.bufferFrames) · latency \(device.latencyFrames) frames")
                            .font(.caption).foregroundStyle(.secondary)
                        if output && !device.hasHardwareVolume { Text("No volume control of its own. Turn on software volume in the mixer.").font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if output && device.hasHardwareVolume {
                        Slider(value: Binding(
                            get: { Double(volumes[device.uid] ?? AudioDevices.hardwareVolume(device.id) ?? 1) },
                            set: { v in volumes[device.uid] = Float(v); _ = AudioDevices.setHardwareVolume(device.id, Float(v)) }), in: 0...1)
                            .frame(width: 130)
                    }
                    if !isDefault {
                        Button("Make Default") { if output { engine.setDefaultOutput(device.uid) } else { engine.setDefaultInput(device.uid) }; engine.refreshDevices() }.controlSize(.small)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.05)))
            }
        }
    }

    private var creator: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Combined Devices").font(.headline)
            Text("A multi-output plays everything to all of its devices at once. An aggregate merges the channels of several devices into one.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(engine.aggregates) { spec in
                HStack {
                    Text("\(spec.name) (\(spec.stacked ? "multi-output" : "aggregate")): \(spec.members.compactMap { engine.device(uid: $0)?.name ?? "missing" }.joined(separator: ", "))").font(.caption)
                    Spacer()
                    Button("Delete", role: .destructive) { engine.removeAggregate(spec.id) }.controlSize(.small)
                }
            }
            HStack {
                TextField("Name", text: $newName).frame(width: 160).textFieldStyle(.roundedBorder)
                Picker("", selection: $stacked) { Text("Multi-output").tag(true); Text("Aggregate").tag(false) }.pickerStyle(.segmented).frame(width: 200)
            }
            ForEach(engine.devices.filter { !$0.isPrivate }) { device in
                Toggle("\(device.name)  (\(device.isOutput ? "out" : "")\(device.isOutput && device.isInput ? "/" : "")\(device.isInput ? "in" : ""))",
                       isOn: Binding(get: { members.contains(device.uid) }, set: { on in if on { members.insert(device.uid) } else { members.remove(device.uid) } }))
                    .toggleStyle(.checkbox)
            }
            Button("Create") {
                let ordered = engine.devices.map(\.uid).filter { members.contains($0) }
                if engine.createAggregate(name: newName.isEmpty ? "Combined Device" : newName, members: ordered, stacked: stacked) {
                    newName = ""; members = []
                }
            }.disabled(members.count < 2)
            if let problem = engine.problems["note.aggregate"] { Text(problem).font(.caption).foregroundStyle(.orange) }
        }
    }
}

extension AudioDeviceInfo.Transport {
    var label: String { String(describing: self).capitalized }
}
