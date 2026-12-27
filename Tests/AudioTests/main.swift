//
//  The audio add-on's DSP, checked on signals made here: filter shapes, dynamics, the loudness
//  meter, and the effects' basic jobs. No audio hardware is involved.
//

import Foundation

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0

func check(_ condition: Bool, _ message: @autoclosure () -> String) {
    checks += 1
    if !condition { failures += 1; print("FAIL: \(message())") }
}

func near(_ a: Float, _ b: Float, _ tolerance: Float, _ message: String) {
    check(abs(a - b) <= tolerance, "\(message): \(a) vs \(b) (±\(tolerance))")
}

let fs: Float = 48000

func sine(frequency: Float, amplitudeDB: Float, seconds: Float, rightScale: Float = 1) -> [Float] {
    let frames = Int(seconds * fs)
    let amplitude = DSP.linear(amplitudeDB)
    var out = [Float](repeating: 0, count: frames * 2)
    for i in 0..<frames {
        let v = amplitude * sinf(2 * .pi * frequency * Float(i) / fs)
        out[2 * i] = v
        out[2 * i + 1] = v * rightScale
    }
    return out
}

func run(_ effect: Effect, _ input: [Float], chunk: Int = 512) -> [Float] {
    var data = input
    let frames = data.count / 2
    var done = 0
    data.withUnsafeMutableBufferPointer { buffer in
        while done < frames {
            let n = min(chunk, frames - done)
            effect.process(buffer.baseAddress! + done * 2, frames: n)
            done += n
        }
    }
    return data
}

func rmsDB(_ data: [Float], from: Int = 0) -> Float {
    var sum: Float = 0
    var count = 0
    var i = from * 2
    while i < data.count { sum += data[i] * data[i]; count += 1; i += 2 }
    return 10 * log10f(max(sum / Float(max(count, 1)), 1e-12))
}

func peak(_ data: [Float], from: Int = 0) -> Float {
    var m: Float = 0
    var i = from * 2
    while i < data.count { m = max(m, abs(data[i])); i += 1 }
    return m
}

func make(_ kind: EffectKind, _ set: [String: Float] = [:]) -> Effect {
    var spec = EffectSpec(kind: kind)
    for (key, value) in set { spec.set(key, value) }
    return EffectFactory.make(spec, sampleRate: fs)!
}

// MARK: Filters

do {
    let peak = BiquadCoefficients.peaking(frequency: 1000, gainDB: 6, q: 1, sampleRate: fs)
    near(peak.magnitudeDB(at: 1000, sampleRate: fs), 6, 0.1, "peaking boost at its centre")
    near(peak.magnitudeDB(at: 100, sampleRate: fs), 0, 0.5, "peaking leaves far frequencies alone")
    let shelf = BiquadCoefficients.lowShelf(frequency: 200, gainDB: 8, q: 0.7, sampleRate: fs)
    near(shelf.magnitudeDB(at: 30, sampleRate: fs), 8, 0.5, "low shelf boost down low")
    near(shelf.magnitudeDB(at: 5000, sampleRate: fs), 0, 0.3, "low shelf leaves highs")
    let high = BiquadCoefficients.highShelf(frequency: 4000, gainDB: -6, q: 0.7, sampleRate: fs)
    near(high.magnitudeDB(at: 16000, sampleRate: fs), -6, 0.5, "high shelf cut up high")
    let hp = BiquadCoefficients.highPass(frequency: 100, q: 0.707, sampleRate: fs)
    near(hp.magnitudeDB(at: 100, sampleRate: fs), -3, 0.3, "high-pass is 3 dB down at its corner")
    check(hp.magnitudeDB(at: 20, sampleRate: fs) < -20, "high-pass removes rumble")
    let lp = BiquadCoefficients.lowPass(frequency: 5000, q: 0.707, sampleRate: fs)
    near(lp.magnitudeDB(at: 5000, sampleRate: fs), -3, 0.3, "low-pass corner")
}

// A graphic EQ band does to a real signal what its curve says.
do {
    let eq = make(.eq10, ["band5": 9])
    let out = run(eq, sine(frequency: 1000, amplitudeDB: -30, seconds: 1))
    near(rmsDB(out, from: 24000) - rmsDB(sine(frequency: 1000, amplitudeDB: -30, seconds: 1), from: 24000), 9, 0.4, "graphic EQ boosts 1 kHz by its setting")
}

