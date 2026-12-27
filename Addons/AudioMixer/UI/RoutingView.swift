//
//  RoutingView.swift
//  Cutout
//
//  The routing matrix: what is sent where, with a gain, delay and channel map for each cable.
//

import SwiftUI

struct RoutingView: View {
    @ObservedObject var engine: AudioEngine
    @State private var selected: UUID?
    @State private var newBusName = ""

    private var sources: [String] {
        var list = Set(engine.apps.map(\.endpoint))
        list.formUnion(engine.config.strips.keys.filter { $0.hasPrefix("app:") })
        list.formUnion(engine.config.connections.map(\.from).filter { $0.hasPrefix("app:") || $0.hasPrefix("in:") || $0.hasPrefix("clip:") })
        var result = list.sorted { engine.name(of: $0).lowercased() < engine.name(of: $1).lowercased() }
        result += engine.inputs.filter { !$0.isPrivate }.map { Endpoint.input($0.uid) }.filter { !result.contains($0) }
        result += engine.config.clips.map { Endpoint.clip($0.id) }
        result += engine.config.buses.map { Endpoint.bus($0.id) }
        return result
    }

    private var destinations: [String] {
        engine.config.buses.map { Endpoint.bus($0.id) } + engine.outputs.filter { !$0.isPrivate }.map { Endpoint.device($0.uid) }
    }

    private func connection(_ from: String, _ to: String) -> Connection? { engine.config.connections.first { $0.from == from && $0.to == to } }

    private func toggle(_ from: String, _ to: String) {
        engine.edit { config in
            if let index = config.connections.firstIndex(where: { $0.from == from && $0.to == to }) {
                config.connections.remove(at: index)
            } else {
                config.connections.append(Connection(from: from, to: to))
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Each dot sends the sound on its row to the column. A source with no dot plays on the Mac's output.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                TextField("New bus", text: $newBusName).frame(width: 120).textFieldStyle(.roundedBorder)
                Button("Add Bus") {
                    let name = newBusName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    engine.edit { $0.buses.append(Bus(id: UUID().uuidString, name: name)) }
                    newBusName = ""
                }
            }.padding()
            Divider()
            ScrollView([.horizontal, .vertical]) {
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow {
                        Text("")
                        ForEach(destinations, id: \.self) { to in
                            Text(engine.name(of: to)).font(.caption.weight(.semibold)).lineLimit(2).frame(width: 84)
                        }
                    }
                    ForEach(sources, id: \.self) { from in
                        GridRow {
                            Text(engine.name(of: from)).font(.caption).frame(width: 150, alignment: .trailing).lineLimit(1)
                            ForEach(destinations, id: \.self) { to in
                                cell(from, to)
                            }
                        }
                    }
                }.padding()
            }
            if let id = selected, let index = engine.config.connections.firstIndex(where: { $0.id == id }) {
                Divider()
                cableEditor(index: index)
            }
        }
    }

    @ViewBuilder
    private func cell(_ from: String, _ to: String) -> some View {
        if from == to {
            Color.clear.frame(width: 84, height: 26)
        } else {
            let c = connection(from, to)
            Button {
                toggle(from, to)
                selected = connection(from, to)?.id
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.06))
                    if let c {
                        Circle().fill(c.mute ? Color.gray : Color.accentColor).frame(width: 14, height: 14)
                            .overlay(Circle().stroke(selected == c.id ? .white : .clear, lineWidth: 2))
                    }
                }.frame(width: 84, height: 26)
            }
            .buttonStyle(.plain)
            .contextMenu { if let c { Button("Edit Cable") { selected = c.id } } }
        }
    }

    private func cableEditor(index: Int) -> some View {
        let c = engine.config.connections[index]
        func edit(_ change: @escaping (inout Connection) -> Void) { engine.edit { change(&$0.connections[index]) } }
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(engine.name(of: c.from)) → \(engine.name(of: c.to))").font(.headline)
            HStack {
                Text("Gain").frame(width: 70, alignment: .leading)
                Slider(value: Binding(get: { c.gainDB }, set: { v in edit { $0.gainDB = v } }), in: -30...12)
                Text(String(format: "%+.1f dB", c.gainDB)).font(.caption.monospacedDigit()).frame(width: 70)
            }
            HStack {
                Text("Delay").frame(width: 70, alignment: .leading)
                Slider(value: Binding(get: { c.delayMs }, set: { v in edit { $0.delayMs = v.rounded() } }), in: 0...500)
                Text("\(Int(c.delayMs)) ms").font(.caption.monospacedDigit()).frame(width: 70)
            }
            HStack {
                Picker("Channels", selection: Binding(get: { c.map }, set: { v in edit { $0.map = v } })) {
                    ForEach(ChannelMap.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 240)
                Toggle("Mute cable", isOn: Binding(get: { c.mute }, set: { v in edit { $0.mute = v } }))
                Spacer()
                Button("Remove", role: .destructive) { engine.edit { $0.connections.remove(at: index) }; selected = nil }
            }
        }
        .controlSize(.small)
        .padding()
    }
}
