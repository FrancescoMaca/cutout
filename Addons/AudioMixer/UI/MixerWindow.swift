//
//  MixerWindow.swift
//  Cutout
//
//  The window that manages everything. One window, whichever display it is on; it reads the same
//  engine as the island, so the two always agree.
//

import AppKit
import SwiftUI

enum MixerPage: String, CaseIterable, Identifiable {
    case mixer = "Mixer", routing = "Routing", devices = "Devices", recordings = "Recordings", soundboard = "Soundboard"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .mixer: return "slider.vertical.3"
        case .routing: return "point.3.connected.trianglepath.dotted"
        case .devices: return "hifispeaker.2"
        case .recordings: return "record.circle"
        case .soundboard: return "square.grid.3x3"
        }
    }
}

struct MixerRoot: View {
    @ObservedObject var engine: AudioEngine
    @State private var page = MixerPage.mixer

    var body: some View {
        NavigationSplitView {
            List(MixerPage.allCases, selection: Binding(get: { Optional(page) }, set: { page = $0 ?? .mixer })) { item in
                Label(item.rawValue, systemImage: item.symbol).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 200)
        } detail: {
            switch page {
            case .mixer: MixerView(engine: engine)
            case .routing: RoutingView(engine: engine)
            case .devices: DevicesView(engine: engine)
            case .recordings: RecordingsView(engine: engine)
            case .soundboard: SoundboardView(engine: engine)
            }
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
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 980, height: 620))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close(); window = nil }
}
