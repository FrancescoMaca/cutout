//
//  NotchLyrics.swift
//  Cutout
//

import Foundation
import Combine

extension LyricsQuery {
    /// The search for the song that's on.
    @MainActor
    init(playing music: MusicManager) {
        self.init(title: music.trackTitle, artist: music.artistName, album: music.albumTitle,
                  duration: Int((music.durationMs / 1000).rounded()),
                  isVideo: music.currentSource == .system)
    }
}

/// The two lines kept under the closed island: the one being sung and the one after it.
///
/// It only publishes when what's on screen changes, so the island isn't redrawn in between.
@MainActor
final class NotchLyrics: ObservableObject {
    nonisolated struct Verse: Equatable, Sendable {
        /// -1 before the first line.
        let index: Int
        let current: String
        /// Set while nobody is singing, which shows as three dots.
        let pause: LyricPause?
        /// The next words to be sung, nil after the last. A break to come isn't shown early.
        let next: String?
    }

    nonisolated enum Content: Equatable, Sendable {
        /// Switched off, or nothing is on that lyrics are shown for.
        case off
        case loading
        case verse(Verse)
        /// Why there is nothing to follow.
        case message(String)
    }

    @Published private(set) var content: Content = .off
    /// Whether the closed island makes room for the lines.
    @Published private(set) var showsStrip = false

    private let music: MusicManager
    private let settings: SettingsManager
    private let store: LyricsStore

    private var updates: Task<Void, Never>?
    private var toggle: AnyCancellable?
    private var storeChange: AnyCancellable?
    private var song: LyricsQuery?
    private var songSince = Date.distantPast
    private var hasSearched = false
    private var prepared: [LyricLine]?
    private var held: Int?
    private var messageSince = Date.distantPast
    private var lastPlaying = Date.distantPast

    /// How long a message stays under the notch before the island closes up again.
    private static let messageDuration: TimeInterval = 4
    /// Skipping songs can report a pause for a moment, which shouldn't make the island jump.
    private static let pauseGrace: TimeInterval = 1.2

    init(music: MusicManager, settings: SettingsManager, store: LyricsStore) {
        self.music = music
        self.settings = settings
        self.store = store
        // Whether lyrics are on offer depends on what the search found.
        storeChange = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        toggle = settings.$notchLyrics
            .removeDuplicates()
            .sink { [weak self] isOn in self?.setRunning(isOn) }
    }

    /// True when the lines are wanted for what's playing, even if they are tucked away just now.
    var isActive: Bool {
        settings.notchLyrics && settings.showMusic && offersLyrics(timedOnly: true)
    }

    /// Music always has them to look up. Other players only once a search has found some, so that
    /// a video that isn't a song never gets the button or a message.
    func offersLyrics(timedOnly: Bool = false) -> Bool {
        switch music.currentSource {
        case .appleMusic: return true
        case .spotify, .system:
            let query = LyricsQuery(playing: music)
            guard query.couldBeSong, store.query == query, case .found(let lyrics) = store.state else { return false }
            if case .timed = lyrics { return true }
            if case .plain = lyrics { return !timedOnly }
            return false
        case .none: return false
        }
    }

    /// Whether to look for lyrics at all. Songs and videos from other players get searched.
    private var canSearch: Bool {
        switch music.currentSource {
        case .appleMusic, .spotify: return true
        case .system: return LyricsQuery(playing: music).couldBeSong
        case .none: return false
        }
    }

    private func setRunning(_ isOn: Bool) {
        updates?.cancel()
        updates = nil
        song = nil
        lastPlaying = .distantPast

        guard isOn else {
            publish(.off, showsStrip: false)
            return
        }
        // Starts on the next turn, once the setting has been stored.
        updates = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.refresh() else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Brings the lines up to date, and says how long to wait before looking again.
    private func refresh() -> TimeInterval {
        guard settings.notchLyrics, settings.showMusic, canSearch,
              music.hasNowPlayingContent, !music.trackTitle.isEmpty else {
            publish(.off, showsStrip: false)
            return 0.5
        }

        let now = Date()
        let playing = LyricsQuery(playing: music)
        if playing != song {
            song = playing
            songSince = now
            hasSearched = false
            prepared = nil
            held = nil
        }
        // A new song's details can arrive in pieces.
        if !hasSearched, now.timeIntervalSince(songSince) >= 0.5 {
            hasSearched = true
            store.load(playing)
        }

        var next = hasSearched && store.query == playing ? read(store.state, of: playing) : .loading
        // Other players say nothing when there is nothing to follow.
        if music.currentSource != .appleMusic, !offersLyrics(timedOnly: true) {
            next = .off
        }

        var isMessageOver = false
        if case .message = next {
            if next != content { messageSince = now }
            isMessageOver = now.timeIntervalSince(messageSince) > Self.messageDuration
        }
        if music.isPlaying { lastPlaying = now }
        let isPlaying = now.timeIntervalSince(lastPlaying) < Self.pauseGrace

        publish(next, showsStrip: next != .off && isPlaying && !isMessageOver)
        return music.isPlaying ? 0.15 : 0.4
    }

    private func read(_ state: LyricsStore.State, of song: LyricsQuery) -> Content {
        switch state {
        case .loading: return .loading
        case .notFound: return .message("No lyrics for this song")
        case .failed: return .message("Couldn't get the lyrics")
        case .found(.instrumental): return .message("Instrumental")
        case .found(.plain): return .message("No timed lyrics for this song")
        case .found(.timed(let found)):
            let length = Double(song.duration)
            let lines = prepared ?? Lyrics.markingBreaks(found, songLength: length)
            prepared = lines
            held = Lyrics.lineIndex(at: music.livePositionMs / 1000 + Lyrics.lead, in: lines, holding: held)
            return .verse(verse(at: held, in: lines, songLength: length))
        }
    }

    private func verse(at index: Int?, in lines: [LyricLine], songLength: Double) -> Verse {
        guard let index, lines.indices.contains(index) else {
            return Verse(index: -1, current: "♪", pause: nil, next: words(from: 0, in: lines))
        }
        return Verse(index: index, current: lines[index].text,
                     pause: Lyrics.pause(at: index, in: lines, songLength: songLength),
                     next: words(from: index + 1, in: lines))
    }

    private func words(from index: Int, in lines: [LyricLine]) -> String? {
        lines.dropFirst(index).first { !$0.text.isEmpty }?.text
    }

    private func publish(_ next: Content, showsStrip shows: Bool) {
        if content != next { content = next }
        if showsStrip != shows { showsStrip = shows }
    }
}
