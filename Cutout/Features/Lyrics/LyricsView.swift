//
//  LyricsView.swift
//  Cutout
//

import SwiftUI
import AppKit
import Combine

/// The Music page while lyrics are open: large lines that follow the song, like Music's own.
struct LyricsView: View {
    @ObservedObject private var model: IslandModel
    @ObservedObject private var music: MusicManager
    @ObservedObject private var store: LyricsStore
    @ObservedObject private var settings: SettingsManager
    private let size: CGSize

    @State private var hasPinned = false

    init(model: IslandModel, music: MusicManager, store: LyricsStore, size: CGSize) {
        self.model = model
        self.music = music
        self.store = store
        self.settings = model.environment.settings
        self.size = size
    }

    // MARK: Translation

    /// The words as they are shown, one entry per line, which is what gets translated.
    private var shownLines: [String] {
        switch state {
        case .found(.timed(let lines)):
            return Lyrics.markingBreaks(lines, songLength: Double(query.duration)).map(\.text)
        case .found(.plain(let lines)):
            return lines
        default:
            return []
        }
    }

    private var usesGemini: Bool { settings.lyricsEngine == "gemini" }

    private var translationKey: String? {
        guard usesGemini || LyricsTranslation.isAvailable, !settings.lyricsTranslation.isEmpty,
              store.query == query, !shownLines.isEmpty else { return nil }
        let engine = usesGemini ? "gemini:\(settings.geminiModel)" : "apple"
        return "\(query.title)|\(query.artist)|\(query.duration)|\(settings.lyricsTranslation)|\(engine)"
    }

    private var translations: [Int: String] {
        translationKey.flatMap { store.translations[$0] } ?? [:]
    }

    private var query: LyricsQuery {
        LyricsQuery(playing: music)
    }

    /// Until the search for the new song starts, the old song's words must not show.
    private var state: LyricsStore.State {
        store.query == query ? store.state : .loading
    }

