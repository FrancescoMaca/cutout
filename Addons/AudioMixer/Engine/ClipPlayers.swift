//
//  ClipPlayers.swift
//  Cutout
//
//  Sound files that are played into the graph. A clip is decoded once for each sample rate it
//  has to be heard at, and only while it is wanted.
//

import Foundation

@MainActor
final class ClipPlayers {
    private var players: [String: [Int: FilePlayer]] = [:]
    private var armedUntil: [String: Date] = [:]
    private var wantedPlaying: [String: Bool] = [:]   // id -> loops
    private(set) var pausedIDs: Set<String> = []
    private static let armedSeconds: TimeInterval = 120

    func arm(_ id: String) { armedUntil[id] = Date().addingTimeInterval(Self.armedSeconds) }
    func isArmed(_ id: String) -> Bool { (armedUntil[id] ?? .distantPast) > Date() || isPlaying(id) }

    func puller(for clip: SoundClip, sampleRate: Double) -> AudioPullSource {
        let rate = Int(sampleRate.rounded())
        if let existing = players[clip.id]?[rate] { return existing }
        let url = URL(fileURLWithPath: clip.path)
        let player = FilePlayer(url: url, sampleRate: Double(max(rate, 8000))) ?? FilePlayer(silence: Double(max(rate, 8000)))
        player.setShape(clip.shape)
        players[clip.id, default: [:]][rate] = player
        if let loop = wantedPlaying[clip.id] { player.play(loop: loop) }
        return player
    }

    func play(_ id: String, loop: Bool) {
        arm(id)
        pausedIDs.remove(id)
        wantedPlaying[id] = loop
        for player in Array(players[id]?.values.map { $0 } ?? []) { player.play(loop: loop) }
    }

    func stop(_ id: String) {
        pausedIDs.remove(id)
        wantedPlaying[id] = nil
        for player in Array(players[id]?.values.map { $0 } ?? []) { player.stop() }
    }

    func pause(_ id: String) { pausedIDs.insert(id); for player in Array(players[id]?.values.map { $0 } ?? []) { player.pause() } }
    func resume(_ id: String) { pausedIDs.remove(id); for player in Array(players[id]?.values.map { $0 } ?? []) { player.resume() } }
    func seek(_ id: String, _ seconds: Double) { for player in Array(players[id]?.values.map { $0 } ?? []) { player.seek(seconds) } }
    /// Where in the file it is, in seconds, if it is loaded.
    func position(_ id: String) -> Double? {
        // A clip sent to several outputs has a player for each; follow one that is actually sounding.
        let all = Array(players[id]?.values.map { $0 } ?? [])
        return (all.first { $0.isPlaying } ?? all.first)?.position
    }
    func isPaused(_ id: String) -> Bool { pausedIDs.contains(id) }

    func stopAll() {
        for id in Array(players.keys) { stop(id) }
        players = [:]
        armedUntil = [:]
    }

    /// Playing now, as far as the sound itself says.
    func isPlaying(_ id: String) -> Bool {
        guard wantedPlaying[id] != nil else { return false }
        let all = Array(players[id]?.values.map { $0 } ?? [])
        // Not heard anywhere yet counts as about to play.
        return all.isEmpty || all.contains { $0.isPlaying } || pausedIDs.contains(id)
    }

    /// Finished clips stop wanting to play, and files nobody asked for lately are let go.
    func tidy() {
        for id in Array(wantedPlaying.keys) where !pausedIDs.contains(id) && !(players[id]?.values.contains { $0.isPlaying } ?? true) { wantedPlaying[id] = nil }
        for id in Array(players.keys) where !isArmed(id) { players[id] = nil }
    }

    /// Where the sound is, from 0 at its start to 1 at its end, for drawing progress.
    func progress(_ id: String, trim: PlaybackShape) -> Double? {
        guard let player = players[id]?.values.first(where: { $0.isPlaying }) else { return nil }
        let end = trim.end > trim.start ? trim.end : player.duration
        guard end > trim.start else { return nil }
        return min(max((player.position - trim.start) / (end - trim.start), 0), 1)
    }

    /// Tells every decoded copy about a clip's new trim, fades and speed.
    func update(_ clips: [SoundClip]) {
        for clip in clips { for player in players[clip.id]?.values.map({ $0 }) ?? [] { player.setShape(clip.shape); player.setLoop(clip.loop) } }
    }

    func duration(_ id: String) -> Double? { players[id]?.values.first?.duration }
}