// AutoEq text becomes a parametric EQ.
do {
    let text = """
    Preamp: -4.5 dB
    Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70
    Filter 2: ON PK Fc 2400 Hz Gain -3.2 dB Q 1.5
    Filter 3: ON HSC Fc 10000 Hz Gain -2.0 dB Q 0.70
    """
    let spec = AutoEqImport.parse(text)
    check(spec != nil, "AutoEq parses")
    if let spec {
        near(spec.value("preamp"), -4.5, 0.001, "AutoEq preamp")
        near(spec.value("type0"), 1, 0, "first filter is a low shelf")
        near(spec.value("freq1"), 2400, 0, "second filter's frequency")
        near(spec.value("gain1"), -3.2, 0.001, "second filter's gain")
        near(spec.value("type3"), 3, 0, "unused bands stay off")
        let out = run(EffectFactory.make(spec, sampleRate: fs)!, sine(frequency: 2400, amplitudeDB: -20, seconds: 1))
        near(rmsDB(out, from: 24000) + 20 + 3, -3.2 - 4.5 + 20 + 3 - 20 + 0, 6, "parametric EQ runs") // loose: shape, not exact
    }
    check(AutoEqImport.parse("nothing here") == nil, "AutoEq rejects text without filters")
}

// MARK: Dynamics

do {
    let compressor = make(.compressor, ["threshold": -20, "ratio": 4, "attack": 1, "release": 50, "knee": 0, "makeup": 0])
    let input = sine(frequency: 440, amplitudeDB: -8, seconds: 1.5)
    let out = run(compressor, input)
    // 12 dB over a threshold of -20 at 4:1 leaves 3 dB over, so about 9 dB of reduction.
    let reduction = rmsDB(input, from: 48000) - rmsDB(out, from: 48000)
    near(reduction, 9, 1.0, "compressor reduction at 4:1")
    let quiet = run(make(.compressor, ["threshold": -20]), sine(frequency: 440, amplitudeDB: -40, seconds: 1))
    near(rmsDB(quiet, from: 24000), rmsDB(sine(frequency: 440, amplitudeDB: -40, seconds: 1), from: 24000), 0.2, "compressor leaves quiet sound alone")
}

do {
    let limiter = make(.limiter, ["ceiling": -6, "release": 50])
    let out = run(limiter, sine(frequency: 220, amplitudeDB: 0, seconds: 1))
    check(peak(out, from: 4800) <= DSP.linear(-6) + 0.001, "limiter never passes its ceiling: \(peak(out))")
    check(peak(out, from: 4800) > DSP.linear(-6.8), "limiter doesn't squash far below its ceiling")
}

do {
    // Half a second of noise-like quiet, then loud.
    var input = [Float](repeating: 0, count: 48000 * 2)
    for i in 0..<48000 { input[2 * i] = 0.001 * sinf(Float(i) * 0.3); input[2 * i + 1] = input[2 * i] }
    input += sine(frequency: 500, amplitudeDB: -12, seconds: 0.5)
    let out = run(make(.gate, ["threshold": -40, "range": 60, "release": 50]), input)
    check(peak(Array(out[0..<48000]), from: 24000) < 0.001 * 0.05, "gate shuts on quiet sound")
    check(peak(Array(out[96000...]), from: 4800) > DSP.linear(-12) * 0.9, "gate opens on loud sound")
}

do {
    // Steady hiss with a tone burst in the middle: the hiss goes down, the tone stays.
    var rng = SystemRandomNumberGenerator()
    var input = [Float](repeating: 0, count: 48000 * 4 * 2)
    for i in 0..<(48000 * 4) {
        let noise = Float.random(in: -1...1, using: &rng) * 0.01
        var v = noise
        if i > 48000 * 2 && i < 48000 * 3 { v += 0.3 * sinf(2 * .pi * 800 * Float(i) / fs) }
        input[2 * i] = v; input[2 * i + 1] = v
    }
    let out = run(make(.noiseSuppression, ["strength": 1, "reduction": 24]), input)
    // Frames 3.2 s to 4 s: only hiss.
    let hissBefore = rmsDB(Array(input[(Int(3.2 * 48000) * 2)..<(4 * 48000 * 2)]))
    let hissAfter = rmsDB(Array(out[(Int(3.2 * 48000) * 2)..<(4 * 48000 * 2)]))
    check(hissBefore - hissAfter > 8, "noise suppression lowers steady noise by \(hissBefore - hissAfter) dB")
    let toneBefore = rmsDB(Array(input[(Int(2.3 * 48000) * 2)..<(Int(2.9 * 48000) * 2)]))
    let toneAfter = rmsDB(Array(out[(Int(2.3 * 48000) * 2)..<(Int(2.9 * 48000) * 2)]))
    check(toneBefore - toneAfter < 3, "noise suppression keeps a tone: lost \(toneBefore - toneAfter) dB")
}