    private var hasWords: Bool {
        if case .found(let lyrics) = state, lyrics != .instrumental { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 6) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if music.durationMs > 0 {
                MusicScrubber(music: music)
            }
            controls
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        // Room for the corner buttons to clear the rounded corners.
        .padding(.bottom, 12)
        .frame(width: size.width, height: size.height)
        .foregroundStyle(.white)
        .task(id: query) {
            // A new song's details can arrive in pieces.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, !query.title.isEmpty else { return }
            store.load(query)
        }
        // Once there is something to read, the island stays open until the lyrics are closed
        // or the pin is switched off.
        .onChange(of: hasWords, initial: true) { _, found in
            guard found, !hasPinned else { return }
            hasPinned = true
            model.setReadingPin(true)
        }
        .onDisappear { model.setReadingPin(false) }
        .modifier(GeminiTranslationHost(
            key: usesGemini ? translationKey.flatMap { store.translations[$0] == nil ? "\($0)|\(settings.geminiKeyVersion)" : nil } : nil,
            lines: shownLines, target: settings.lyricsTranslation,
            endpoint: settings.geminiEndpoint, model: settings.geminiModel,
            onDone: { key, lines in store.saveTranslation(lines, key: String(key.split(separator: "|", omittingEmptySubsequences: false).dropLast().joined(separator: "|"))) }
        ))
        .modifier(LyricsTranslationHost(
            // Not again for a song that has been done.
            key: usesGemini ? nil : translationKey.flatMap { store.translations[$0] == nil ? $0 : nil },
            lines: shownLines, target: settings.lyricsTranslation, retry: store.downloadsFinished,
            onDone: { key, lines in store.saveTranslation(lines, key: key) },
            onNeedsDownload: { store.languageToDownload = $0 }
        ))
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let artwork = music.artworkImage {
                Image(nsImage: artwork)
                    .resizable()
                    .frame(width: 32, height: 32)
                    .clipShape(Circle())
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(music.trackTitle)
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                Text(music.artistName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let code = store.languageToDownload {
                let name = Locale.current.localizedString(forLanguageCode: code) ?? code
                PanelChip(title: "Download \(name) to translate", isSelected: true) {
                    LyricsLanguageDownload.present(source: code, target: settings.lyricsTranslation) {
                        store.languageToDownload = nil
                        store.downloadsFinished += 1
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            ProgressView()
                .controlSize(.small)
        case .notFound:
            PanelEmptyState(symbolName: "quote.bubble", title: "No lyrics for this song",
                            detail: "LRCLIB doesn't have a match for it.")
        case .failed:
            VStack(spacing: 0) {
                PanelEmptyState(symbolName: "wifi.exclamationmark", title: "Couldn't get the lyrics")
                PanelChip(title: "Try again", isSelected: true) { store.load(query) }
            }
        case .found(.instrumental):
            PanelEmptyState(symbolName: "music.quarternote.3", title: "Instrumental")
        case .found(.timed(let lines)):
            let length = Double(query.duration)
            TimedLyricsView(music: music, lines: Lyrics.markingBreaks(lines, songLength: length),
                            songLength: length, translations: translations)
                // A new song starts from the top.
                .id(store.query)
        case .found(.plain(let lines)):
            plain(lines)
                .id(store.query)
        }
    }

    private func plain(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("No timed lyrics for this song", systemImage: "clock.badge.xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.white.opacity(0.12), in: Capsule())
                .frame(maxWidth: .infinity)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.isEmpty ? " " : line)
                                .font(.system(size: 16, weight: .semibold))
                            if let translation = translations[index] {
                                Text(translation)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            }
        }
    }

    private var controls: some View {
        ZStack {
            HStack(spacing: 20) {
                control("backward.fill", "Previous") { music.previousTrack() }
                control(music.isPlaying ? "pause.fill" : "play.fill", music.isPlaying ? "Pause" : "Play") {
                    model.togglePlay()
                }
                control("forward.fill", "Next") { music.nextTrack() }
            }
            .disabled(!music.isControllable)
            .opacity(music.isControllable ? 1 : 0.4)

            // Where the hover preview has them.
            HStack {
                control("quote.bubble.fill", "Back to two lines under the notch", tint: music.waveformColor) {
                    model.collapseLyrics()
                }
                Spacer()
                control("arrow.up.forward.app",
                        music.sourceName.isEmpty ? "Open the player" : "Open \(music.sourceName)") {
                    model.openPlayerApp()
                }
            }
        }
    }

    private func control(_ symbol: String, _ label: String, tint: Color = .white,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 26)
        }
        .buttonStyle(IslandControlButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Keeps the line being sung in view. Click a line to jump to it.
///
/// All the lines sit in one column that is placed frame by frame, with no SwiftUI animation
/// involved, so they can only move together. Asking a scroll view to follow along stutters.
private struct TimedLyricsView: View {
    @ObservedObject private var music: MusicManager
    private let lines: [LyricLine]
    private let songLength: Double
    private let translations: [Int: String]

    /// The line that is lit.
    @State private var current: Int?
    /// The line held at the reading point. It stays put while you scroll by hand.
    @State private var followed: Int?
    /// How tall each line is. Only sizes are measured. Positions move as the page scrolls, and
    /// saving one redraws the page, which measures it again, without end.
    @State private var heights: [Int: CGFloat] = [:]
    /// How far you have scrolled away from the followed line.
    @State private var browse: CGFloat = 0
    @State private var browsingUntil: Date?
    /// After a click, old positions can still arrive for a moment.
    @State private var settlesAt = Date.distantPast

    @State private var glide = LyricsGlide.resting(at: 0)
    /// The line that was lit before this one, while it fades.
    @State private var dimming: Int?
    @State private var litAt = Date.distantPast
    /// Frames are only drawn while something is changing. Nil when everything is still.
    @State private var movingUntil: Date?
    @State private var shownAt: Date?

    private static let ticker = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
    private static let fade: TimeInterval = 0.25
    /// How far down the page the current line sits.
    private static let readingPoint: CGFloat = 0.28
    private static let spacing: CGFloat = 11
    /// Stands in for a line that hasn't been measured yet.
    private static let usualHeight: CGFloat = 25
    private static let frameInterval = 1.0 / 60

    init(music: MusicManager, lines: [LyricLine], songLength: Double, translations: [Int: String] = [:]) {
        self.music = music
        self.lines = lines
        self.songLength = songLength
        self.translations = translations
    }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let tops = lineTops()
            // Where the page belongs. What's on screen glides after it.
            let target = height * Self.readingPoint - top(of: followed, in: tops) + browse
            let clickable = clickableLines(tops: tops, height: height)

            TimelineView(.animation(minimumInterval: Self.frameInterval, paused: movingUntil == nil)) { context in
                let frame = movingUntil == nil ? nil : context.date
                page(shift: frame.map { CGFloat(glide.position(at: $0)) } ?? CGFloat(glide.destination),
                     fade: fadeProgress(at: frame),
                     clickable: clickable)
            }
            .overlay(ScrollSwipeCatcher { _, deltaY in scroll(by: deltaY) })
            .onChange(of: target, initial: true) { _, next in move(to: next) }
        }
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.14),
                .init(color: .black, location: 0.82),
                .init(color: .clear, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        )
        .onAppear {
            shownAt = Date()
            current = songLine(holding: nil)
            followed = current
        }
        .onReceive(Self.ticker) { _ in tick() }
    }

    /// Called on every frame of a glide. The column only redraws when something in it
    /// changes, so moving it costs very little.
    private func page(shift: CGFloat, fade: Double, clickable: Range<Int>) -> some View {
        Color.clear
            .overlay(alignment: .top) {
                LyricColumn(lines: lines, translations: translations, songLength: songLength, music: music,
                            current: current, dimming: dimming, fade: fade,
                            clickable: clickable, spacing: Self.spacing,
                            onSelect: { select($0) },
                            onHeight: { index, height in
                                // A pixel's wobble as the page moves isn't a new size.
                                if abs((heights[index] ?? 0) - height) > 0.75 { heights[index] = height }
                            })
                    .equatable()
                    // Nothing in the column may animate on its own.
                    .transaction { $0.animation = nil }
                    .offset(y: shift)
                    // The island's own resizing still carries the column along, all in one piece.
                    .geometryGroup()
            }
            .clipped()
    }

    /// Where each line starts, measured from the top of the first. A break only takes up room
    /// while it is playing.
    private func lineTops() -> [CGFloat] {
        var tops: [CGFloat] = []
        tops.reserveCapacity(lines.count)
        var next: CGFloat = 0
        for index in lines.indices {
            tops.append(next)
            if !lines[index].text.isEmpty {
                next += (heights[index] ?? Self.usualHeight) + Self.spacing
            } else if index == current {
                next += LyricColumn.breakHeight + Self.spacing
            }
        }
        return tops
    }

    private func top(of index: Int?, in tops: [CGFloat]) -> CGFloat {
        guard let index, tops.indices.contains(index) else { return 0 }
        return tops[index]
    }

    /// Lines scrolled out of sight must not catch clicks meant for the buttons.
    private func clickableLines(tops: [CGFloat], height: CGFloat) -> Range<Int> {
        let shift = CGFloat(glide.destination)
        let first = tops.firstIndex { $0 + shift >= 0 } ?? tops.count
        let end = tops.firstIndex { $0 + shift >= height - 24 } ?? tops.count
        return first..<max(first, end)
    }

    private func fadeProgress(at frame: Date?) -> Double {
        guard let frame else { return 1 }
        return min(max(frame.timeIntervalSince(litAt) / Self.fade, 0), 1)
    }

    private func move(to target: CGFloat) {
        guard abs(Double(target) - glide.destination) > 0.5 else { return }
        let now = Date()
        // As the page appears the lines are still being measured, so it starts in place.
        guard let shownAt, now.timeIntervalSince(shownAt) > 0.4 else {
            glide = .resting(at: Double(target))
            return
        }
        glide = glide.heading(to: Double(target), from: now)
        movingUntil = now.addingTimeInterval(LyricsGlide.duration)
    }

    private func light(_ index: Int?) {
        guard index != current else { return }
        let now = Date()
        dimming = current
        current = index
        litAt = now
        movingUntil = now.addingTimeInterval(LyricsGlide.duration)
    }

    private func songLine(holding held: Int?) -> Int? {
        Lyrics.lineIndex(at: music.livePositionMs / 1000 + Lyrics.lead, in: lines, holding: held)
    }

    private func tick() {
        if let movingUntil, Date() >= movingUntil { self.movingUntil = nil }
        guard Date() >= settlesAt else { return }
        let next = songLine(holding: current)
        let isDoneBrowsing = browsingUntil.map { Date() >= $0 } ?? false
        guard next != current || isDoneBrowsing else { return }

        light(next)
        if isDoneBrowsing {
            browsingUntil = nil
            browse = 0
        }
        if browsingUntil == nil { followed = next }
    }

    private func scroll(by deltaY: CGFloat) {
        guard deltaY != 0 else { return }
        // A mouse wheel counts in lines, a trackpad in points. Only scroll events can be asked which.
        var distance = deltaY
        if let event = NSApp.currentEvent, event.type == .scrollWheel, !event.hasPreciseScrollingDeltas {
            distance *= 10
        }
        let tops = lineTops()
        let held = top(of: followed, in: tops)
        let last = top(of: lines.count - 1, in: tops)

        browsingUntil = Date().addingTimeInterval(4)
        // No further than the first and last lines.
        let next = min(max(browse + distance, held - last), held)
        // Scrolling by hand stays right under your fingers, with no gliding.
        glide = .resting(at: glide.destination + Double(next - browse))
        browse = next
    }

    private func select(_ index: Int) {
        guard music.durationMs > 0 else { return }
        settlesAt = Date().addingTimeInterval(0.6)
        light(index)
        followed = index
        browsingUntil = nil
        browse = 0
        music.seek(toProgress: lines[index].time * 1000 / music.durationMs)
    }
}

/// All the lines, one under the other. It is compared before it is redrawn.
private struct LyricColumn: View, Equatable {
    let lines: [LyricLine]
    let translations: [Int: String]
    let songLength: Double
    let music: MusicManager
    let current: Int?
    let dimming: Int?
    /// From 0 to 1 as the light passes from the old line to the new one.
    let fade: Double
    let clickable: Range<Int>
    let spacing: CGFloat
    let onSelect: (Int) -> Void
    let onHeight: (Int, CGFloat) -> Void

