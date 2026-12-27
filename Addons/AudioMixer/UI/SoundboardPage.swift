//
//  SoundboardPage.swift
//  Cutout
//
//  Sound pads: tap to play, with a waveform, progress, color and a shortcut each. A pad is a
//  channel of its own, so it can be sent anywhere and given effects like any other source.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SoundboardView: View {
    @ObservedObject var engine: AudioEngine
    @State private var selected: String?
    @State private var search = ""
    @State private var filter = "all"
    @State private var dropping = false
    @AppStorage("audioExclusiveClips") private var exclusive = false

    private var categories: [String] { Array(Set(engine.config.clips.map(\.category).filter { !$0.isEmpty })).sorted() }

    private var visible: [SoundClip] {
        engine.config.clips.filter { clip in
            (search.isEmpty || clip.name.localizedCaseInsensitiveContains(search))
                && (filter == "all" || (filter == "favorites" && clip.favorite) || clip.category == filter)
        }.sorted { ($0.favorite ? 0 : 1, $0.name.lowercased()) < ($1.favorite ? 0 : 1, $1.name.lowercased()) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbar
                Divider()
                if engine.config.clips.isEmpty {
                    EmptyState(symbol: "square.grid.3x3.fill", title: "No sounds yet",
                               message: "Add sound files, or drop them here. Each one becomes a pad you can play with a click or a shortcut, and send to any output.",
                               action: ("Add Sound…", addSounds))
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 12)], spacing: 12) {
                            ForEach(visible) { clip in
                                PadView(engine: engine, clip: clip, selected: selected == clip.id) { selected = clip.id }
                            }
                        }
                        .padding(18)
                        if visible.isEmpty { Text("Nothing matches.").foregroundStyle(.secondary).padding(40) }
                    }
                }
            }
            .overlay { if dropping { dropOverlay } }
            .dropDestination(for: URL.self) { urls, _ in
                let audio = urls.filter { (try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: .audio) ?? false }
                audio.forEach { engine.addClip(from: $0) }
                return !audio.isEmpty
            } isTargeted: { dropping = $0 }

            if let id = selected, let clip = engine.config.clips.first(where: { $0.id == id }) {
                Divider()
                SoundInspector(engine: engine, clip: clip, close: { selected = nil }).frame(width: 300).id(id)
            }
        }
        .animation(.easeOut(duration: 0.18), value: selected)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $search).textFieldStyle(.plain)
            }
            .padding(.horizontal, 8).frame(width: 170, height: 26).background(MX.fillStrong, in: RoundedRectangle(cornerRadius: 7))

            Picker("", selection: $filter) {
                Text("All").tag("all")
                Text("Favorites").tag("favorites")
                ForEach(categories, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.menu).labelsHidden().fixedSize()

            Toggle("Exclusive Playback", isOn: $exclusive).toggleStyle(.switch).controlSize(.mini).font(MX.detailFont)
                .help("Starting a pad stops the others")
            Spacer()
            Button { engine.stopAllClips() } label: { Label("Stop All", systemImage: "stop.fill") }
                .buttonStyle(.borderedProminent).tint(MX.record).disabled(engine.clipsPlaying.isEmpty)
            Button(action: addSounds) { Label("Add Sound", systemImage: "plus") }
                .buttonStyle(.borderedProminent).tint(MX.blue)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 16).strokeBorder(MX.blue, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .background(MX.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
            .overlay(Label("Drop to add sounds", systemImage: "square.and.arrow.down").font(.system(size: 15, weight: .semibold)).foregroundStyle(MX.blue))
            .padding(10).allowsHitTesting(false)
    }

    private func addSounds() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { panel.urls.forEach { engine.addClip(from: $0) } }
    }
}

struct PadView: View {
    @ObservedObject var engine: AudioEngine
    @ObservedObject private var waveforms: WaveformCache
    let clip: SoundClip
    let selected: Bool
    let onSelect: () -> Void
    @State private var pressed = false

    init(engine: AudioEngine, clip: SoundClip, selected: Bool, onSelect: @escaping () -> Void) {
        self.engine = engine; _waveforms = ObservedObject(wrappedValue: engine.waveforms)
        self.clip = clip; self.selected = selected; self.onSelect = onSelect
    }

    private var playing: Bool { engine.clipsPlaying.contains(clip.id) }
    private var tint: Color { ClipColor.color(clip.color) }

