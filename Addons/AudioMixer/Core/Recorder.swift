//
//  Recorder.swift
//  Cutout
//
//  Recording and playing back. The audio thread only copies frames into a ring buffer (a
//  `RecordTap`); another thread empties the ring into a file or a replay buffer, so a slow disk
//  can never make the sound stutter.
//

import AVFoundation
import Foundation
import os

nonisolated enum RecordingFormat: String, Codable, CaseIterable, Identifiable {
    case wav, flac, alac, aac, opus

    var id: String { rawValue }
    var title: String {
        switch self {
        case .wav: return "WAV (24-bit)"
        case .flac: return "FLAC"
        case .alac: return "Apple Lossless (ALAC)"
        case .aac: return "AAC"
        case .opus: return "Opus"
        }
    }
    var fileExtension: String {
        switch self {
        case .wav: return "wav"
        case .flac: return "flac"
        case .alac, .aac: return "m4a"
        case .opus: return "caf"
        }
    }

    func settings(sampleRate: Double, channels: Int = 2) -> [String: Any] {
        var settings: [String: Any] = [AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels]
        switch self {
        case .wav:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 24
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = false
            settings[AVLinearPCMIsNonInterleaved] = false
        case .flac:
            settings[AVFormatIDKey] = kAudioFormatFLAC
            settings[AVLinearPCMBitDepthKey] = 24
        case .alac:
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            settings[AVEncoderBitDepthHintKey] = 24
        case .aac:
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = 192_000
        case .opus:
            settings[AVFormatIDKey] = kAudioFormatOpus
            settings[AVEncoderBitRateKey] = 128_000
        }
        return settings
    }
}

// MARK: - The ring

/// Stereo frames from the audio thread to a writer. One producer, one consumer.
nonisolated final class RecordTap {
    private let ring: UnsafeMutablePointer<Float>
    let capacity: Int
    private let indices = OSAllocatedUnfairLock<(write: Int, read: Int)>(initialState: (0, 0))
    private let enabled = OSAllocatedUnfairLock<Bool>(initialState: true)
    private(set) var dropped = 0

    /// About ten seconds, which is far more than the writer ever falls behind.
    init(capacityFrames: Int = 1 << 19) {
        capacity = capacityFrames
        ring = .allocate(capacity: capacity * 2)
        ring.initialize(repeating: 0, count: capacity * 2)
    }

    deinit { ring.deallocate() }

    func stop() { enabled.withLock { $0 = false } }

    /// Audio thread.
    func write(_ p: UnsafePointer<Float>, frames: Int) {
        guard let state = indices.withLockIfAvailable({ $0 }) else { dropped += frames; return }
        guard enabled.withLockIfAvailable({ $0 }) ?? false else { return }
        let free = capacity - (state.write - state.read)
        guard frames <= free else { dropped += frames; return }

        let start = state.write % capacity
        let first = min(frames, capacity - start)
        memcpy(ring + start * 2, p, first * 2 * MemoryLayout<Float>.size)
        if first < frames { memcpy(ring, p + first * 2, (frames - first) * 2 * MemoryLayout<Float>.size) }
        _ = indices.withLockIfAvailable { $0.write = state.write + frames }
    }

    /// Writer thread: takes what has arrived, as stereo frames.
    func read(into destination: UnsafeMutablePointer<Float>, maxFrames: Int) -> Int {
        let state = indices.withLock { $0 }
        let available = min(state.write - state.read, maxFrames)
        guard available > 0 else { return 0 }
        let start = state.read % capacity
        let first = min(available, capacity - start)
        memcpy(destination, ring + start * 2, first * 2 * MemoryLayout<Float>.size)
        if first < available { memcpy(destination + first * 2, ring, (available - first) * 2 * MemoryLayout<Float>.size) }
        indices.withLock { $0.read = state.read + available }
        return available
    }

    var pending: Int { indices.withLock { $0.write - $0.read } }
}

// MARK: - Files

