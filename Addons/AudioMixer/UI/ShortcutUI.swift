//
//  ShortcutUI.swift
//  Cutout
//
//  Recording a shortcut, and the sheet that lists every one the mixer has.
//

import AppKit
import SwiftUI

/// A button that listens for the next key combination.
struct ShortcutRecorder: View {
    let shortcut: Shortcut?
    let onChange: (Shortcut?) -> Void
    @State private var listening = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                listening ? stop() : start()
            } label: {
                Text(listening ? "Press keys…" : (shortcut?.display ?? "Not Assigned"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .frame(minWidth: 110)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(listening ? MX.blue.opacity(0.2) : MX.fillStrong, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(listening ? MX.blue : .clear, lineWidth: 1.5))
            }
            .buttonStyle(.plain).help(listening ? "Press the keys you want, or Escape to cancel" : "Click, then press the keys")
            if shortcut != nil && !listening {
                Button { onChange(nil) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain).help("Clear the shortcut")
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        listening = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }                                   // Escape
            let candidate = Shortcut(event: event)
            let isFunctionKey = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].contains(Int(event.keyCode))
            guard candidate.modifiers != 0 || isFunctionKey else { return nil }          // a bare letter would take over typing
            onChange(candidate)
            stop()
            return nil
        }
    }

    private func stop() {
        listening = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

struct ShortcutsSheet: View {
    @ObservedObject var engine: AudioEngine
    @Environment(\.dismiss) private var dismiss
    @State private var refresh = 0
    private let groups: [(String, [AudioAction])] = [
        ("Mixer", [.muteAll, .undo, .redo]), ("Soundboard", [.stopClips]), ("Recording", [.toggleRecording, .saveReplay])
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Shortcuts").font(.system(size: 17, weight: .semibold))
            Text("These are global: they work anywhere on the Mac. None are assigned until you choose them, so ⌘Z and ⇧⌘Z in other apps are never touched. Sound pads have their own shortcut in the soundboard.")
                .font(MX.detailFont).foregroundStyle(.secondary)
            ForEach(groups, id: \.0) { title, actions in
                VStack(alignment: .leading, spacing: 6) {
                    Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        ForEach(actions) { action in
                            HStack {
                                Text(action.title).font(MX.labelFont)
                                Spacer()
                                ShortcutRecorder(shortcut: engine.shortcut(for: action)) { engine.setShortcut($0, for: action); refresh += 1 }
                            }
                            .padding(.horizontal, 12).frame(height: 38)
                            if action != actions.last { Divider().padding(.leading, 12) }
                        }
                    }
                    .mixerGroup().id(refresh)
                }
            }
            ForEach(engine.shortcutProblems, id: \.self) { Banner(text: $0, symbol: "exclamationmark.triangle.fill") }
            HStack {
                Button("Clear All") { AudioAction.allCases.forEach { engine.setShortcut(nil, for: $0) }; refresh += 1 }
                    .controlSize(.small).disabled(AudioAction.allCases.allSatisfy { engine.shortcut(for: $0) == nil })
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(22).frame(width: 460)
    }
}