    var body: some View {
        let entry = waveforms.entry(for: clip)
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(tint.opacity(playing ? 0.55 : 0.28).gradient)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    Image(systemName: clip.symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    Spacer()
                    Button { engine.edit { c in if let i = c.clips.firstIndex(where: { $0.id == clip.id }) { c.clips[i].favorite.toggle() } } } label: {
                        Image(systemName: clip.favorite ? "star.fill" : "star").font(.system(size: 12)).foregroundStyle(clip.favorite ? Color.yellow : .white.opacity(0.5))
                    }.buttonStyle(.plain).help(clip.favorite ? "Remove from favorites" : "Add to favorites")
                }
                Spacer(minLength: 0)
                Text(clip.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                ZStack(alignment: .leading) {
                    WaveformBars(peaks: entry?.peaks ?? [], tint: .white.opacity(0.55)).frame(height: 22)
                    if playing { padProgress(entry: entry) }
                }
                HStack {
                    if let shortcut = Shortcut(text: clip.shortcut) { Text(shortcut.display).font(.system(size: 9, weight: .semibold, design: .rounded)).padding(.horizontal, 5).padding(.vertical, 1).background(.black.opacity(0.25), in: Capsule()) }
                    if clip.loop { Image(systemName: "repeat").font(.system(size: 9)) }
                    if clip.mode == .hold { Image(systemName: "hand.tap.fill").font(.system(size: 9)) }
                    Spacer()
                    Text(entry.map { duration($0.duration) } ?? "").font(.system(size: 9, design: .rounded).monospacedDigit())
                }
                .foregroundStyle(.white.opacity(0.75))
            }
            .padding(11)
        }
        .frame(height: 118)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(selected ? Color.white : (playing ? tint : .clear), lineWidth: selected ? 2 : 1.5))
        .shadow(color: playing ? tint.opacity(0.5) : .clear, radius: 8)
        .scaleEffect(pressed ? 0.97 : 1)
        .animation(.easeOut(duration: 0.1), value: pressed)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !pressed { pressed = true; onSelect(); engine.pressClip(clip.id) } }
            .onEnded { _ in pressed = false; engine.releaseClip(clip.id) })
        .contextMenu {
            Button(playing ? "Stop" : "Play") { playing ? engine.stopClip(clip.id) : engine.pressClip(clip.id) }
            Button("Edit…") { onSelect() }
            Button(clip.favorite ? "Remove from Favorites" : "Add to Favorites") { engine.edit { c in if let i = c.clips.firstIndex(where: { $0.id == clip.id }) { c.clips[i].favorite.toggle() } } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: clip.path)]) }
            Divider()
            Button("Remove", role: .destructive) { engine.removeClip(clip.id) }
        }
        .accessibilityLabel(clip.name)
        .accessibilityAddTraits(.isButton)
    }

    private func padProgress(entry: WaveformCache.Entry?) -> some View {
        TimelineView(.animation(minimumInterval: 0.05)) { _ in
            let fraction = engine.clipPlayers.progress(clip.id, trim: clip.shape) ?? 0
            GeometryReader { proxy in
                Rectangle().fill(.white).frame(width: 2).offset(x: proxy.size.width * fraction)
            }
        }
        .allowsHitTesting(false)
    }

    private func duration(_ seconds: Double) -> String {
        let t = Int(seconds.rounded())
        return t >= 60 ? String(format: "%d:%02d", t / 60, t % 60) : String(format: "%.1fs", seconds)
    }
}

struct WaveformBars: View {
    let peaks: [Float]
    var tint: Color
    var body: some View {
        Canvas { context, size in
            guard !peaks.isEmpty else {
                context.fill(Path(CGRect(x: 0, y: size.height / 2 - 0.5, width: size.width, height: 1)), with: .color(tint.opacity(0.4)))
                return
            }
            let count = min(peaks.count, max(Int(size.width / 3), 1))
            let per = Double(peaks.count) / Double(count)
            let width = size.width / CGFloat(count)
            for i in 0..<count {
                let from = Int(Double(i) * per), to = max(Int(Double(i + 1) * per), from + 1)
                let peak = CGFloat(peaks[from..<min(to, peaks.count)].max() ?? 0)
                let h = max(peak.squareRoot() * size.height, 1.5)
                context.fill(Path(roundedRect: CGRect(x: CGFloat(i) * width + 0.5, y: (size.height - h) / 2, width: max(width - 1.5, 1), height: h), cornerRadius: 1), with: .color(tint))
            }
        }
    }
}