/// Writes a tap's frames to a file until it is stopped.
nonisolated final class FileRecording {
    let url: URL
    let tap: RecordTap
    let format: RecordingFormat
    private var file: AVAudioFile?
    private let processingFormat: AVAudioFormat
    private let queue = DispatchQueue(label: "com.swondi.cutout.audio-record", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 16384 * 2)
    private let buffer: AVAudioPCMBuffer
    private let frameCount = OSAllocatedUnfairLock<Int>(initialState: 0)
    private let sampleRate: Double

    init?(url: URL, format: RecordingFormat, sampleRate: Double, tap: RecordTap) {
        guard let file = try? AVAudioFile(forWriting: url, settings: format.settings(sampleRate: sampleRate),
                                          commonFormat: .pcmFormatFloat32, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16384) else { return nil }
        self.url = url
        self.tap = tap
        self.format = format
        self.file = file
        self.processingFormat = file.processingFormat
        self.buffer = buffer
        self.sampleRate = sampleRate
        scratch.initialize(repeating: 0, count: 16384 * 2)

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler { [weak self] in self?.drain() }
        timer.resume()
        self.timer = timer
    }

    deinit { scratch.deallocate() }

    var duration: Double { Double(frameCount.withLock { $0 }) / sampleRate }

    private func drain() {
        while true {
            let count = tap.read(into: scratch, maxFrames: 16384)
            if count == 0 { return }
            buffer.frameLength = AVAudioFrameCount(count)
            guard let channels = buffer.floatChannelData else { return }
            for i in 0..<count {
                channels[0][i] = scratch[2 * i]
                channels[1][i] = scratch[2 * i + 1]
            }
            do { try file?.write(from: buffer) } catch { return }
            frameCount.withLock { $0 += count }
        }
    }

    /// Writes what is left and closes the file.
    func finish() {
        tap.stop()
        timer?.cancel()
        timer = nil
        queue.sync {
            drain()
            // An AVAudioFile is only finished when it is released.
            file = nil
        }
    }
}

// MARK: - Replay buffer

/// Keeps the last stretch of sound in memory, so it can be saved after it has happened.
nonisolated final class ReplayBuffer {
    let tap: RecordTap
    let seconds: Int
    private let ring: UnsafeMutablePointer<Float>
    private let capacity: Int
    private var written = 0
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.swondi.cutout.audio-replay", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 16384 * 2)
    let sampleRate: Double

    init(seconds: Int, sampleRate: Double, tap: RecordTap) {
        self.seconds = seconds
        self.sampleRate = sampleRate
        self.tap = tap
        capacity = Int(sampleRate) * seconds
        ring = .allocate(capacity: capacity * 2)
        ring.initialize(repeating: 0, count: capacity * 2)
        scratch.initialize(repeating: 0, count: 16384 * 2)

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler { [weak self] in self?.drain() }
        timer.resume()
        self.timer = timer
    }

    deinit { ring.deallocate(); scratch.deallocate() }

    private func drain() {
        while true {
            let count = tap.read(into: scratch, maxFrames: 16384)
            if count == 0 { return }
            lock.lock()
            for i in 0..<count {
                let index = (written + i) % capacity
                ring[2 * index] = scratch[2 * i]
                ring[2 * index + 1] = scratch[2 * i + 1]
            }
            written += count
            lock.unlock()
        }
    }

    func stop() { tap.stop(); timer?.cancel(); timer = nil }

    /// How much sound is held right now, in seconds.
    var bufferedSeconds: Double { lock.lock(); defer { lock.unlock() }; return Double(min(written, capacity)) / sampleRate }

    /// The last `seconds` (or what there is of them), oldest first.
    func snapshot(seconds wanted: Double? = nil) -> (frames: Int, data: [Float]) {
        queue.sync { drain() }
        lock.lock()
        defer { lock.unlock() }
        let have = min(written, capacity)
        let count = min(have, Int((wanted ?? Double(seconds)) * sampleRate))
        var out = [Float](repeating: 0, count: count * 2)
        let start = written - count
        for i in 0..<count {
            let index = (start + i) % capacity
            out[2 * i] = ring[2 * index]
            out[2 * i + 1] = ring[2 * index + 1]
        }
        return (count, out)
    }

    /// Saves the last stretch as a file.
    func save(to url: URL, format: RecordingFormat, seconds wanted: Double? = nil) -> Bool {
        let (frames, data) = snapshot(seconds: wanted)
        return AudioExporter.write(interleaved: data, frames: frames, sampleRate: sampleRate, to: url, format: format)
    }
}

