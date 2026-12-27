//
//  RenderGraph.swift
//  Cutout
//
//  What runs for one output device: the sources that reach it, the buses they are mixed on, the
//  cables between them (each with a level, a delay, a channel map and effects) and the device's own
//  last stage. It is built from a `DestinationPlan` and then only changes in its numbers: the
//  shape of the graph is replaced as a whole when the plan changes.
//
//  `render` is called on the audio thread and does not allocate or wait for the main thread.
//

import Accelerate
import Foundation
import os

/// A stereo buffer of Floats, interleaved.
nonisolated final class SampleBuffer {
    let p: UnsafeMutablePointer<Float>
    let frames: Int

    init(frames: Int) {
        self.frames = frames
        p = .allocate(capacity: frames * 2)
        p.initialize(repeating: 0, count: frames * 2)
    }
    deinit { p.deallocate() }

    func clear(_ count: Int) { memset(p, 0, count * 2 * MemoryLayout<Float>.size) }
    func copy(from source: UnsafePointer<Float>, _ count: Int) { memcpy(p, source, count * 2 * MemoryLayout<Float>.size) }
    func add(_ source: UnsafePointer<Float>, _ count: Int) { vDSP_vadd(p, 1, source, 1, p, 1, vDSP_Length(count * 2)) }
}

/// A list of effects, changed from the main thread and run from the audio thread.
nonisolated final class EffectChain {
    private let sampleRate: Float
    private let lock = OSAllocatedUnfairLock<[Effect]>(initialState: [])
    private var lastSeen: [Effect] = []
    private var specs: [EffectSpec] = []
    private var instances: [UUID: Effect] = [:]
    private let sidechain: (String) -> (() -> Float)

    init(sampleRate: Float, sidechain: @escaping (String) -> (() -> Float)) {
        self.sampleRate = sampleRate
        self.sidechain = sidechain
    }

    /// Main thread. Numbers change in place; anything else makes a new effect.
    func set(_ new: [EffectSpec]) {
        guard new != specs else { return }
        var kept: [UUID: Effect] = [:]
        var chain: [Effect] = []
        for spec in new {
            let old = specs.first { $0.id == spec.id }
            if let old, old.sameShape(as: spec), let effect = instances[spec.id] {
                effect.set(values: spec.paddedValues)
                effect.bypass = spec.bypass
                kept[spec.id] = effect
                chain.append(effect)
            } else if let effect = EffectFactory.make(spec, sampleRate: sampleRate) {
                if spec.kind == .ducker, let source = spec.text["sidechain"] { effect.sidechain = sidechain(source) }
                kept[spec.id] = effect
                chain.append(effect)
            }
        }
        specs = new
        instances = kept
        lock.withLock { $0 = chain }
    }

    var isEmpty: Bool { specs.isEmpty }
    func readout(_ id: UUID) -> Float { instances[id]?.readout ?? 0 }
    var latency: Int { instances.values.reduce(0) { $0 + ($1.bypass ? 0 : $1.latency) } }

    /// Audio thread.
    func process(_ p: UnsafeMutablePointer<Float>, frames: Int) {
        if let chain = lock.withLockIfAvailable({ $0 }) { lastSeen = chain }
        for effect in lastSeen { effect.process(p, frames: frames) }
    }
}