// MARK: Inspector

struct SoundInspector: View {
    @ObservedObject var engine: AudioEngine
    @ObservedObject private var waveforms: WaveformCache
    let clip: SoundClip
    let close: () -> Void

    init(engine: AudioEngine, clip: SoundClip, close: @escaping () -> Void) {
        self.engine = engine; _waveforms = ObservedObject(wrappedValue: engine.waveforms); self.clip = clip; self.close = close
    }

    private func update(_ change: @escaping (inout SoundClip) -> Void) {
        engine.edit { if let i = $0.clips.firstIndex(where: { $0.id == clip.id }) { change(&$0.clips[i]) } }
    }
    private let symbols = ["waveform", "music.note", "bell.fill", "speaker.wave.3.fill", "hands.clap.fill", "face.smiling", "party.popper.fill", "bolt.fill", "flame.fill", "heart.fill", "star.fill", "exclamationmark.bubble.fill"]

    var body: some View {
        let entry = waveforms.entry(for: clip)
        let duration = entry?.duration ?? 0
        let playing = engine.clipsPlaying.contains(clip.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    IconBadge(symbol: clip.symbol, color: ClipColor.color(clip.color), size: 34)
                    TextField("Name", text: Binding(get: { clip.name }, set: { v in update { $0.name = v } })).textFieldStyle(.plain).font(.system(size: 15, weight: .semibold))
                    Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain)
                }

                InspectorSection(title: "Trim") {
                    TrimEditor(engine: engine, clip: clip, peaks: entry?.peaks ?? [], duration: duration)
                        .frame(height: 64)
                    HStack(spacing: 10) {
                        Button { playing ? engine.stopClip(clip.id) : engine.pressClip(clip.id) } label: { Image(systemName: playing ? "stop.fill" : "play.fill").frame(width: 22) }
                            .buttonStyle(.borderedProminent).tint(playing ? MX.record : MX.blue)
                        Button { engine.clipPlayers.isPaused(clip.id) ? engine.resumeClip(clip.id) : engine.pauseClip(clip.id) } label: {
                            Image(systemName: engine.clipPlayers.isPaused(clip.id) ? "play.circle" : "pause.fill").frame(width: 22)
                        }.disabled(!playing).help("Pause or continue")
                        Spacer()
                        if duration > 0 { Text(String(format: "%.1f s of %.1f s", (clip.trimEnd > clip.trimStart ? clip.trimEnd : duration) - clip.trimStart, duration)).font(MX.detailFont).foregroundStyle(.secondary) }
                        Button("Reset") { update { $0.trimStart = 0; $0.trimEnd = 0 } }.controlSize(.small).disabled(clip.trimStart == 0 && clip.trimEnd == 0)
                    }
                    ParamRow(title: "Fade in", value: Binding(get: { clip.fadeIn }, set: { v in update { $0.fadeIn = (v * 10).rounded() / 10 } }), range: 0...5, resting: 0, format: { String(format: "%.1f s", $0) })
                    ParamRow(title: "Fade out", value: Binding(get: { clip.fadeOut }, set: { v in update { $0.fadeOut = (v * 10).rounded() / 10 } }), range: 0...5, resting: 0, format: { String(format: "%.1f s", $0) })
                    ParamRow(title: "Speed", value: Binding(get: { clip.speed }, set: { v in update { $0.speed = abs(v - 1) < 0.03 ? 1 : (v * 20).rounded() / 20 } }), range: 0.5...2, resting: 1, format: { String(format: "%.2f×", $0) })
                    Text("Speed and pitch move together, like a tape.").font(MX.detailFont).foregroundStyle(.secondary)
                    ParamRow(title: "Volume", value: Binding(get: { engine.config.strip(Endpoint.clip(clip.id)).volume }, set: { engine.setVolume($0, for: Endpoint.clip(clip.id)) }), range: 0...1, resting: 1, format: { "\(Int($0 * 100))%" })
                }