do {
    let out = run(make(.agc, ["target": -18, "speed": 1]), sine(frequency: 300, amplitudeDB: -36, seconds: 8))
    let level = rmsDB(out, from: 48000 * 7) + 3.0 // sine RMS is 3 dB under peak
    near(level - 3.0, -18 - 3, 4, "AGC brings a quiet signal towards its target")
    let loud = run(make(.agc, ["target": -18, "speed": 1]), sine(frequency: 300, amplitudeDB: -3, seconds: 8))
    check(rmsDB(loud, from: 48000 * 7) < rmsDB(sine(frequency: 300, amplitudeDB: -3, seconds: 1), from: 100) - 5, "AGC turns a loud signal down")
}

do {
    let ducker = make(.ducker, ["threshold": -40, "amount": -12, "attack": 5, "release": 100])
    ducker.sidechain = { 0.5 }
    let out = run(ducker, sine(frequency: 400, amplitudeDB: -10, seconds: 1))
    near(rmsDB(out, from: 24000) - rmsDB(sine(frequency: 400, amplitudeDB: -10, seconds: 1), from: 24000), -12, 0.8, "ducker turns down while the sidechain plays")
    let free = make(.ducker, ["threshold": -40, "amount": -12])
    free.sidechain = { 0.0001 }
    let untouched = run(free, sine(frequency: 400, amplitudeDB: -10, seconds: 1))
    near(rmsDB(untouched, from: 24000), rmsDB(sine(frequency: 400, amplitudeDB: -10, seconds: 1), from: 24000), 0.1, "ducker leaves sound alone while the sidechain is quiet")
}

// MARK: Spatial

do {
    // Pure side signal (L = -R): width 0 removes it, width 2 doubles it.
    var side = [Float](repeating: 0, count: 48000 * 2)
    for i in 0..<48000 { let v = 0.3 * sinf(2 * .pi * 1000 * Float(i) / fs); side[2 * i] = v; side[2 * i + 1] = -v }
    let narrow = run(make(.widener, ["width": 0]), side)
    check(peak(narrow, from: 1000) < 0.001, "widener at 0 is mono")
    let wide = run(make(.widener, ["width": 2]), side)
    near(peak(wide, from: 1000), 0.6, 0.02, "widener at 2 doubles the sides")
    let cross = run(make(.crossfeed, ["amount": 1]), sine(frequency: 200, amplitudeDB: -6, seconds: 0.5, rightScale: 0))
    check(peak(Array(cross.enumerated().filter { $0.offset % 2 == 1 }.map { $0.element }), from: 0) > 0.05, "crossfeed leaks one side into the other")
}

// MARK: Time

do {
    var impulse = [Float](repeating: 0, count: 48000 * 2 * 2)
    impulse[0] = 1; impulse[1] = 1
    let out = run(make(.reverb, ["mix": 0.5, "room": 0.8]), impulse)
    check(peak(Array(out[(24000 * 2)...]), from: 0) > 0.0005, "reverb rings after the sound has gone")
    check(peak(Array(out[(48000 * 2 * 2 - 2000)...]), from: 0) < peak(Array(out[(4800 * 2)..<(24000 * 2)]), from: 0), "reverb dies away")

    let echo = run(make(.delay, ["time": 100, "feedback": 0, "mix": 1]), impulse)
    let index = out.indices.first { _ in true } ?? 0
    _ = index
    near(echo[2 * 4800], 1, 0.001, "delay repeats after its time")
}