// MARK: - Export and trim

nonisolated enum AudioExporter {
    static func write(interleaved data: [Float], frames: Int, sampleRate: Double, to url: URL, format: RecordingFormat) -> Bool {
        guard frames > 0,
              let file = try? AVAudioFile(forWriting: url, settings: format.settings(sampleRate: sampleRate),
                                          commonFormat: .pcmFormatFloat32, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16384),
              let channels = buffer.floatChannelData else { return false }
        var done = 0
        while done < frames {
            let n = min(16384, frames - done)
            for i in 0..<n {
                channels[0][i] = data[2 * (done + i)]
                channels[1][i] = data[2 * (done + i) + 1]
            }
            buffer.frameLength = AVAudioFrameCount(n)
            do { try file.write(from: buffer) } catch { return false }
            done += n
        }
        return true
    }

    /// Copies part of a file, or all of it, into another format.
    static func export(_ source: URL, from start: Double = 0, to end: Double? = nil, destination: URL, format: RecordingFormat) -> Bool {
        guard let samples = AudioFileLoader.read(source, sampleRate: nil) else { return false }
        let rate = samples.sampleRate
        let first = min(max(Int(start * rate), 0), samples.frames)
        let last = min(end.map { Int($0 * rate) } ?? samples.frames, samples.frames)
        guard last > first else { return false }
        var interleaved = [Float](repeating: 0, count: (last - first) * 2)
        for i in first..<last {
            interleaved[2 * (i - first)] = samples.left[i]
            interleaved[2 * (i - first) + 1] = samples.right[i]
        }
        return write(interleaved: interleaved, frames: last - first, sampleRate: rate, to: destination, format: format)
    }
}

// MARK: - Playing files as sources

/// How a clip is played: which part, how it fades in and out, and how fast.
nonisolated struct PlaybackShape: Equatable {
    var start = 0.0
    /// Zero plays to the end of the file.
    var end = 0.0
    var fadeIn = 0.0
    var fadeOut = 0.0
    /// 1 is as recorded. Speed and pitch move together, like a tape.
    var speed = 1.0
}

