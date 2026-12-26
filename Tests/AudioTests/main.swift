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

print(failures == 0 ? "Audio tests: all \(checks) checks passed." : "Audio tests: \(failures) of \(checks) checks FAILED.")
exit(failures == 0 ? 0 : 1)
