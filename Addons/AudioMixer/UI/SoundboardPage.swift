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
    @AppStorage("audioPadSize") private var padSize = "medium"
    @AppStorage("audioPadList") private var asList = false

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
                    EmptyState(symbol: "square.and.arrow.down", title: "Drop sounds here",
                               message: "Or add sound files. Each one becomes a pad you can play with a click or a shortcut, and send to any output.",
                               action: ("Add Sound…", addSounds))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1.5, dash: [8, 6])).padding(24))
                } else {
                    ScrollView {
                        let minimum: CGFloat = padSize == "small" ? 170 : (padSize == "large" ? 280 : 220)
                        LazyVGrid(columns: asList ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: minimum, maximum: minimum + 90), spacing: 12)], spacing: asList ? 8 : 12) {
                            ForEach(visible) { clip in
                                PadView(engine: engine, clip: clip, selected: selected == clip.id, compact: asList) { selected = clip.id }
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

            Picker("", selection: $asList) {
                Image(systemName: "square.grid.2x2").tag(false).help("Grid")
                Image(systemName: "list.bullet").tag(true).help("List")
            }.pickerStyle(.segmented).labelsHidden().frame(width: 72)
            if !asList {
                Menu {
                    Picker("Pad Size", selection: $padSize) {
                        Text("Small").tag("small"); Text("Medium").tag("medium"); Text("Large").tag("large")
                    }.pickerStyle(.inline)
                } label: { Label("Size", systemImage: "square.resize") }
                    .menuStyle(.button).fixedSize().help("Pad size")
            }
            Menu {
                Picker("Playback", selection: $exclusive) {
                    Text("Play Together").tag(false)
                    Text("Exclusive: One Sound at a Time").tag(true)
                }.pickerStyle(.inline)
            } label: { Label(exclusive ? "Exclusive" : "Play Together", systemImage: "play.square.stack") }
                .menuStyle(.button).fixedSize().help("Whether starting a sound stops the others")
            Spacer()
            Button { engine.stopAllClips() } label: { Label("Stop All", systemImage: "stop.fill") }
                .buttonStyle(.bordered).tint(MX.record).disabled(engine.clipsPlaying.isEmpty)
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
    var compact = false
    let onSelect: () -> Void
    @State private var pressed = false
    @State private var hovering = false

    init(engine: AudioEngine, clip: SoundClip, selected: Bool, compact: Bool = false, onSelect: @escaping () -> Void) {
        self.engine = engine; _waveforms = ObservedObject(wrappedValue: engine.waveforms)
        self.clip = clip; self.selected = selected; self.compact = compact; self.onSelect = onSelect
    }

    private var playing: Bool { engine.clipsPlaying.contains(clip.id) }
    private var paused: Bool { engine.clipPlayers.isPaused(clip.id) }
    private var tint: Color { ClipColor.color(clip.color) }
    private var destination: String {
        let summary = engine.routeSummary(of: Endpoint.clip(clip.id))
        return summary.explicit ? summary.text : "System Output"
    }

    var body: some View {
        let entry = waveforms.entry(for: clip)
        Group { compact ? AnyView(row(entry)) : AnyView(card(entry)) }
            .background(playing ? tint.opacity(0.10) : (hovering ? MX.fillStrong : MX.fill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(selected ? MX.blue : (playing ? tint.opacity(0.7) : MX.hairline), lineWidth: selected ? 1.5 : 1))
            .scaleEffect(pressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.1), value: pressed)
            .animation(.easeOut(duration: 0.15), value: playing)
            .onHover { hovering = $0 }
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !pressed { pressed = true; onSelect(); engine.pressClip(clip.id) } }
                .onEnded { _ in pressed = false; engine.releaseClip(clip.id) })
            .contextMenu { menuItems }
            .accessibilityLabel(clip.name)
            .accessibilityAddTraits(.isButton)
    }

    private func card(_ entry: WaveformCache.Entry?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                IconBadge(symbol: clip.symbol, color: tint, size: 28)
                Spacer()
                favoriteButton
                moreMenu
            }
            Text(clip.name).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading).help(clip.name)
            waveform(entry).frame(height: 30)
            HStack(spacing: 8) {
                playButton
                timeText(entry)
                Spacer(minLength: 0)
                badges
            }
            HStack(spacing: 4) {
                Image(systemName: "arrow.right").font(.system(size: 9))
                Text(destination).lineLimit(1)
            }
            .font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(height: 190)
    }

    private func row(_ entry: WaveformCache.Entry?) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: clip.symbol, color: tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(clip.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(destination).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 190, alignment: .leading)
            waveform(entry).frame(height: 26).frame(maxWidth: .infinity)
            timeText(entry).frame(width: 90, alignment: .trailing)
            badges
            playButton
            favoriteButton
            moreMenu
        }
        .padding(.horizontal, 12).frame(height: 48)
    }

    private func waveform(_ entry: WaveformCache.Entry?) -> some View {
        Group {
            if playing {
                TimelineView(.animation(minimumInterval: 0.05)) { _ in
                    WaveformBars(peaks: entry?.peaks ?? [], tint: .secondary.opacity(0.45), played: tint,
                                 progress: engine.clipPlayers.progress(clip.id, trim: clip.shape) ?? 0)
                }
            } else {
                WaveformBars(peaks: entry?.peaks ?? [], tint: .secondary.opacity(0.45))
            }
        }
        .allowsHitTesting(false)
    }

    private func timeText(_ entry: WaveformCache.Entry?) -> some View {
        let total = entry?.duration ?? 0
        return TimelineView(.periodic(from: .now, by: playing ? 0.25 : 60)) { _ in
            let position = playing ? (engine.clipPlayers.position(clip.id) ?? 0) : 0
            Text(playing ? "\(clock(position)) / \(clock(total))" : clock(total))
                .font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(playing ? .primary : .secondary)
        }
    }

    private var playButton: some View {
        Button { playing ? engine.stopClip(clip.id) : engine.pressClip(clip.id) } label: {
            Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 10, weight: .bold))
                .frame(width: 26, height: 26)
                .foregroundStyle(playing ? Color.white : .primary)
                .background(playing ? tint : MX.fillStrong, in: Circle())
        }
        .buttonStyle(.plain).help(playing ? "Stop" : "Play")
    }

    private var favoriteButton: some View {
        Button { engine.edit { c in if let i = c.clips.firstIndex(where: { $0.id == clip.id }) { c.clips[i].favorite.toggle() } } } label: {
            Image(systemName: clip.favorite ? "star.fill" : "star").font(.system(size: 12))
                .foregroundStyle(clip.favorite ? Color.yellow : .secondary).frame(width: 22, height: 22)
        }.buttonStyle(.plain).help(clip.favorite ? "Remove from Favorites" : "Add to Favorites")
    }

    private var moreMenu: some View {
        Menu { menuItems } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("More options")
    }

    @ViewBuilder
    private var badges: some View {
        HStack(spacing: 5) {
            if clip.loop { Image(systemName: "repeat").help("Loops") }
            if clip.mode == .hold { Image(systemName: "hand.tap.fill").help("Plays while held") }
            if let shortcut = Shortcut(text: clip.shortcut) {
                Text(shortcut.display).font(.system(size: 10, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 5).padding(.vertical, 1).background(MX.fillStrong, in: Capsule()).help("Shortcut")
            }
        }
        .font(.system(size: 10)).foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var menuItems: some View {
        Button(playing ? "Stop" : "Play") { playing ? engine.stopClip(clip.id) : engine.pressClip(clip.id) }
        Button("Show Inspector") { onSelect() }
        Button(clip.favorite ? "Remove from Favorites" : "Add to Favorites") { engine.edit { c in if let i = c.clips.firstIndex(where: { $0.id == clip.id }) { c.clips[i].favorite.toggle() } } }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: clip.path)]) }
        Divider()
        Button("Remove Sound…", role: .destructive) { engine.removeClip(clip.id) }
    }

    private func clock(_ seconds: Double) -> String {
        let t = Int(seconds.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

struct WaveformBars: View {
    let peaks: [Float]
    var tint: Color
    /// The color of the part already played, when a position is given.
    var played: Color? = nil
    var progress: Double = 0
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
                context.fill(Path(roundedRect: CGRect(x: CGFloat(i) * width + 0.5, y: (size.height - h) / 2, width: max(width - 1.5, 1), height: h), cornerRadius: 1), with: .color(played != nil && Double(i) / Double(count) < progress ? played! : tint))
            }
            if played != nil {
                context.fill(Path(CGRect(x: size.width * CGFloat(progress) - 1, y: 0, width: 2, height: size.height)), with: .color(.primary))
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