/// A decoded file that plays into the graph as a source: a soundboard clip or a recording.
nonisolated final class FilePlayer {
    private let left: [Float]
    private let right: [Float]
    private let lock = OSAllocatedUnfairLock<State>(initialState: State())
    let duration: Double
    let sampleRate: Double

    struct State {
        var position = 0.0          // in frames
        var playing = false
        var loop = false
        var generation = 0          // bumped by anything that isn't the audio thread
        var shape = PlaybackShape()
    }

    /// Up to twenty minutes is held in memory.
    init?(url: URL, sampleRate: Double) {
        guard let samples = AudioFileLoader.read(url, sampleRate: sampleRate, maxFrames: Int(sampleRate) * 60 * 20) else { return nil }
        left = samples.left
        right = samples.right
        self.sampleRate = sampleRate
        duration = samples.duration
    }

    /// Stands in for a file that couldn't be read, so the clip is simply silent.
    init(silence sampleRate: Double) {
        left = []; right = []
        self.sampleRate = sampleRate
        duration = 0
    }

    var frames: Int { left.count }
    /// Where playback is in the file, in seconds.
    var position: Double { lock.withLock { $0.position } / sampleRate }
    var isPlaying: Bool { lock.withLock { $0.playing } }
    var shape: PlaybackShape { lock.withLock { $0.shape } }

    func setShape(_ shape: PlaybackShape) { lock.withLock { $0.shape = shape; $0.generation += 1 } }

    /// Reduced to `count` loudest-sample columns for drawing.
    func waveform(columns count: Int) -> [Float] {
        guard frames > 0, count > 0 else { return [] }
        let per = max(frames / count, 1)
        return (0..<count).map { column in
            let from = min(column * per, frames - 1), to = min(from + per, frames)
            var peak: Float = 0
            for i in from..<to { peak = max(peak, abs(left[i]), abs(right[i])) }
            return peak
        }
    }

    private func clampedStart(_ seconds: Double, _ shape: PlaybackShape) -> Double {
        min(max(seconds * sampleRate, 0), Double(max(frames - 1, 0)))
    }

    /// `from` is in seconds of the file; by default the clip starts where its trim does.
    func play(loop: Bool, from seconds: Double? = nil) {
        lock.withLock {
            $0.position = clampedStart(seconds ?? $0.shape.start, $0.shape)
            $0.playing = true
            $0.loop = loop
            $0.generation += 1
        }
    }
    func stop() { lock.withLock { $0.playing = false; $0.position = 0; $0.generation += 1 } }
    func pause() { lock.withLock { $0.playing = false; $0.generation += 1 } }
    func resume() { lock.withLock { $0.playing = true; $0.generation += 1 } }
    func setLoop(_ loop: Bool) { lock.withLock { $0.loop = loop; $0.generation += 1 } }
    func seek(_ seconds: Double) { lock.withLock { $0.position = clampedStart(seconds, $0.shape); $0.generation += 1 } }

    /// Audio thread. Fills `frames` stereo frames, with silence once it has finished. Returns
    /// false if nothing was playing.
    func render(into out: UnsafeMutablePointer<Float>, frames count: Int) -> Bool {
        guard var state = lock.withLockIfAvailable({ $0 }), state.playing else { return false }
        let generation = state.generation
        let total = Double(left.count)
        let shape = state.shape
        let startFrame = min(max(shape.start * sampleRate, 0), max(total - 1, 0))
        let endFrame = shape.end > shape.start ? min(shape.end * sampleRate, total) : total
        let fadeIn = max(shape.fadeIn * sampleRate, 0), fadeOut = max(shape.fadeOut * sampleRate, 0)
        let step = min(max(shape.speed, 0.25), 4)
        var written = 0
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                while written < count {
                    if state.position >= endFrame - 1 {
                        if state.loop && endFrame > startFrame + 1 { state.position = startFrame } else { state.playing = false; break }
                    }
                    let whole = Int(state.position)
                    let fraction = Float(state.position - Double(whole))
                    let next = min(whole + 1, l.count - 1)
                    var sampleL = l[whole] + (l[next] - l[whole]) * fraction
                    var sampleR = r[whole] + (r[next] - r[whole]) * fraction
                    var gain: Float = 1
                    if fadeIn > 0 { gain = Float(min((state.position - startFrame) / fadeIn, 1)) }
                    if fadeOut > 0 { gain = min(gain, Float(min((endFrame - state.position) / fadeOut, 1))) }
                    gain = max(gain, 0)
                    sampleL *= gain; sampleR *= gain
                    out[2 * written] = sampleL
                    out[2 * written + 1] = sampleR
                    written += 1
                    state.position += step
                }
            }
        }
        if written < count { memset(out + written * 2, 0, (count - written) * 2 * MemoryLayout<Float>.size) }
        // A change made elsewhere while this ran wins.
        _ = lock.withLockIfAvailable {
            if $0.generation == generation { $0.position = state.position; $0.playing = state.playing }
        }
        return true
    }
}

/// Anything that can fill a buffer of stereo frames on the audio thread: a clip, a network stream.
nonisolated protocol AudioPullSource: AnyObject {
    /// Returns false if there is nothing to hear right now.
    func pull(into out: UnsafeMutablePointer<Float>, frames: Int) -> Bool
}

extension FilePlayer: AudioPullSource {
    func pull(into out: UnsafeMutablePointer<Float>, frames: Int) -> Bool { render(into: out, frames: frames) }
}