/// A level, balance, pan and effects, ending in a meter: what a source, a bus and a device each have.
nonisolated final class ChannelDSP {
    let endpoint: String
    let meter: LevelMeter
    let chain: EffectChain
    var preRecorder: RecordTap?
    var postRecorder: RecordTap?
    /// A second listener after the channel (the replay buffer), so a recording doesn't take its place.
    var extraRecorder: RecordTap?

    private var gainL: Float = 1, gainR: Float = 1, pan: Float = 0
    private var mono = false
    private var rampL: Float = -1, rampR: Float = -1

    init(endpoint: String, sampleRate: Float, sidechain: @escaping (String) -> (() -> Float)) {
        self.endpoint = endpoint
        meter = LevelMeter(sampleRate: sampleRate)
        chain = EffectChain(sampleRate: sampleRate, sidechain: sidechain)
    }

    func apply(_ settings: ChannelSettings, silenced: Bool) {
        let gains = settings.gains(silenced: silenced)
        gainL = gains.left
        gainR = gains.right
        pan = Float(settings.pan)
        mono = settings.mono
        chain.set(settings.effects)
    }

    func process(_ p: UnsafeMutablePointer<Float>, frames: Int) {
        preRecorder?.write(p, frames: frames)
        if mono {
            for i in 0..<frames {
                let m = (p[2 * i] + p[2 * i + 1]) * 0.5
                p[2 * i] = m
                p[2 * i + 1] = m
            }
        }
        if pan != 0 {
            // Folds one side into the other, so panning moves the image without losing any of it.
            let toRight = max(pan, 0), toLeft = max(-pan, 0)
            for i in 0..<frames {
                let l = p[2 * i], r = p[2 * i + 1]
                p[2 * i] = l * (1 - toRight) + r * toLeft
                p[2 * i + 1] = r * (1 - toLeft) + l * toRight
            }
        }
        chain.process(p, frames: frames)

        let startL = rampL < 0 ? gainL : rampL, startR = rampR < 0 ? gainR : rampR
        rampL = gainL
        rampR = gainR
        if startL == gainL && startR == gainR {
            if gainL != 1 || gainR != 1 {
                for i in 0..<frames {
                    p[2 * i] *= gainL
                    p[2 * i + 1] *= gainR
                }
            }
        } else {
            let stepL = (gainL - startL) / Float(frames), stepR = (gainR - startR) / Float(frames)
            for i in 0..<frames {
                p[2 * i] *= startL + stepL * Float(i + 1)
                p[2 * i + 1] *= startR + stepR * Float(i + 1)
            }
        }
        meter.process(p, frames: frames)
        postRecorder?.write(p, frames: frames)
        extraRecorder?.write(p, frames: frames)
    }
}

/// A cable: gain, a channel map, a delay and effects.
nonisolated final class EdgeDSP {
    let id: UUID
    let from: String
    let to: String
    let chain: EffectChain
    private let delay: StereoDelayLine
    private let sampleRate: Float
    private var gain: Float = 1
    private var map = ChannelMap.stereo
    private var delayFrames = 0
    private var rampGain: Float = -1

    init(connection: Connection, sampleRate: Float, sidechain: @escaping (String) -> (() -> Float)) {
        id = connection.id
        from = connection.from
        to = connection.to
        self.sampleRate = sampleRate
        chain = EffectChain(sampleRate: sampleRate, sidechain: sidechain)
        delay = StereoDelayLine(maxFrames: Int(sampleRate * 1.05))
        apply(connection)
    }

    func apply(_ connection: Connection) {
        gain = connection.gain
        map = connection.map
        delayFrames = min(Int(connection.delayMs * 0.001 * Double(sampleRate)), delay.maxFrames - 1)
        chain.set(connection.effects)
    }

    var latency: Int { delayFrames + chain.latency }

    func process(_ p: UnsafeMutablePointer<Float>, frames: Int) {
        switch map {
        case .stereo: break
        case .swapped:
            for i in 0..<frames { swap(&p[2 * i], &p[2 * i + 1]) }
        case .leftToBoth:
            for i in 0..<frames { p[2 * i + 1] = p[2 * i] }
        case .rightToBoth:
            for i in 0..<frames { p[2 * i] = p[2 * i + 1] }
        case .mono:
            for i in 0..<frames { let m = (p[2 * i] + p[2 * i + 1]) * 0.5; p[2 * i] = m; p[2 * i + 1] = m }
        case .leftOnly:
            for i in 0..<frames { p[2 * i + 1] = 0 }
        case .rightOnly:
            for i in 0..<frames { p[2 * i] = 0 }
        }
        if delayFrames > 0 {
            for i in 0..<frames {
                delay.push(p[2 * i], p[2 * i + 1])
                let (l, r) = delay.tap(delayFrames + 1)
                p[2 * i] = l
                p[2 * i + 1] = r
            }
        }
        chain.process(p, frames: frames)
        let start = rampGain < 0 ? gain : rampGain
        rampGain = gain
        if start == gain {
            if gain != 1 {
                var g = gain
                vDSP_vsmul(p, 1, &g, p, 1, vDSP_Length(frames * 2))
            }
        } else {
            let step = (gain - start) / Float(frames)
            for i in 0..<frames {
                let g = start + step * Float(i + 1)
                p[2 * i] *= g
                p[2 * i + 1] *= g
            }
        }
    }
}