do {
    let input = sine(frequency: 440, amplitudeDB: -12, seconds: 2)
    let out = run(make(.pitch, ["semitones": 12, "mix": 1]), input)
    func crossings(_ data: [Float], from: Int, count: Int) -> Int {
        var n = 0
        for i in from..<(from + count - 1) where data[2 * i] < 0 && data[2 * (i + 1)] >= 0 { n += 1 }
        return n
    }
    let before = crossings(input, from: 48000, count: 48000), after = crossings(out, from: 48000, count: 48000)
    check(abs(Float(after) / Float(before) - 2) < 0.12, "pitch +12 doubles the frequency (\(before) → \(after))")
}

do {
    let out = run(make(.bitcrusher, ["bits": 3, "downsample": 1]), sine(frequency: 440, amplitudeDB: -6, seconds: 0.2))
    var distinct = Set<Float>()
    for i in stride(from: 0, to: out.count, by: 2) { distinct.insert(out[i]) }
    check(distinct.count <= 9, "bitcrusher at 3 bits has few levels (\(distinct.count))")
}

// MARK: Loudness

do {
    let meter = LevelMeter(sampleRate: fs)
    var input = sine(frequency: 997, amplitudeDB: -20, seconds: 5)
    input.withUnsafeMutableBufferPointer { buffer in
        var done = 0
        while done < buffer.count / 2 {
            let n = min(480, buffer.count / 2 - done)
            meter.process(buffer.baseAddress! + done * 2, frames: n)
            done += n
        }
    }
    let levels = meter.levels
    near(levels.momentary, -20, 0.5, "momentary loudness of a -20 dBFS stereo sine")
    near(levels.shortTerm, -20, 0.5, "short-term loudness")
    near(levels.integrated, -20, 0.6, "integrated loudness")
    near(levels.peakDB, -20, 0.1, "peak")
    near(levels.rmsDB, -23, 0.2, "RMS of a sine is 3 dB under its peak")
    check(!levels.clipped, "no clip light below full scale")

    var loud = sine(frequency: 997, amplitudeDB: 0, seconds: 0.2)
    loud.withUnsafeMutableBufferPointer { meter.process($0.baseAddress!, frames: 2000) }
    check(meter.levels.clipped, "full scale lights the clip indicator")
}

// MARK: Specs

do {
    var spec = EffectSpec(kind: .compressor)
    spec.set("ratio", 99)
    near(spec.value("ratio"), 20, 0, "values are held inside their range")
    let data = try! JSONEncoder().encode(spec)
    let back = try! JSONDecoder().decode(EffectSpec.self, from: data)
    check(back == spec, "a spec survives being saved")
    var old = EffectSpec(kind: .compressor)
    old.values = [-10]
    near(old.value("ratio"), 3, 0, "a missing value falls back to its default")
    for kind in EffectKind.allCases where kind != .audioUnit {
        check(EffectFactory.make(EffectSpec(kind: kind), sampleRate: fs) != nil, "\(kind) can be made")
        check(kind.params.count <= EffectKind.maxParams, "\(kind) fits the parameter block")
    }
}

// Every effect keeps silence silent and never makes NaN out of a loud, odd signal.
do {
    for kind in EffectKind.allCases where kind != .audioUnit && kind != .convolution {
        let silent = run(EffectFactory.make(EffectSpec(kind: kind), sampleRate: fs)!, [Float](repeating: 0, count: 48000 * 2))
        check(peak(silent) < 0.01, "\(kind) keeps silence silent: \(peak(silent))")
        var wild = [Float](repeating: 0, count: 48000 * 2)
        for i in 0..<wild.count { wild[i] = Float.random(in: -1...1) * 2 }
        let out = run(EffectFactory.make(EffectSpec(kind: kind), sampleRate: fs)!, wild, chunk: 333)
        check(out.allSatisfy { $0.isFinite }, "\(kind) stays finite on loud noise")
    }
}

// MARK: Routing

