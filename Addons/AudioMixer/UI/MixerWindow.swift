//
//  MixerWindow.swift
//  Cutout
//
//  The window that manages everything. It reads the same engine as the island, so the two
//  always agree.
//

import AppKit
import SwiftUI

enum MixerPage: String, CaseIterable, Identifiable {
    case mixer = "Mixer", routing = "Routing", devices = "Devices", soundboard = "Soundboard", recordings = "Recordings"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .mixer: return "slider.vertical.3"
        case .routing: return "point.3.connected.trianglepath.dotted"
        case .devices: return "hifispeaker.2.fill"
        case .soundboard: return "square.grid.3x3.fill"
        case .recordings: return "record.circle"
        }
    }
    var color: Color {
        switch self {
        case .mixer: return .blue
        case .routing: return .indigo
        case .devices: return .gray
        case .soundboard: return .orange
        case .recordings: return .red
        }
    }
}

struct MixerRoot: View {
    @ObservedObject var engine: AudioEngine
    @StateObject private var layout = MixerLayout()
    @AppStorage("audioMixerPage") private var pageName = MixerPage.mixer.rawValue
    private var page: MixerPage { MixerPage(rawValue: pageName) ?? .mixer }
    @AppStorage("audioMixerDensity") private var density = "standard"
    @State private var showingShortcuts = false
    @State private var savingPreset = false
    @State private var presetName = ""
    @State private var renaming: AudioProfile?
    @AppStorage("audioSidebarAudioOpen") private var audioOpen = true
    @AppStorage("audioSidebarCreateOpen") private var createOpen = true
    @AppStorage("audioSidebarPresetsOpen") private var presetsOpen = true

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 250)
        } detail: {
            ZStack(alignment: .bottom) {
                Group {
                    switch page {
                    case .mixer: MixerView(engine: engine, layout: layout)
                    case .routing: RoutingView(engine: engine)
                    case .devices: DevicesView(engine: engine)
                    case .soundboard: SoundboardView(engine: engine)
                    case .recordings: RecordingsView(engine: engine)
                    }
                }
                .id(page)
                .transition(.opacity)
                if let notice = engine.notice {
                    Label(notice, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .medium)).padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule()).shadow(radius: 8).padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: notice) { try? await Task.sleep(for: .seconds(2.5)); withAnimation { engine.notice = nil } }
                }
            }
            .animation(.easeOut(duration: 0.15), value: page)
            .animation(.spring(duration: 0.3), value: engine.notice)
            .navigationTitle(page.rawValue)
            .toolbar { toolbar }
        }
        .frame(minWidth: 900, minHeight: 560)
        .sheet(isPresented: $showingShortcuts) { ShortcutsSheet(engine: engine) }
        .alert("Save Preset", isPresented: $savingPreset) {
            TextField("Name", text: $presetName)
            Button("Save") { if !presetName.trimmingCharacters(in: .whitespaces).isEmpty { engine.saveProfile(named: presetName) }; presetName = "" }
            Button("Cancel", role: .cancel) { presetName = "" }
        } message: { Text("Levels, routes, effects, buses and sounds are saved, and the Mac's default devices.") }
        .alert("Rename Preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $presetName)
            Button("Rename") { if let renaming { engine.renameProfile(renaming.id, to: presetName) }; renaming = nil; presetName = "" }
            Button("Cancel", role: .cancel) { renaming = nil; presetName = "" }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: Binding(get: { Optional(page) }, set: { if let new = $0 { pageName = new.rawValue } })) {
            Section("Audio", isExpanded: $audioOpen) {
                row(.mixer); row(.routing); row(.devices)
            }
            Section("Create", isExpanded: $createOpen) {
                row(.soundboard); row(.recordings)
            }
            Section(isExpanded: $presetsOpen) {
                ForEach(engine.profiles) { profile in presetRow(profile) }
                if engine.profiles.isEmpty {
                    Text("No presets yet").font(.system(size: 12)).foregroundStyle(.tertiary)
                }
            } header: {
                HStack {
                    Text("Presets")
                    Spacer()
                    Button { savingPreset = true } label: { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Save Preset… A preset remembers levels, routes, effects, buses and sounds.")
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { status }
    }

    private func row(_ item: MixerPage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.symbol).font(.system(size: 13)).frame(width: 20)
            Text(item.rawValue).font(MX.labelFont)
            Spacer()
            if item == .recordings && !engine.recordings.isEmpty { Circle().fill(MX.record).frame(width: 7, height: 7) }
        }.tag(item)
    }

    private func presetRow(_ profile: AudioProfile) -> some View {
        let missing = engine.missingDevices(in: profile)
        return Button { engine.applyProfile(profile.id) } label: {
            HStack(spacing: 8) {
                Image(systemName: engine.activeProfile == profile.id ? "bookmark.fill" : "bookmark").foregroundStyle(engine.activeProfile == profile.id ? MX.blue : .secondary).font(.system(size: 12)).frame(width: 20)
                Text(profile.name).font(MX.labelFont).lineLimit(1)
                    .fontWeight(engine.activeProfile == profile.id ? .semibold : .regular)
                Spacer()
                if !missing.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(MX.warn).font(.system(size: 11)).help("Not connected: \(missing.joined(separator: ", ")). Their sound plays on the Mac's output instead.") }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Apply") { engine.applyProfile(profile.id) }
            Button("Replace with Current Mix") { engine.updateProfile(profile.id) }
            Button("Rename…") { presetName = profile.name; renaming = profile }
            Divider()
            Button("Delete", role: .destructive) { engine.deleteProfile(profile.id) }
        }
    }

    private var status: some View {
        HStack(spacing: 6) {
            Circle().fill(statusColor).frame(width: 7, height: 7)
            Text(statusText).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var statusColor: Color {
        if engine.pausedReason != nil { return .gray }
        if engine.problems.keys.contains(where: { !$0.hasPrefix("note") }) { return MX.warn }
        return engine.active.isEmpty && engine.monitor == nil ? Color.secondary : MX.signal
    }

    private var statusText: String {
        if let reason = engine.pausedReason { return reason.hasPrefix("A screen") ? "Paused for a recorder" : "Off" }
        if engine.problems.keys.contains(where: { !$0.hasPrefix("note") }) { return "Needs attention" }
        let count = engine.active.count
        return count == 0 ? "Listening, nothing changed" : "Mixing \(count) output\(count == 1 ? "" : "s")"
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if let first = engine.recordings.first {
                Button { engine.stopAllRecordings() } label: {
                    HStack(spacing: 6) {
                        Circle().fill(MX.record).frame(width: 8, height: 8)
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(Duration.seconds(Date().timeIntervalSince(first.started)).formatted(.time(pattern: .minuteSecond))).monospacedDigit()
                        }
                        Image(systemName: "stop.fill")
                    }
                }.help("Stop recording").tint(MX.record)
            }
            if page == .mixer {
                Menu {
                    Picker("Density", selection: $density) { Text("Standard").tag("standard"); Text("Compact").tag("compact") }.pickerStyle(.inline)
                } label: { Label("Density", systemImage: "rectangle.compress.vertical") }
                    .help("Channel size")
                Toggle(isOn: Binding(get: { layout.saved.hideInactive }, set: { layout.saved.hideInactive = $0 })) { Label("Hide Quiet Apps", systemImage: "eye.slash") }
                    .help("Show only the apps that are playing")
                if !layout.saved.hidden.isEmpty {
                    Menu { ForEach(layout.saved.hidden, id: \.self) { e in Button(engine.name(of: e)) { layout.show(e) } } } label: { Label("Hidden", systemImage: "eye") }
                        .help("Hidden channels")
                }
            }
            Button { engine.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .keyboardShortcut("z", modifiers: .command).disabled(!engine.canUndo).help("Undo the last mixer change")
            Button { engine.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!engine.canRedo).help("Redo")
            Button { showingShortcuts = true } label: { Label("Shortcuts", systemImage: "keyboard") }.help("Keyboard shortcuts")
        }
    }
}

@MainActor
final class MixerWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let engine: AudioEngine
    init(engine: AudioEngine) { self.engine = engine }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: MixerRoot(engine: engine))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Audio Mixer"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.setContentSize(NSSize(width: 1120, height: 700))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("AudioMixerWindow")
            if !window.setFrameUsingName("AudioMixerWindow") { window.center() }
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close(); window = nil }
}