                InspectorSection(title: "Playback") {
                    Picker("When pressed", selection: Binding(get: { clip.mode }, set: { v in update { $0.mode = v } })) {
                        ForEach(ClipMode.allCases) { Text($0.title).tag($0) }
                    }.controlSize(.small)
                    Text(clip.mode.detail).font(MX.detailFont).foregroundStyle(.secondary)
                    Toggle("Loop", isOn: Binding(get: { clip.loop }, set: { v in update { $0.loop = v } })).toggleStyle(.switch).controlSize(.small)
                    HStack {
                        Text("Shortcut").font(MX.labelFont)
                        Spacer()
                        ShortcutRecorder(shortcut: Shortcut(text: clip.shortcut)) { engine.setShortcut($0, forClip: clip.id) }
                    }
                    ForEach(engine.shortcutProblems.filter { $0.hasPrefix(clip.name) }, id: \.self) { Text($0).font(MX.detailFont).foregroundStyle(MX.warn) }
                }

                InspectorSection(title: "Appearance") {
                    HStack(spacing: 6) {
                        ForEach(ClipColor.names, id: \.self) { name in
                            Button { update { $0.color = name } } label: {
                                Circle().fill(ClipColor.color(name)).frame(width: 20, height: 20)
                                    .overlay(Circle().stroke(.white, lineWidth: clip.color == name ? 2 : 0))
                            }.buttonStyle(.plain)
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
                        ForEach(symbols, id: \.self) { symbol in
                            Button { update { $0.symbol = symbol } } label: {
                                Image(systemName: symbol).frame(maxWidth: .infinity).frame(height: 28)
                                    .background(clip.symbol == symbol ? MX.blue.opacity(0.25) : MX.fillStrong, in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain)
                        }
                    }
                    HStack {
                        Text("Category").font(MX.labelFont)
                        TextField("None", text: Binding(get: { clip.category }, set: { v in update { $0.category = v } })).textFieldStyle(.roundedBorder).controlSize(.small)
                    }
                }

                InspectorSection(title: "Plays On") {
                    RouteChip(engine: engine, endpoint: Endpoint.clip(clip.id))
                    Text("Effects: \(engine.config.strip(Endpoint.clip(clip.id)).effects.count). Open the mixer to add some.").font(MX.detailFont).foregroundStyle(.secondary)
                }

                Button("Remove Sound", role: .destructive) { engine.removeClip(clip.id); close() }.controlSize(.small)
            }
            .padding(16)
        }
    }
}

/// The waveform with two handles for where the sound starts and ends, and a line that follows it.
struct TrimEditor: View {
    @ObservedObject var engine: AudioEngine
    let clip: SoundClip
    let peaks: [Float]
    let duration: Double

    private func update(_ change: @escaping (inout SoundClip) -> Void) {
        engine.edit { if let i = $0.clips.firstIndex(where: { $0.id == clip.id }) { change(&$0.clips[i]) } }
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let start = duration > 0 ? clip.trimStart / duration : 0
            let end = duration > 0 ? (clip.trimEnd > clip.trimStart ? clip.trimEnd / duration : 1) : 1
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8).fill(MX.fillStrong)
                WaveformBars(peaks: peaks, tint: ClipColor.color(clip.color)).padding(.vertical, 6)
                Rectangle().fill(.black.opacity(0.4)).frame(width: w * start)
                Rectangle().fill(.black.opacity(0.4)).frame(width: w * (1 - end)).offset(x: w * end)
                handle(at: w * start).gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let t = min(max(drag.location.x / w, 0), end - 0.02) * duration
                    update { $0.trimStart = (t * 100).rounded() / 100 }
                })
                handle(at: w * end).gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let t = min(max(drag.location.x / w, start + 0.02), 1) * duration
                    update { $0.trimEnd = t >= duration - 0.01 ? 0 : (t * 100).rounded() / 100 }
                })
                if engine.clipsPlaying.contains(clip.id) {
                    TimelineView(.animation(minimumInterval: 0.05)) { _ in
                        let position = engine.clipPlayers.position(clip.id) ?? 0
                        Rectangle().fill(.white).frame(width: 2).offset(x: w * (duration > 0 ? position / duration : 0)).allowsHitTesting(false)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .opacity(duration > 0 ? 1 : 0.5)
    }

    private func handle(at x: CGFloat) -> some View {
        Capsule().fill(.white).frame(width: 6, height: 40).shadow(radius: 2).offset(x: x - 3).frame(maxHeight: .infinity)
    }
}
