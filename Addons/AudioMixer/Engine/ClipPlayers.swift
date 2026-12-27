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
    private static let armedSeconds: TimeInterval = 120

    func arm(_ id: String) { armedUntil[id] = Date().addingTimeInterval(Self.armedSeconds) }
    func isArmed(_ id: String) -> Bool { (armedUntil[id] ?? .distantPast) > Date() || isPlaying(id) }

    func puller(for clip: SoundClip, sampleRate: Double) -> AudioPullSource {
        let rate = Int(sampleRate.rounded())
        if let existing = players[clip.id]?[rate] { return existing }
        let url = URL(fileURLWithPath: clip.path)
        let player = FilePlayer(url: url, sampleRate: Double(max(rate, 8000))) ?? FilePlayer(silence: Double(max(rate, 8000)))
        players[clip.id, default: [:]][rate] = player
        if let loop = wantedPlaying[clip.id] { player.play(loop: loop) }
        return player
    }

    func play(_ id: String, loop: Bool) {
        arm(id)
        wantedPlaying[id] = loop
        for player in Array(players[id]?.values.map { $0 } ?? []) { player.play(loop: loop) }
    }

    func stop(_ id: String) {
        wantedPlaying[id] = nil
        for player in Array(players[id]?.values.map { $0 } ?? []) { player.stop() }
    }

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
        return all.isEmpty || all.contains { $0.isPlaying }
    }

    /// Finished clips stop wanting to play, and files nobody asked for lately are let go.
    func tidy() {
        for id in Array(wantedPlaying.keys) where !(players[id]?.values.contains { $0.isPlaying } ?? true) { wantedPlaying[id] = nil }
        for id in Array(players.keys) where !isArmed(id) { players[id] = nil }
    }

    func duration(_ id: String) -> Double? { players[id]?.values.first?.duration }
}
