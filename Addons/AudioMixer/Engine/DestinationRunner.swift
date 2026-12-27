//
//  DestinationRunner.swift
//  Cutout
//
//  Runs one `RenderGraph` against the real hardware. Core Audio is asked for a private aggregate
//  device made of the output (which keeps the time), any input devices that are sources, and a
//  tap for each app. The taps mute their apps only while this is running, so an app is heard as
//  normal if Cutout stops, crashes or quits.
//

import CoreAudio
import Foundation
import os

nonisolated struct RunnerStats: Equatable {
    var cycles = 0
    var frames = 0
    /// How much of each buffer's time the processing took, 0 to 1 and beyond if it fell behind.
    var load: Float = 0
    var peakLoad: Float = 0
    var underruns = 0
    var lastBufferFrames = 0
}

nonisolated struct SourceFeed {
    let endpoint: String
    /// For an app: the processes whose sound to take.
    var processes: [AudioObjectID] = []
    /// For a microphone or other input.
    var inputUID: String?
    /// For a clip or a network stream.
    var pull: AudioPullSource?
    /// For "everything else", the apps that are handled elsewhere.
    var excluded: [AudioObjectID]?
}

nonisolated final class DestinationRunner: @unchecked Sendable {
    let graph: RenderGraph
    let deviceUID: String
    let sampleRate: Double
    private(set) var feeds: [SourceFeed] = []

    private var tapIDs: [AudioObjectID] = []
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "com.swondi.cutout.audio-runner", qos: .userInteractive)
    private let statsLock = OSAllocatedUnfairLock(initialState: RunnerStats())

    // Audio thread.
    private var scratch: [SampleBuffer] = []
    private var masterScratch = SampleBuffer(frames: RenderGraph.maxFrames)
    private var mapping: [Source] = []
    private var tapCount = 0
    private var expectedTime: Float64 = -1
    private let clock = HostClock()

    private enum Source {
        case tap(Int)
        case input(buffer: Int)
        case pull(AudioPullSource)
        case none
    }

    init(graph: RenderGraph, deviceUID: String, sampleRate: Double) {
        self.graph = graph
        self.deviceUID = deviceUID
        self.sampleRate = sampleRate
    }

    var stats: RunnerStats { statsLock.withLock { $0 } }
    func resetStats() { statsLock.withLock { $0 = RunnerStats() } }
    var isRunning: Bool { procID != nil }

    /// Call from one serial place. Returns an error text, or nil when it is running.
    func start(feeds: [SourceFeed], muting: Bool, name: String) -> String? {
        stop()
        self.feeds = feeds

        var members = [deviceUID]
        var inputBases: [String: Int] = [:]
        var taps: [[String: Any]] = []
        mapping = []
        tapCount = 0

        // The graph's sources and the feeds are in the same order.
        guard feeds.count == graph.sources.count else { return "The graph and its sources don't match." }
        var tapIndex = 0
        for feed in feeds {
            if let uid = feed.inputUID {
                if !members.contains(uid) { members.append(uid) }
                mapping.append(.input(buffer: -1))
                inputBases[feed.endpoint] = members.firstIndex(of: uid)!
            } else if let pull = feed.pull {
                mapping.append(.pull(pull))
            } else if !feed.processes.isEmpty || feed.excluded != nil {
                let description: CATapDescription
                if let excluded = feed.excluded {
                    description = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
                } else {
                    description = CATapDescription(stereoMixdownOfProcesses: feed.processes)
                }
                description.uuid = UUID()
                description.name = "Cutout " + name
                description.isPrivate = true
                description.muteBehavior = muting ? .mutedWhenTapped : .unmuted
                var tap = AudioObjectID(kAudioObjectUnknown)
                guard AudioHardwareCreateProcessTap(description, &tap) == noErr else {
                    stop()
                    return "An app's sound couldn't be tapped."
                }
                tapIDs.append(tap)
                taps.append([kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true])
                mapping.append(.tap(tapIndex))
                tapIndex += 1
            } else {
                mapping.append(.none)
            }
        }
        tapCount = tapIndex

        // Where each input device's first stream falls: after the streams of the devices before it.
        var streamOffsets: [Int] = []
        var running = 0
        for uid in members {
            streamOffsets.append(running)
            if let device = AudioDevices.device(uid: uid) { running += AudioDevices.streamCount(device, scope: kAudioObjectPropertyScopeInput) }
        }
        for (index, feed) in feeds.enumerated() where feed.inputUID != nil {
            if let memberIndex = inputBases[feed.endpoint] { mapping[index] = .input(buffer: streamOffsets[memberIndex]) }
        }

        let uid = "com.swondi.cutout.run." + UUID().uuidString
        var description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Cutout " + name,
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: deviceUID,
            kAudioAggregateDeviceSubDeviceListKey: members.map { member in
                [kAudioSubDeviceUIDKey: member, kAudioSubDeviceDriftCompensationKey: member == deviceUID ? 0 : 1] as [String: Any]
            }
        ]
        if !taps.isEmpty { description[kAudioAggregateDeviceTapListKey] = taps }

        guard AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregateID) == noErr else {
            stop()
            return "The output couldn't be opened."
        }

        scratch = feeds.map { _ in SampleBuffer(frames: RenderGraph.maxFrames) }
        expectedTime = -1
        resetStats()

        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, queue) { [unowned self] now, input, inputTime, output, _ in
            self.cycle(input: input, output: output, time: inputTime)
        }
        guard status == noErr, let proc else {
            stop()
            return "The audio engine couldn't start."
        }
        procID = proc
        if !muting || tapCount > 0 { keepOnlyWantedStreams(proc) }
        guard AudioDeviceStart(aggregateID, proc) == noErr else {
            stop()
            return "The audio engine couldn't start."
        }
        return nil
    }

    func stop() {
        if aggregateID != AudioObjectID(kAudioObjectUnknown) {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        procID = nil
        for tap in tapIDs { AudioHardwareDestroyProcessTap(tap) }
        tapIDs = []
    }

    /// An output such as a USB headset also has a microphone, which would otherwise be opened with
    /// it. Streams that aren't a source stay off, so the microphone indicator only lights for a
    /// microphone that was chosen.
    private func keepOnlyWantedStreams(_ proc: AudioDeviceIOProcID) {
        var address = AudioDevices.address(kAudioDevicePropertyIOProcStreamUsage, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(aggregateID, &address, 0, nil, &size) == noErr, size > 0 else { return }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(proc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        guard AudioObjectGetPropertyData(aggregateID, &address, 0, nil, &size, raw) == noErr else { return }

        let usage = raw.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
        let count = Int(usage.pointee.mNumberStreams)
        let offset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!
        let streams = (raw + offset).assumingMemoryBound(to: UInt32.self)
        var wanted = Set<Int>()
        for index in (count - tapCount)..<count where tapCount > 0 { wanted.insert(index) }
        for case .input(let buffer) in mapping where buffer >= 0 { wanted.insert(buffer) }
        for index in 0..<count { streams[index] = wanted.contains(index) ? 1 : 0 }
        AudioObjectSetPropertyData(aggregateID, &address, 0, nil, size, raw)
    }

    // MARK: The audio thread

    private func cycle(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>, time: UnsafePointer<AudioTimeStamp>) {
        let started = clock.now()
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))

        var frames = 0
        if let first = outputs.first, first.mNumberChannels > 0 {
            frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * Int(first.mNumberChannels))
        } else if let first = inputs.first, first.mNumberChannels > 0 {
            frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * Int(first.mNumberChannels))
        }
        for buffer in outputs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
        guard frames > 0 else { return }

        let tapBase = max(inputs.count - tapCount, 0)
        graph.render(frames: frames, input: { index in
            guard index < mapping.count else { return nil }
            switch mapping[index] {
            case .tap(let k):
                let bufferIndex = tapBase + k
                guard bufferIndex < inputs.count else { return nil }
                return stereo(inputs[bufferIndex], frames: frames, into: scratch[index])
            case .input(let bufferIndex):
                guard bufferIndex >= 0, bufferIndex < tapBase else { return nil }
                return stereo(inputs[bufferIndex], frames: frames, into: scratch[index])
            case .pull(let source):
                let target = scratch[index]
                return source.pull(into: target.p, frames: min(frames, target.frames)) ? UnsafePointer(target.p) : nil
            case .none:
                return nil
            }
        }, output: graph.playsSound ? masterScratch.p : nil)

        if graph.playsSound { distribute(masterScratch.p, frames: frames, to: outputs) }

        let elapsed = clock.seconds(since: started)
        let budget = Double(frames) / sampleRate
        let discontinuity = expectedTime >= 0 && abs(time.pointee.mSampleTime - expectedTime) > Double(frames) * 0.5
        expectedTime = time.pointee.mSampleTime + Double(frames)
        let load = Float(elapsed / budget)
        _ = statsLock.withLockIfAvailable { stats in
            stats.cycles += 1
            stats.frames += frames
            stats.lastBufferFrames = frames
            stats.load += (load - stats.load) * 0.1
            stats.peakLoad = max(stats.peakLoad, load)
            if discontinuity || load > 1 { stats.underruns += 1 }
        }
    }

    /// The first two channels of the first stream's worth of a buffer, as stereo.
    @inline(__always)
    private func stereo(_ buffer: AudioBuffer, frames: Int, into scratch: SampleBuffer) -> UnsafePointer<Float>? {
        let channels = Int(buffer.mNumberChannels)
        guard channels > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return nil }
        let available = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
        let count = min(frames, available, scratch.frames)
        if channels == 2 && count == frames { return UnsafePointer(data) }
        let out = scratch.p
        for i in 0..<count {
            let l = data[i * channels]
            out[2 * i] = l
            out[2 * i + 1] = channels > 1 ? data[i * channels + 1] : l
        }
        if count < frames { memset(out + count * 2, 0, (frames - count) * 2 * MemoryLayout<Float>.size) }
        return UnsafePointer(out)
    }

    /// Left and right go to the first two channels. A single speaker gets both.
    private func distribute(_ mix: UnsafePointer<Float>, frames: Int, to outputs: UnsafeMutableAudioBufferListPointer) {
        let totalChannels = outputs.reduce(0) { $0 + Int($1.mNumberChannels) }
        var channel = 0
        for buffer in outputs {
            let channels = Int(buffer.mNumberChannels)
            defer { channel += channels }
            guard channels > 0, let target = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = min(frames, Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels))
            for offset in 0..<channels where channel + offset < 2 {
                let side = channel + offset
                for i in 0..<count {
                    target[i * channels + offset] = totalChannels == 1 ? (mix[2 * i] + mix[2 * i + 1]) * 0.5 : mix[2 * i + side]
                }
            }
        }
    }
}

/// Reads the host clock without allocating.
nonisolated final class HostClock {
    private var timebase = mach_timebase_info_data_t()
    init() { mach_timebase_info(&timebase) }
    func now() -> UInt64 { mach_absolute_time() }
    func seconds(since start: UInt64) -> Double {
        Double(mach_absolute_time() - start) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }
}
