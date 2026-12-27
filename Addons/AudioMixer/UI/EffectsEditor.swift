//
//  EffectsEditor.swift
//  Cutout
//
//  The chain of effects on one channel: add, reorder, bypass, and every number of every effect.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct EffectsEditor: View {
    @ObservedObject var engine: AudioEngine
    let endpoint: String
    @Environment(\.dismiss) private var dismiss

    private var effects: [EffectSpec] { engine.config.channel(endpoint).effects }

    private func edit(_ change: @escaping (inout [EffectSpec]) -> Void) {
        engine.edit { $0.updateChannel(endpoint) { change(&$0.effects) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Effects on \(engine.name(of: endpoint))").font(.headline)
                Spacer()
                Menu("Add Effect") {
                    ForEach(EffectCategory.allCases.filter { $0 != .plugin }, id: \.self) { category in
                        Menu(category.rawValue) {
                            ForEach(EffectKind.allCases.filter { $0.category == category }) { kind in
                                Button(kind.title) { edit { $0.append(EffectSpec(kind: kind)) } }
                            }
                        }
                    }
                    Divider()
                    Button("Import AutoEq Profile…") { importAutoEq() }
                }
                .fixedSize()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
            Divider()
            if effects.isEmpty {
                Text("No effects. They run in the order listed here.").foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(Array(effects.enumerated()), id: \.element.id) { index, spec in
                            card(index: index, spec: spec)
                        }
                    }.padding()
                }
            }
        }
        .frame(width: 560, height: 560)
    }

    private func card(index: Int, spec: EffectSpec) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("", isOn: Binding(get: { !spec.bypass }, set: { v in edit { $0[index].bypass = !v } })).labelsHidden()
                VStack(alignment: .leading) {
                    Text(spec.kind.title).font(.subheadline.weight(.semibold))
                    Text(spec.kind.summary).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { edit { if index > 0 { $0.swapAt(index, index - 1) } } } label: { Image(systemName: "arrow.up") }.disabled(index == 0)
                Button { edit { if index < $0.count - 1 { $0.swapAt(index, index + 1) } } } label: { Image(systemName: "arrow.down") }.disabled(index == effects.count - 1)
                Button { edit { $0.remove(at: index) } } label: { Image(systemName: "trash") }
            }.buttonStyle(.borderless)

            if spec.kind == .convolution {
                HStack {
                    Text(spec.text["path"].map { URL(fileURLWithPath: $0).lastPathComponent } ?? "No impulse response chosen").font(.caption)
                    Spacer()
                    Button("Choose WAV…") { chooseImpulse(index) }.controlSize(.small)
                }
            }
            if spec.kind == .ducker {
                Picker("Turn down while this plays", selection: Binding(get: { spec.text["sidechain"] ?? "" }, set: { v in edit { $0[index].text["sidechain"] = v.isEmpty ? nil : v } })) {
                    Text("Nothing").tag("")
                    ForEach(engine.apps.map(\.endpoint) + engine.inputs.map { Endpoint.input($0.uid) }, id: \.self) { Text(engine.name(of: $0)).tag($0) }
                }.controlSize(.small)
            }

            ForEach(spec.kind.params, id: \.key) { def in
                param(index: index, spec: spec, def: def)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.06)))
        .opacity(spec.bypass ? 0.55 : 1)
    }

    @ViewBuilder
    private func param(index: Int, spec: EffectSpec, def: ParamDef) -> some View {
        let value = spec.value(def.key)
        if !def.options.isEmpty {
            Picker(def.title, selection: Binding(get: { Int(value) }, set: { v in edit { $0[index].set(def.key, Float(v)) } })) {
                ForEach(Array(def.options.enumerated()), id: \.offset) { Text($1).tag($0) }
            }.controlSize(.small)
        } else {
            HStack {
                Text(def.title).font(.caption).frame(width: 140, alignment: .leading)
                Slider(value: Binding(
                    get: { def.logarithmic ? Double(log(max(value, def.min) / def.min) / log(def.max / def.min)) : Double(value) },
                    set: { v in
                        let real = def.logarithmic ? def.min * Float(pow(Double(def.max / def.min), v)) : Float(v)
                        edit { $0[index].set(def.key, def.step > 0 ? (real / def.step).rounded() * def.step : real) }
                    }),
                    in: def.logarithmic ? 0...1 : Double(def.min)...Double(def.max))
                Text(String(format: abs(value) >= 100 ? "%.0f" : "%.1f", value) + (def.unit.isEmpty ? "" : " " + def.unit))
                    .font(.caption.monospacedDigit()).frame(width: 74, alignment: .trailing)
            }.controlSize(.small)
        }
    }

    private func chooseImpulse(_ index: Int) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.message = "Choose an impulse response (a WAV file)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        edit { $0[index].text["path"] = url.path }
    }

    private func importAutoEq() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .text]
        panel.message = "Choose an AutoEq ParametricEQ text file."
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8),
              let spec = AutoEqImport.parse(text) else { return }
        edit { $0.append(spec) }
    }
}