    static let breakHeight: CGFloat = 25
    private static let dimmed = 0.32

    nonisolated static func == (a: LyricColumn, b: LyricColumn) -> Bool {
        a.current == b.current && a.dimming == b.dimming && a.fade == b.fade
            && a.clickable == b.clickable && a.spacing == b.spacing && a.lines == b.lines && a.translations == b.translations
            && a.songLength == b.songLength
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                if !lines[index].text.isEmpty {
                    LyricRow(text: lines[index].text, translation: translations[index], brightness: brightness(of: index),
                             isClickable: clickable.contains(index),
                             onSelect: { onSelect(index) },
                             onHeight: { onHeight(index, $0) })
                        .equatable()
                        .padding(.bottom, spacing)
                } else if index == current || (index == dimming && fade < 1) {
                    // Dots aren't words, so they are only here while their break is.
                    breakRow(index)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Opens up as its break starts and closes once it is over.
    private func breakRow(_ index: Int) -> some View {
        let eased = fade * fade * (3 - 2 * fade)
        let openness = index == current ? eased : 1 - eased

        return Group {
            if index == current, let pause = Lyrics.pause(at: index, in: lines, songLength: songLength) {
                LyricBreakDots(pause: pause, music: music, diameter: 11)
            } else {
                LyricDots(levels: [1, 1, 1], diameter: 11)
            }
        }
        .frame(height: Self.breakHeight * openness)
        .clipped()
        .opacity(openness)
        .padding(.bottom, spacing * openness)
        .allowsHitTesting(false)
    }

    private func brightness(of index: Int) -> Double {
        let range = 1 - Self.dimmed
        if index == current { return Self.dimmed + range * fade }
        if index == dimming { return 1 - range * fade }
        return Self.dimmed
    }
}

/// One line of words. Only the lines lighting up or dimming are redrawn.
private struct LyricRow: View, Equatable {
    let text: String
    let translation: String?
    let brightness: Double
    let isClickable: Bool
    let onSelect: () -> Void
    let onHeight: (CGFloat) -> Void

    nonisolated static func == (a: LyricRow, b: LyricRow) -> Bool {
        a.text == b.text && a.translation == b.translation && a.brightness == b.brightness && a.isClickable == b.isClickable
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 3) {
                Text(text)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.white.opacity(brightness))
                if let translation {
                    // Smaller and softer than the line it belongs to, as in Music.
                    Text(translation)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(brightness * 0.8))
                }
            }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(isClickable)
        .onGeometryChange(for: CGFloat.self) { geometry in
            (geometry.size.height * 2).rounded() / 2
        } action: { height in
            onHeight(height)
        }
    }
}