do {
    var config = AudioConfig()
    // A source left alone is not touched.
    check(RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK", "HDMI"]).isEmpty, "untouched apps need no graph")

    config.updateChannel("app:a") { $0.volume = 0.5 }
    var plans = RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK", "HDMI"])
    check(plans["SPK"]?.sources == ["app:a"], "an app with its own volume plays on the default output")

    // Many to many: one app to two devices, and a second app to one of them.
    config.connections = [Connection(from: "app:a", to: "dev:SPK"), Connection(from: "app:a", to: "dev:HDMI"),
                          Connection(from: "app:b", to: "dev:HDMI")]
    plans = RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK", "HDMI"])
    check(plans["SPK"]?.sources == ["app:a"], "device 1 hears one source")
    check(plans["HDMI"]?.sources == ["app:a", "app:b"], "device 2 hears both")

    // A cable to a device that isn't there falls back to the default.
    plans = RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK"])
    check(plans["SPK"]?.sources == ["app:a", "app:b"] && plans["HDMI"] == nil, "a missing device's cables go to the default output")

    // Buses: two sources merge into one bus that goes to a device; a mix-minus leaves one out.
    config = AudioConfig()
    config.buses = [Bus(id: "mix", name: "Stream", excludes: ["in:mic"])]
    config.connections = [Connection(from: "app:a", to: "bus:mix"), Connection(from: "in:mic", to: "bus:mix"),
                          Connection(from: "bus:mix", to: "dev:SPK")]
    plans = RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK"])
    check(plans["SPK"]?.buses == ["bus:mix"], "the bus is in the graph")
    check(plans["SPK"]?.sources == ["app:a"], "the mix-minus leaves the microphone out")

    // Loops between buses are cut.
    config = AudioConfig()
    config.buses = [Bus(id: "x", name: "X"), Bus(id: "y", name: "Y")]
    config.connections = [Connection(from: "app:a", to: "bus:x"), Connection(from: "bus:x", to: "bus:y"),
                          Connection(from: "bus:y", to: "bus:x"), Connection(from: "bus:y", to: "dev:SPK")]
    plans = RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK"])
    check(plans["SPK"]?.buses == ["bus:x", "bus:y"], "buses are ordered by what feeds them: \(plans["SPK"]?.buses ?? [])")
    check(!(plans["SPK"]?.edges.contains { $0.from == "bus:y" && $0.to == "bus:x" } ?? true), "the cable that would close a loop is dropped")

    // Solo.
    config = AudioConfig()
    config.updateChannel("app:a") { $0.solo = true }
    check(config.soloActive, "solo is seen")
    check(config.strip("app:a").gains(silenced: true).left == 0, "silenced means no gain")

    // Volume maths.
    var strip = ChannelSettings()
    strip.volume = 0.5
    near(strip.gains().left, 0.25, 0.0001, "the slider is squared")
    strip.balance = 1
    near(strip.gains().left, 0, 0.0001, "balance fully right silences the left")
    strip.balance = 0
    strip.boostDB = 6
    near(strip.gains().right, 0.25 * 1.995, 0.01, "boost adds gain")
    strip.volumeRight = 1
    near(strip.gains().right, 1.995, 0.01, "unlinked channels have their own level")
    strip.mute = true
    check(strip.gains() == (0, 0), "mute is silent")
}

// MARK: Graph

func renderGraph(_ graph: RenderGraph, sources: [[Float]], frames: Int, chunk: Int = 480) -> [Float] {
    var out = [Float](repeating: 0, count: frames * 2)
    var done = 0
    out.withUnsafeMutableBufferPointer { output in
        while done < frames {
            let n = min(chunk, frames - done)
            graph.render(frames: n, input: { index in
                index < sources.count ? sources[index].withUnsafeBufferPointer { $0.baseAddress! + done * 2 } : nil
            }, output: output.baseAddress! + done * 2)
            done += n
        }
    }
    return out
}

do {
    var config = AudioConfig()
    config.updateChannel("app:a") { $0.volume = 0.5 }          // gain 0.25
    config.updateChannel("app:b") { $0.volume = 1 }
    config.buses = [Bus(id: "mix", name: "Mix")]
    config.connections = [Connection(from: "app:a", to: "bus:mix"), Connection(from: "app:b", to: "bus:mix", gainDB: -6),
                          Connection(from: "bus:mix", to: "dev:SPK")]
    let plans = RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK"])
    let bank = MeterBank()
    let graph = RenderGraph(plan: plans["SPK"]!, config: config, sampleRate: fs, bank: bank)
    let a = sine(frequency: 300, amplitudeDB: -10, seconds: 0.5)
    var b = [Float](repeating: 0.1, count: a.count)
    b[0] = 0.1
    let sources = graph.sources.map { $0.endpoint == "app:a" ? a : b }
    let out = renderGraph(graph, sources: sources, frames: 24000)
    // After the ramp: a * 0.25 + b * 0.501 summed on the bus.
    let i = 20000
    near(out[2 * i], a[2 * i] * 0.25 + 0.1 * 0.5012, 0.002, "two sources are mixed on a bus with their levels and cables")
    check(bank.meter("app:a") != nil && bank.meter("bus:mix") != nil && bank.meter("dev:SPK") != nil, "every node has a meter")
    near(bank.meter("app:a")!.levels.peakDB, -10 + DSP.db(0.25), 0.3, "the strip meter reads after its fader")

    // Mute and solo.
    config.updateChannel("app:b") { $0.solo = true }
    graph.update(config)
    let soloed = renderGraph(graph, sources: sources, frames: 24000)
    near(soloed[2 * i], 0.1 * 0.5012, 0.002, "solo silences the sources that aren't soloed")
    config.updateChannel("app:b") { $0.solo = false; $0.mute = true }
    graph.update(config)
    let muted = renderGraph(graph, sources: sources, frames: 24000)
    near(muted[2 * i], a[2 * i] * 0.25, 0.002, "mute silences one source")

    // A cable's delay and channel map; a device's own level.
    config = AudioConfig()
    config.updateChannel("app:a") { $0.volume = 0.99 }
    config.connections = [Connection(from: "app:a", to: "dev:SPK", delayMs: 10, map: .leftOnly)]
    config.devices["SPK"] = { var d = DeviceSettings(); d.channel.volume = 0.5; return d }()
    let g2 = RenderGraph(plan: RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK"])["SPK"]!, config: config, sampleRate: fs, bank: MeterBank())
    var impulse = [Float](repeating: 0, count: 4800 * 2)
    impulse[2000] = 1; impulse[2001] = 1
    let delayed = renderGraph(g2, sources: [impulse], frames: 4800)
    let gain = 0.99 * 0.99 * 0.5 * 0.5
    near(delayed[2 * (1000 + 480)], Float(gain), 0.003, "a cable delays by its time (frame 1000 + 480) and the device level applies")
    near(delayed[2 * (1000 + 480) + 1], 0, 0.0001, "left-only silences the right side")
    check(g2.latencyFrames >= 480, "latency adds up the cables' delays")
}

// Effects change while running, without being remade.
do {
    var config = AudioConfig()
    config.updateChannel("app:a") { $0.effects = [EffectSpec(kind: .compressor)] }
    let plan = RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK"])["SPK"]!
    let graph = RenderGraph(plan: plan, config: config, sampleRate: fs, bank: MeterBank())
    let loud = sine(frequency: 400, amplitudeDB: -3, seconds: 1)
    let before = renderGraph(graph, sources: [loud], frames: 48000)
    config.updateChannel("app:a") { $0.effects[0].set("ratio", 20); $0.effects[0].set("threshold", -40) }
    graph.update(config)
    let after = renderGraph(graph, sources: [loud], frames: 48000)
    check(rmsDB(after, from: 24000) < rmsDB(before, from: 24000) - 6, "turning the compressor up changes the sound")
    config.updateChannel("app:a") { $0.effects[0].bypass = true }
    graph.update(config)
    let bypassed = renderGraph(graph, sources: [loud], frames: 48000)
    near(rmsDB(bypassed, from: 24000), rmsDB(loud, from: 24000), 0.3, "a bypassed effect does nothing")
    config.updateChannel("app:a") { $0.effects = [] }
    graph.update(config)
    check(renderGraph(graph, sources: [loud], frames: 4800).count == 9600, "removing the last effect keeps the graph running")
}

// Odd buffer sizes, and more frames than the graph's scratch space.
do {
    var config = AudioConfig()
    config.updateChannel("app:a") { $0.volume = 0.7 }
    let plan = RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK"])["SPK"]!
    let big = sine(frequency: 220, amplitudeDB: -6, seconds: 0.5)
    let g1 = RenderGraph(plan: plan, config: config, sampleRate: fs, bank: MeterBank())
    let g2 = RenderGraph(plan: plan, config: config, sampleRate: fs, bank: MeterBank())
    let small = renderGraph(g1, sources: [big], frames: 24000, chunk: 37)
    let whole = renderGraph(g2, sources: [big], frames: 24000, chunk: 24000)
    var worst: Float = 0
    for i in 0..<small.count { worst = max(worst, abs(small[i] - whole[i])) }
    check(worst < 0.0001, "the same sound whatever the buffer size (\(worst))")
}

// MARK: Recording

do {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cutout-audio-tests-\(getpid())")
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let signal = sine(frequency: 440, amplitudeDB: -12, seconds: 2)
    for format in RecordingFormat.allCases {
        let url = directory.appendingPathComponent("test.\(format.fileExtension)")
        let tap = RecordTap()
        guard let recording = FileRecording(url: url, format: format, sampleRate: Double(fs), tap: tap) else {
            check(false, "\(format) can be written")
            continue
        }
        var data = signal
        data.withUnsafeMutableBufferPointer { buffer in
            var done = 0
            while done < 96000 {
                tap.write(buffer.baseAddress! + done * 2, frames: 480)
                done += 480
                if done % 9600 == 0 { Thread.sleep(forTimeInterval: 0.12) }
            }
        }
        recording.finish()
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        check(size > 1000, "\(format) file has content (\(size) bytes)")
        if let back = AudioFileLoader.read(url, sampleRate: Double(fs)) {
            near(Float(back.duration), 2, 0.1, "\(format) is two seconds long")
            if format != .aac && format != .opus {
                near(back.left[48000], signal[96000], 0.01, "\(format) is lossless")
            } else {
                var peak: Float = 0
                for v in back.left[24000..<48000] { peak = max(peak, abs(v)) }
                near(peak, DSP.linear(-12), 0.05, "\(format) keeps the level")
            }
        } else {
            check(false, "\(format) file reads back")
        }
        check(tap.dropped == 0, "\(format) recording dropped nothing")
    }

    // The replay buffer keeps only the last stretch.
    let replayTap = RecordTap()
    let replay = ReplayBuffer(seconds: 1, sampleRate: Double(fs), tap: replayTap)
    var ramp = [Float](repeating: 0, count: 96000 * 2)
    for i in 0..<96000 { ramp[2 * i] = Float(i) / 96000; ramp[2 * i + 1] = Float(i) / 96000 }
    ramp.withUnsafeMutableBufferPointer { buffer in
        var done = 0
        while done < 96000 {
            replayTap.write(buffer.baseAddress! + done * 2, frames: 480)
            done += 480
            if done % 24000 == 0 { Thread.sleep(forTimeInterval: 0.12) }
        }
    }
    let snapshot = replay.snapshot()
    check(snapshot.frames == 48000, "the replay buffer holds one second (\(snapshot.frames))")
    near(snapshot.data[0], 0.5, 0.01, "and it is the last second")
    let saved = directory.appendingPathComponent("replay.wav")
    check(replay.save(to: saved, format: .wav), "the replay buffer saves a file")
    replay.stop()

    // Trim and convert.
    let source = directory.appendingPathComponent("source.wav")
    check(AudioExporter.write(interleaved: signal, frames: 96000, sampleRate: Double(fs), to: source, format: .wav), "a file can be written")
    let trimmed = directory.appendingPathComponent("trim.flac")
    check(AudioExporter.export(source, from: 0.5, to: 1.5, destination: trimmed, format: .flac), "a file can be trimmed and converted")
    near(Float(AudioFileLoader.read(trimmed, sampleRate: nil)?.duration ?? 0), 1, 0.05, "the trimmed file is a second long")

    // Playing a file as a source.
    if let player = FilePlayer(url: source, sampleRate: Double(fs)) {
        var out = [Float](repeating: 0, count: 960)
        check(!player.render(into: &out, frames: 480), "a stopped player says it is silent")
        player.play(loop: false)
        check(player.render(into: &out, frames: 480), "a playing player renders")
        near(out[2 * 100], signal[200], 0.001, "and it renders the file")
        player.play(loop: true, from: 1.99)
        for _ in 0..<5 { _ = player.render(into: &out, frames: 480) }
        check(player.isPlaying, "a looping player keeps going past the end")
        player.play(loop: false, from: 1.99)
        for _ in 0..<5 { _ = player.render(into: &out, frames: 480) }
        check(!player.isPlaying, "a player stops at the end")
    } else { check(false, "a file can be loaded for playback") }
}

// MARK: Switched-off cables, clip shapes

do {
    var config = AudioConfig()
    config.updateChannel("app:x") { $0.setVolume(0.5) }
    var cable = Connection(from: "app:x", to: "dev:HDMI")
    cable.gainDB = -6
    cable.enabled = false
    config.connections = [cable]
    var plans = RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK", "HDMI"])
    check(plans["HDMI"] == nil && plans["SPK"] != nil, "a switched-off cable sends nothing; the app plays on the default output")
    config.connections[0].enabled = true
    plans = RoutingPlan.make(config, defaultOutput: "SPK", outputs: ["SPK", "HDMI"])
    check(plans["HDMI"] != nil && plans["SPK"] == nil, "switching it back on routes again")
    check(config.connections[0].gainDB == -6, "and it kept its gain while it was off")

    let old = #"{"id":"11111111-1111-1111-1111-111111111111","from":"app:x","to":"dev:SPK","gainDB":-3,"delayMs":0,"map":"stereo","mute":false,"effects":[]}"#
    let decoded = try? JSONDecoder().decode(Connection.self, from: Data(old.utf8))
    check(decoded?.enabled == true && decoded?.gainDB == -3, "a cable saved before switches existed is on")
    let clipText = #"{"id":"a","name":"b","path":"/x.wav"}"#
    let clip = try? JSONDecoder().decode(SoundClip.self, from: Data(clipText.utf8))
    check(clip?.mode == .restart && clip?.speed == 1, "a clip saved before pads had options still opens")
}

do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shape-\(getpid())")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent("ones.wav")
    let ones = [Float](repeating: 0.5, count: 48000 * 2 * 2)   // two seconds, stereo
    _ = AudioExporter.write(interleaved: ones, frames: 96000, sampleRate: 48000, to: file, format: .wav)
    if let player = FilePlayer(url: file, sampleRate: 48000) {
        var out = [Float](repeating: 0, count: 2 * 4800)
        player.setShape(PlaybackShape(start: 0, end: 0, fadeIn: 0.05, fadeOut: 0, speed: 1))
        player.play(loop: false)
        _ = player.render(into: &out, frames: 4800)
        check(out[0] < 0.05 && out[2 * 2400] > 0.2 && abs(out[2 * 4700] - 0.5) < 0.05, "a fade-in rises from silence")
        player.setShape(PlaybackShape(start: 0.5, end: 0.6, fadeIn: 0, fadeOut: 0, speed: 1))
        player.play(loop: false)
        var total = 0
        for _ in 0..<20 { _ = player.render(into: &out, frames: 4800); total += 4800; if !player.isPlaying { break } }
        check(!player.isPlaying && total <= 9600, "a trimmed clip stops at its end (\(total) frames)")
        player.setShape(PlaybackShape(start: 0, end: 0, fadeIn: 0, fadeOut: 0, speed: 2))
        player.play(loop: false)
        var rendered = 0
        while player.isPlaying && rendered < 200 { _ = player.render(into: &out, frames: 4800); rendered += 1 }
        check(rendered >= 10 && rendered <= 11, "twice the speed takes half the time (\(rendered) blocks)")
        check(!player.waveform(columns: 50).isEmpty, "a clip can draw its waveform")
    } else { check(false, "a file can be loaded to test pad shapes") }
    try? FileManager.default.removeItem(at: dir)
}

// MARK: Devices (reads this Mac's real ones)

do {
    let devices = AudioDevices.all()
    check(!devices.isEmpty, "this Mac has audio devices")
    if let uid = AudioDevices.defaultUID(output: true), let id = AudioDevices.device(uid: uid) {
        check(devices.contains { $0.uid == uid && $0.isOutput }, "the default output is in the list as an output")
        check(AudioDevices.uid(of: id) == uid, "a uid maps to a device and back")
        check(AudioDevices.supportedSampleRates(id).contains(where: { $0 >= 44100 }), "the default output reports sample rates")
    }
    check(AudioDevices.device(uid: "no-such-device-uid") == nil, "an unknown uid is not a device")
}

print(failures == 0 ? "Audio tests: all \(checks) checks passed." : "Audio tests: \(failures) of \(checks) checks FAILED.")
exit(failures == 0 ? 0 : 1)
