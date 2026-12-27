//
//  AudioRecording.swift
//  Cutout
//
//  Recording and the replay buffer on top of the engine: which channel is listened to, before
//  or after its effects, and keeping that true when graphs are rebuilt underneath.
//

import AppKit
import Foundation

struct ActiveRecording: Identifiable, Equatable {
    let id: UUID
    let endpoint: String
    let afterEffects: Bool
    let url: URL
    let started: Date
    var format: RecordingFormat
    var failed = false
}

extension AudioEngine {
    /// A source, bus or device's channel as it is running now.
    func channel(for endpoint: String) -> (channel: ChannelDSP, sampleRate: Double)? {
        var target = endpoint
        if endpoint == Endpoint.defaultOutput, let uid = defaultOutputUID { target = Endpoint.device(uid) }
        for graph in graphs {
            if let channel = graph.channel(target) { return (channel, Double(graph.sampleRate)) }
        }
        return nil
    }

    private func fileName(for endpoint: String, format: RecordingFormat) -> String {
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let safe = name(of: endpoint).replacingOccurrences(of: "/", with: "-")
        return "\(safe) \(stamp.string(from: Date())).\(format.fileExtension)"
    }

    /// Starts a recording of one channel. The file is made as soon as the channel is running.
    @discardableResult
    func startRecording(_ endpoint: String, afterEffects: Bool = true, format: RecordingFormat = AudioSettings.recordingFormat, folder customFolder: URL? = nil) -> UUID? {
        let folder = customFolder ?? AudioSettings.recordingsFolder
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            problems["note.recording"] = "The recordings folder can't be used: \(error.localizedDescription)"
            return nil
        }
        let id = UUID()
        let url = folder.appendingPathComponent(fileName(for: endpoint, format: format))
        recordings.append(ActiveRecording(id: id, endpoint: endpoint, afterEffects: afterEffects, url: url, started: Date(), format: format))
        requestMonitor(endpoint)
        reattachRecorders()
        events.send(AudioEvent(name: "recordingStarted", info: ["endpoint": endpoint, "path": url.path]))
        return id
    }

    func stopRecording(_ id: UUID) {
        guard let index = recordings.firstIndex(where: { $0.id == id }) else { return }
        let recording = recordings.remove(at: index)
        if let channel = channel(for: recording.endpoint)?.channel, let file = fileRecordings[id] {
            if channel.preRecorder === file.tap { channel.preRecorder = nil }
            if channel.postRecorder === file.tap { channel.postRecorder = nil }
        }
        fileRecordings[id]?.finish()
        fileRecordings[id] = nil
        releaseMonitor(recording.endpoint)
        events.send(AudioEvent(name: "recordingStopped", info: ["endpoint": recording.endpoint, "path": recording.url.path]))
        if recordings.isEmpty { notice = "Recording saved" }
    }

    /// A recording of several channels at once, each in its own file, together in a folder.
    @discardableResult
    func startSession(_ endpoints: [String], afterEffects: Bool, format: RecordingFormat) -> [UUID] {
        guard !endpoints.isEmpty else { return [] }
        if endpoints.count == 1 { return startRecording(endpoints[0], afterEffects: afterEffects, format: format).map { [$0] } ?? [] }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folder = AudioSettings.recordingsFolder.appendingPathComponent("Session \(stamp.string(from: Date()))", isDirectory: true)
        return endpoints.compactMap { startRecording($0, afterEffects: afterEffects, format: format, folder: folder) }
    }

    func stopAllRecordings() { for recording in recordings { stopRecording(recording.id) } }

    /// Recordings wait for their channel to run. Called whenever the running graphs changed.
    func reattachRecorders() {
        for index in recordings.indices {
            let recording = recordings[index]
            guard let (channel, rate) = channel(for: recording.endpoint) else { continue }
            if fileRecordings[recording.id] == nil {
                let tap = RecordTap()
                guard let file = FileRecording(url: recording.url, format: recording.format, sampleRate: rate, tap: tap) else {
                    recordings[index].failed = true
                    problems["note.recording"] = "The recording file couldn't be created."
                    continue
                }
                fileRecordings[recording.id] = file
            }
            guard let file = fileRecordings[recording.id] else { continue }
            if recording.afterEffects {
                if channel.postRecorder !== file.tap { channel.postRecorder = file.tap }
            } else if channel.preRecorder !== file.tap {
                channel.preRecorder = file.tap
            }
        }
        refreshReplay()
    }

    // MARK: Replay buffer

    /// Keeps the last minute or so of one channel, to be saved after the fact.
    private func refreshReplay() {
        let wanted = AudioSettings.replayEnabled ? AudioSettings.replaySource : nil
        for (endpoint, buffer) in replay where endpoint != wanted || buffer.seconds != AudioSettings.replaySeconds {
            buffer.stop()
            if let channel = channel(for: endpoint)?.channel, channel.extraRecorder === buffer.tap { channel.extraRecorder = nil }
            replay[endpoint] = nil
        }
        guard let wanted, let (channel, rate) = channel(for: wanted) else { return }
        if let buffer = replay[wanted] {
            if channel.extraRecorder !== buffer.tap { channel.extraRecorder = buffer.tap }
            return
        }
        let tap = RecordTap()
        replay[wanted] = ReplayBuffer(seconds: AudioSettings.replaySeconds, sampleRate: rate, tap: tap)
        channel.extraRecorder = tap
    }

    var replayIsRunning: Bool { !replay.isEmpty }

    /// Saves the last seconds that were kept and returns where.
    @discardableResult
    func saveReplay(seconds: Double? = nil) -> URL? {
        guard let (endpoint, buffer) = replay.first else { return nil }
        let folder = AudioSettings.recordingsFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = AudioSettings.recordingFormat
        let url = folder.appendingPathComponent("Replay " + fileName(for: endpoint, format: format))
        guard buffer.save(to: url, format: format, seconds: seconds) else { return nil }
        events.send(AudioEvent(name: "replaySaved", info: ["path": url.path]))
        notice = "Replay saved"
        return url
    }

    /// Turns the replay buffer on or off, and makes it follow the settings.
    func updateReplay() {
        if AudioSettings.replayEnabled { requestMonitor(AudioSettings.replaySource) }
        reattachRecorders()
    }

    // MARK: The soundboard

    func addClip(from file: URL, name: String? = nil) {
        let id = UUID().uuidString
        try? FileManager.default.createDirectory(at: paths.clips, withIntermediateDirectories: true)
        let destination = paths.clips.appendingPathComponent(id + "-" + file.lastPathComponent)
        guard (try? FileManager.default.copyItem(at: file, to: destination)) != nil else {
            problems["note.clip"] = "That file couldn't be added."
            return
        }
        edit { $0.clips.append(SoundClip(id: id, name: name ?? file.deletingPathExtension().lastPathComponent, path: destination.path)) }
    }

    func removeClip(_ id: String) {
        stopClip(id)
        if let clip = config.clips.first(where: { $0.id == id }) { try? FileManager.default.removeItem(atPath: clip.path) }
        edit {
            $0.clips.removeAll { $0.id == id }
            $0.strips[Endpoint.clip(id)] = nil
            $0.connections.removeAll { $0.from == Endpoint.clip(id) }
        }
        refreshShortcuts()
    }

    func playClip(_ id: String) {
        guard let clip = config.clips.first(where: { $0.id == id }) else { return }
        clipPlayers.play(id, loop: clip.loop)
        clipsPlaying.insert(id)
        reconcile()
        startClipTimer()
        events.send(AudioEvent(name: "clipPlayed", info: ["id": id, "name": clip.name]))
    }

    func stopClip(_ id: String) {
        clipPlayers.stop(id)
        clipsPlaying.remove(id)
    }

    func pauseClip(_ id: String) { clipPlayers.pause(id) }
    func resumeClip(_ id: String) { clipPlayers.resume(id); startClipTimer() }
    func seekClip(_ id: String, to seconds: Double) { clipPlayers.seek(id, seconds) }

    func stopAllClips() {
        for id in clipsPlaying { clipPlayers.stop(id) }
        clipsPlaying = []
    }

    func startClipTimer() {
        guard clipTimer == nil else { return }
        clipTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard let self else { return }
                self.clipPlayers.tidy()
                let playing = Set(self.config.clips.map(\.id).filter { self.clipPlayers.isPlaying($0) })
                if playing != self.clipsPlaying { self.clipsPlaying = playing }
                if playing.isEmpty {
                    self.clipTimer = nil
                    self.reconcile()
                    return
                }
            }
        }
    }
}