/// Levels of every effect-less strip are cheap, but a ducker needs to hear another source's. This
/// is where it looks, by endpoint.
nonisolated final class MeterBank {
    private let lock = OSAllocatedUnfairLock<[String: LevelMeter]>(initialState: [:])

    func register(_ endpoint: String, _ meter: LevelMeter) { lock.withLock { $0[endpoint] = meter } }
    func unregister(_ endpoint: String, _ meter: LevelMeter) {
        lock.withLock { if $0[endpoint] === meter { $0[endpoint] = nil } }
    }
    func meter(_ endpoint: String) -> LevelMeter? { lock.withLock { $0[endpoint] } }

    /// A function that says how loud one endpoint was in its last buffer. For the audio thread.
    func level(of endpoint: String) -> () -> Float {
        var meter: LevelMeter?
        return { [weak self] in
            if meter == nil { meter = self?.meter(endpoint) }
            guard let levels = meter?.levels else { return 0 }
            return max(levels.peakL, levels.peakR)
        }
    }
}

nonisolated final class RenderGraph {
    static let maxFrames = 8192

    final class SourceNode {
        let endpoint: String
        let dsp: ChannelDSP
        let buffer = SampleBuffer(frames: RenderGraph.maxFrames)
        var edges: [EdgeNode] = []
        init(endpoint: String, dsp: ChannelDSP) { self.endpoint = endpoint; self.dsp = dsp }
    }

    final class BusNode {
        let endpoint: String
        let dsp: ChannelDSP
        let buffer = SampleBuffer(frames: RenderGraph.maxFrames)
        var edges: [EdgeNode] = []
        init(endpoint: String, dsp: ChannelDSP) { self.endpoint = endpoint; self.dsp = dsp }
    }

    final class EdgeNode {
        let dsp: EdgeDSP
        /// -1 is the device.
        let target: Int
        init(dsp: EdgeDSP, target: Int) { self.dsp = dsp; self.target = target }
    }

    let plan: DestinationPlan
    let sampleRate: Float
    private(set) var sources: [SourceNode] = []
    private(set) var buses: [BusNode] = []
    let master: ChannelDSP
    private let masterBuffer = SampleBuffer(frames: RenderGraph.maxFrames)
    private let scratch = SampleBuffer(frames: RenderGraph.maxFrames)
    private let bank: MeterBank

    /// `playsSound` is false for a graph that only listens (to meter or record a source that
    /// isn't being changed): nothing is written to the device.
    var playsSound = true

    init(plan: DestinationPlan, config: AudioConfig, sampleRate: Float, bank: MeterBank) {
        self.plan = plan
        self.sampleRate = sampleRate
        self.bank = bank
        let sidechain = { (endpoint: String) in bank.level(of: endpoint) }
        master = ChannelDSP(endpoint: Endpoint.device(plan.deviceUID), sampleRate: sampleRate, sidechain: sidechain)

        sources = plan.sources.map { SourceNode(endpoint: $0, dsp: ChannelDSP(endpoint: $0, sampleRate: sampleRate, sidechain: sidechain)) }
        buses = plan.buses.map { BusNode(endpoint: $0, dsp: ChannelDSP(endpoint: $0, sampleRate: sampleRate, sidechain: sidechain)) }

        for edge in plan.edges {
            let node = EdgeNode(dsp: EdgeDSP(connection: edge, sampleRate: sampleRate, sidechain: sidechain),
                                target: buses.firstIndex { $0.endpoint == edge.to } ?? -1)
            if let source = sources.first(where: { $0.endpoint == edge.from }) { source.edges.append(node) }
            else if let bus = buses.first(where: { $0.endpoint == edge.from }) { bus.edges.append(node) }
        }
        update(config)
        for node in sources { bank.register(node.endpoint, node.dsp.meter) }
        for node in buses { bank.register(node.endpoint, node.dsp.meter) }
        bank.register(master.endpoint, master.meter)
    }

    deinit {
        for node in sources { bank.unregister(node.endpoint, node.dsp.meter) }
        for node in buses { bank.unregister(node.endpoint, node.dsp.meter) }
        bank.unregister(master.endpoint, master.meter)
    }

    /// Main thread: new numbers for the same shape.
    func update(_ config: AudioConfig) {
        let soloSources = config.strips.contains { Endpoint.isSource($0.key) && $0.value.solo }
        let soloBuses = config.buses.contains { $0.settings.solo }
        for node in sources {
            let settings = config.strip(node.endpoint)
            node.dsp.apply(settings, silenced: soloSources && !settings.solo)
        }
        for node in buses {
            let settings = config.channel(node.endpoint)
            node.dsp.apply(settings, silenced: soloBuses && !settings.solo)
        }
        master.apply(config.device(plan.deviceUID).channel, silenced: false)

        let live = Dictionary(config.connections.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let planned = Dictionary(plan.edges.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for node in sources.flatMap(\.edges) + buses.flatMap(\.edges) {
            guard var connection = live[node.dsp.id] ?? planned[node.dsp.id] else { continue }
            // The plan decided where it goes.
            connection.to = node.dsp.to
            node.dsp.apply(connection)
        }
    }

    func channel(_ endpoint: String) -> ChannelDSP? {
        if endpoint == master.endpoint { return master }
        return sources.first { $0.endpoint == endpoint }?.dsp ?? buses.first { $0.endpoint == endpoint }?.dsp
    }

    /// The most frames of delay anything on the way adds, for the diagnostics.
    var latencyFrames: Int {
        let edges = sources.flatMap(\.edges) + buses.flatMap(\.edges)
        return (edges.map { $0.dsp.latency }.max() ?? 0) + master.chain.latency
    }

    /// Audio thread. `input` gives a source's stereo frames, or nil for silence. The mix goes to `output`.
    func render(frames total: Int, input: (Int) -> UnsafePointer<Float>?, output: UnsafeMutablePointer<Float>?) {
        var done = 0
        while done < total {
            let frames = min(total - done, Self.maxFrames)
            renderChunk(frames: frames, offset: done, input: input, output: output.map { $0 + done * 2 })
            done += frames
        }
    }

    private func renderChunk(frames: Int, offset: Int, input: (Int) -> UnsafePointer<Float>?, output: UnsafeMutablePointer<Float>?) {
        masterBuffer.clear(frames)
        for bus in buses { bus.buffer.clear(frames) }

        for (index, node) in sources.enumerated() {
            if let data = input(index) { node.buffer.copy(from: data + offset * 2, frames) } else { node.buffer.clear(frames) }
            node.dsp.process(node.buffer.p, frames: frames)
            for edge in node.edges { send(node.buffer, through: edge, frames: frames) }
        }
        for bus in buses {
            bus.dsp.process(bus.buffer.p, frames: frames)
            for edge in bus.edges { send(bus.buffer, through: edge, frames: frames) }
        }

        master.process(masterBuffer.p, frames: frames)
        if playsSound, let output { memcpy(output, masterBuffer.p, frames * 2 * MemoryLayout<Float>.size) }
    }

    private func send(_ buffer: SampleBuffer, through edge: EdgeNode, frames: Int) {
        scratch.copy(from: buffer.p, frames)
        edge.dsp.process(scratch.p, frames: frames)
        if edge.target >= 0 { buses[edge.target].buffer.add(scratch.p, frames) } else { masterBuffer.add(scratch.p, frames) }
    }
}
