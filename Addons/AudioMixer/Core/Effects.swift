//
//  Effects.swift
//  Cutout
//
//  The effects themselves. Each one is made on the main thread, then only ever processes on the
//  audio thread. The numbers are changed from the main thread by writing them into a fixed block
//  and bumping a version, which the audio thread notices at the start of its next buffer.
//

import Accelerate
import Foundation

nonisolated class Effect {
    let kind: EffectKind
    let sampleRate: Float
    private let block = UnsafeMutablePointer<Float>.allocate(capacity: EffectKind.maxParams)
    private var version = 0
    private var applied = -1

    var bypass = false
    /// Something for the interface to show: the gain reduction of a compressor, in dB.
    private(set) var readout: Float = 0
    /// For a ducker: the level (linear) of the source it listens to.
    var sidechain: (() -> Float)?

    init(kind: EffectKind, sampleRate: Float) {
        self.kind = kind
        self.sampleRate = sampleRate
        block.initialize(repeating: 0, count: EffectKind.maxParams)
        for (index, def) in kind.params.enumerated() { block[index] = def.initial }
    }

    deinit { block.deallocate() }

    final func set(values: [Float]) {
        for (index, value) in values.prefix(EffectKind.maxParams).enumerated() { block[index] = value }
        version += 1
    }

    @inline(__always) final func p(_ index: Int) -> Float { block[index] }
    final func setReadout(_ value: Float) { readout = value }

    /// Called when the numbers changed (and before the first buffer). Work out coefficients here.
    func configure() {}
    func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {}
    /// Called from the main thread before the effect is used, for anything that reads files.
    func prepare(text: [String: String]) {}
    /// Frames of delay the effect adds. Reported to diagnostics.
    var latency: Int { 0 }

    final func process(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        if bypass { return }
        if version != applied {
            applied = version
            configure()
        }
        render(audio, frames: frames)
    }
}

// MARK: - Tone

/// A row of filters, which is all a graphic and a parametric EQ are.
nonisolated class BandEffect: Effect {
    fileprivate var bands = [StereoBiquad](repeating: StereoBiquad(), count: EffectKind.peqBands)
    fileprivate var preamp: Float = 1
    private var ramp = GainRamp()

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        for index in 0..<bands.count { bands[index].process(audio, frames: frames) }
        ramp.apply(preamp, to: audio, frames: frames)
    }
}

nonisolated final class GraphicEQ: BandEffect {
    override func configure() {
        for band in 0..<EffectKind.peqBands {
            bands[band].c = .peaking(frequency: EffectKind.eqFrequencies[band], gainDB: p(band), q: 1.41, sampleRate: sampleRate)
        }
        preamp = DSP.linear(p(10))
    }
}

nonisolated final class ParametricEQ: BandEffect {
    override func configure() {
        preamp = DSP.linear(p(0))
        for band in 0..<EffectKind.peqBands {
            let base = 1 + band * 4
            let frequency = p(base + 1), gain = p(base + 2), q = p(base + 3)
            switch Int(p(base)) {
            case 0: bands[band].c = .peaking(frequency: frequency, gainDB: gain, q: q, sampleRate: sampleRate)
            case 1: bands[band].c = .lowShelf(frequency: frequency, gainDB: gain, q: q, sampleRate: sampleRate)
            case 2: bands[band].c = .highShelf(frequency: frequency, gainDB: gain, q: q, sampleRate: sampleRate)
            default: bands[band].c = .passThrough
            }
        }
    }
}

nonisolated final class PassFilter: Effect {
    private var stages = [StereoBiquad](repeating: StereoBiquad(), count: 2)
    private var count = 1
    private let high: Bool

    init(kind: EffectKind, sampleRate: Float, high: Bool) {
        self.high = high
        super.init(kind: kind, sampleRate: sampleRate)
    }

    override func configure() {
        let c = high ? BiquadCoefficients.highPass(frequency: p(0), q: p(1), sampleRate: sampleRate)
                     : BiquadCoefficients.lowPass(frequency: p(0), q: p(1), sampleRate: sampleRate)
        stages[0].c = c
        stages[1].c = c
        count = p(2) >= 0.5 ? 2 : 1
    }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        for i in 0..<count { stages[i].process(audio, frames: frames) }
    }
}

// MARK: - Dynamics

nonisolated final class Compressor: Effect {
    private var smoothedReduction: Float = 0
    private var attack: Float = 0, release: Float = 0

    override func configure() {
        attack = DSP.coefficient(milliseconds: p(2), sampleRate: sampleRate)
        release = DSP.coefficient(milliseconds: p(3), sampleRate: sampleRate)
    }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let threshold = p(0), ratio = max(p(1), 1), knee = p(4), makeup = p(5), mix = p(6)
        var worst: Float = 0
        for i in 0..<frames {
            let l = audio[2 * i], r = audio[2 * i + 1]
            let level = DSP.db(max(abs(l), abs(r)))
            let over = level - threshold
            let target: Float
            if 2 * over < -knee {
                target = 0
            } else if 2 * abs(over) <= knee {
                let x = over + knee / 2
                target = (1 / ratio - 1) * x * x / (2 * max(knee, 0.001))
            } else {
                target = (1 / ratio - 1) * over
            }
            let coefficient = target < smoothedReduction ? attack : release
            smoothedReduction = coefficient * smoothedReduction + (1 - coefficient) * target
            let gain = DSP.linear(smoothedReduction + makeup)
            audio[2 * i] = l + (l * gain - l) * mix
            audio[2 * i + 1] = r + (r * gain - r) * mix
            worst = min(worst, smoothedReduction)
        }
        setReadout(worst)
    }
}

nonisolated final class Limiter: Effect {
    private let window = 96
    private let delayLine = StereoDelayLine(maxFrames: 200)
    private var required = [Float](repeating: 1, count: 96)
    private var cursor = 0
    private var gain: Float = 1
    private var release: Float = 0
    private let attack: Float

    override init(kind: EffectKind, sampleRate: Float) {
        attack = DSP.coefficient(milliseconds: 0.5, sampleRate: sampleRate)
        super.init(kind: kind, sampleRate: sampleRate)
    }

    override var latency: Int { window }

    override func configure() { release = DSP.coefficient(milliseconds: p(1), sampleRate: sampleRate) }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let ceiling = DSP.linear(p(0)), input = DSP.linear(p(2))
        var lowest: Float = 1
        for i in 0..<frames {
            let l = audio[2 * i] * input, r = audio[2 * i + 1] * input
            let peak = max(abs(l), abs(r))
            required[cursor] = peak > ceiling ? ceiling / peak : 1
            cursor = cursor + 1 == window ? 0 : cursor + 1
            var target: Float = 1
            for value in required where value < target { target = value }

            let coefficient = target < gain ? attack : release
            gain = coefficient * gain + (1 - coefficient) * target
            if gain > target + 0.0001 && target < gain { gain = max(target, gain) }

            delayLine.push(l, r)
            let (dl, dr) = delayLine.tap(window - 1)
            // The last guard: whatever the smoothing missed doesn't pass the ceiling.
            audio[2 * i] = DSP.clamp(dl * gain, -ceiling, ceiling)
            audio[2 * i + 1] = DSP.clamp(dr * gain, -ceiling, ceiling)
            lowest = min(lowest, gain)
        }
        setReadout(DSP.db(lowest))
    }
}

nonisolated final class Gate: Effect {
    private var envelope: Float = 0
    private var gain: Float = 0
    private var holdLeft = 0
    private var isOpen = false
    private var attack: Float = 0, release: Float = 0
    private let detectorRelease: Float

    override init(kind: EffectKind, sampleRate: Float) {
        detectorRelease = DSP.coefficient(milliseconds: 30, sampleRate: sampleRate)
        super.init(kind: kind, sampleRate: sampleRate)
    }

    override func configure() {
        attack = DSP.coefficient(milliseconds: p(1), sampleRate: sampleRate)
        release = DSP.coefficient(milliseconds: p(3), sampleRate: sampleRate)
    }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let open = DSP.linear(p(0)), close = DSP.linear(p(0) - 3)
        let range = DSP.linear(-p(4)), hold = Int(p(2) * 0.001 * sampleRate)
        for i in 0..<frames {
            let level = max(abs(audio[2 * i]), abs(audio[2 * i + 1]))
            envelope = level > envelope ? level : detectorRelease * envelope + (1 - detectorRelease) * level
            if envelope > open { isOpen = true; holdLeft = hold }
            else if isOpen && envelope < close {
                if holdLeft > 0 { holdLeft -= 1 } else { isOpen = false }
            }
            let target: Float = isOpen ? 1 : range
            let coefficient = target > gain ? attack : release
            gain = coefficient * gain + (1 - coefficient) * target
            audio[2 * i] *= gain
            audio[2 * i + 1] *= gain
        }
        setReadout(DSP.db(gain))
    }
}

/// Learns how loud the quiet is and turns down what doesn't rise above it.
nonisolated final class NoiseSuppressor: Effect {
    private var power: Float = 0
    private var floor: Float = 1e-6
    private lazy var warmUp = Int(sampleRate * 0.15)
    private var gain: Float = 1
    private var release: Float = 0
    private let smoothing: Float
    private let rise: Float

    override init(kind: EffectKind, sampleRate: Float) {
        smoothing = DSP.coefficient(milliseconds: 20, sampleRate: sampleRate)
        // The floor creeps up at about 3 dB a second, so a rising noise is learned too.
        rise = powf(1.41, 1 / sampleRate)
        super.init(kind: kind, sampleRate: sampleRate)
    }

    override func configure() { release = DSP.coefficient(milliseconds: p(2), sampleRate: sampleRate) }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let strength = p(0), reduction = DSP.linear(-p(1))
        let margin = 6 + 12 * strength
        let attack = DSP.coefficient(milliseconds: 5, sampleRate: sampleRate)
        for i in 0..<frames {
            let x = max(abs(audio[2 * i]), abs(audio[2 * i + 1]))
            power = smoothing * power + (1 - smoothing) * x * x
            if warmUp > 0 {
                // The first moments only teach it what the quiet sounds like.
                warmUp -= 1
                floor = max(power, 1e-10)
            } else {
                floor = power < floor ? power : min(floor * rise, power)
            }
            floor = max(floor, 1e-10)
            let snr = 10 * log10f(max(power, 1e-12) / floor)
            // Fully open once the signal is `margin` dB over the noise, closed at half of that.
            let open = DSP.clamp((snr - margin * 0.5) / (margin * 0.5), 0, 1)
            let target = reduction + (1 - reduction) * open * open * (3 - 2 * open)
            let coefficient = target > gain ? attack : release
            gain = coefficient * gain + (1 - coefficient) * target
            audio[2 * i] *= gain
            audio[2 * i + 1] *= gain
        }
        setReadout(DSP.db(gain))
    }
}

/// Moves the gain, a buffer at a time, towards what would bring the level to the target.
nonisolated final class AutoGain: Effect {
    private var gainDB: Float = 0
    private var ramp = GainRamp()
    private var levelSquare: Float = 0

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let isNormalizer = kind == .normalize
        let target = p(0), maxGain = p(1), maxCut = p(2)
        let floorLevel: Float = isNormalizer ? -60 : p(4)
        // How quickly the level estimate and the gain follow: seconds for the normalizer.
        let speed: Float = isNormalizer ? 0.03 : 0.2 + 3.5 * p(3)
        let seconds = Float(frames) / sampleRate

        var sum: Float = 0
        vDSP_svesq(audio, 1, &sum, vDSP_Length(frames * 2))
        let window: Float = isNormalizer ? 3 : 0.4
        let blend = min(seconds / window, 1)
        levelSquare += (sum / Float(frames * 2) - levelSquare) * blend
        let level = 10 * log10f(max(levelSquare, 1e-12))

        if level > floorLevel {
            let wanted = DSP.clamp(target - level, -maxCut, maxGain)
            // Down is quick, up is slow, so a loud word isn't followed by a rush of noise.
            let rate = wanted < gainDB ? speed * 3 : speed
            gainDB += (wanted - gainDB) * min(seconds * rate, 1)
        }
        ramp.apply(DSP.linear(gainDB), to: audio, frames: frames)
        setReadout(gainDB)
    }
}

nonisolated final class Ducker: Effect {
    private var gain: Float = 1
    private var attack: Float = 0, release: Float = 0

    override func configure() {
        attack = DSP.coefficient(milliseconds: p(2), sampleRate: sampleRate)
        release = DSP.coefficient(milliseconds: p(3), sampleRate: sampleRate)
    }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let level = sidechain?() ?? 0
        let target: Float = level > DSP.linear(p(0)) ? DSP.linear(p(1)) : 1
        let coefficient = target < gain ? attack : release
        // One step per sample, from the same target: it stays smooth however long the buffer.
        var g = gain
        for i in 0..<frames {
            g = coefficient * g + (1 - coefficient) * target
            audio[2 * i] *= g
            audio[2 * i + 1] *= g
        }
        gain = g
        setReadout(DSP.db(g))
    }
}

// MARK: - Spatial

nonisolated final class StereoWidener: Effect {
    private var lowPassL = MonoBiquad(), lowPassR = MonoBiquad()

    override func configure() {
        lowPassL.c = .lowPass(frequency: p(1), q: 0.707, sampleRate: sampleRate)
        lowPassR.c = lowPassL.c
    }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let width = p(0), keepBass = p(1) > 25
        for i in 0..<frames {
            let l = audio[2 * i], r = audio[2 * i + 1]
            let mid = (l + r) * 0.5
            var side = (l - r) * 0.5
            if keepBass {
                // Below the cut-off the sides are left as they were, so the bass doesn't wander.
                let low = lowPassL.process(side)
                side = low + (side - low) * width
            } else {
                side *= width
            }
            audio[2 * i] = mid + side
            audio[2 * i + 1] = mid - side
        }
    }
}

nonisolated final class Crossfeed: Effect {
    private let delayLine = StereoDelayLine(maxFrames: 64)
    private var lowPassL = MonoBiquad(), lowPassR = MonoBiquad()
    private var delaySamples = 12

    override func configure() {
        lowPassL.c = .lowPass(frequency: p(1), q: 0.707, sampleRate: sampleRate)
        lowPassR.c = lowPassL.c
        delaySamples = max(Int(0.00025 * sampleRate), 1)
    }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let amount = p(0) * 0.7, scale = 1 / (1 + amount)
        for i in 0..<frames {
            let l = audio[2 * i], r = audio[2 * i + 1]
            delayLine.push(l, r)
            let (dl, dr) = delayLine.tap(delaySamples)
            audio[2 * i] = (l + amount * lowPassL.process(dr)) * scale
            audio[2 * i + 1] = (r + amount * lowPassR.process(dl)) * scale
        }
    }
}

nonisolated final class SurroundMatrix: Effect {
    private let delayLine = StereoDelayLine(maxFrames: 4096)
    private var lowPass = MonoBiquad()

    override func configure() { lowPass.c = .lowPass(frequency: 7000, q: 0.707, sampleRate: sampleRate) }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let amount = p(0), delay = max(Int(p(1) * 0.001 * sampleRate), 1)
        for i in 0..<frames {
            let l = audio[2 * i], r = audio[2 * i + 1]
            delayLine.push((l - r) * 0.5, 0)
            let surround = lowPass.process(delayLine.tap(delay).0) * amount
            audio[2 * i] = l + surround
            audio[2 * i + 1] = r - surround
        }
    }
}

// MARK: - Time

/// Freeverb: eight combs and four all-passes a side.
nonisolated final class Reverb: Effect {
    private final class Comb {
        let buffer: UnsafeMutablePointer<Float>
        let length: Int
        var index = 0
        var store: Float = 0

        init(length: Int) {
            self.length = length
            buffer = .allocate(capacity: length)
            buffer.initialize(repeating: 0, count: length)
        }
        deinit { buffer.deallocate() }

        @inline(__always) func process(_ x: Float, feedback: Float, damp: Float) -> Float {
            let out = buffer[index]
            store = out * (1 - damp) + store * damp
            buffer[index] = x + store * feedback
            index = index + 1 == length ? 0 : index + 1
            return out
        }
    }

    private final class AllPass {
        let buffer: UnsafeMutablePointer<Float>
        let length: Int
        var index = 0

        init(length: Int) {
            self.length = length
            buffer = .allocate(capacity: length)
            buffer.initialize(repeating: 0, count: length)
        }
        deinit { buffer.deallocate() }

        @inline(__always) func process(_ x: Float) -> Float {
            let buffered = buffer[index]
            let out = buffered - x
            buffer[index] = x + buffered * 0.5
            index = index + 1 == length ? 0 : index + 1
            return out
        }
    }

    private static let combTunings = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
    private static let allPassTunings = [556, 441, 341, 225]
    private static let spread = 23

    private let combsL: [Comb], combsR: [Comb], allPassesL: [AllPass], allPassesR: [AllPass]
    private let preDelay: StereoDelayLine
    private var feedback: Float = 0.8, damp: Float = 0.3

    override init(kind: EffectKind, sampleRate: Float) {
        let scale = sampleRate / 44100
        func size(_ n: Int) -> Int { max(Int(Float(n) * scale), 8) }
        combsL = Self.combTunings.map { Comb(length: size($0)) }
        combsR = Self.combTunings.map { Comb(length: size($0 + Self.spread)) }
        allPassesL = Self.allPassTunings.map { AllPass(length: size($0)) }
        allPassesR = Self.allPassTunings.map { AllPass(length: size($0 + Self.spread)) }
        preDelay = StereoDelayLine(maxFrames: Int(sampleRate * 0.13))
        super.init(kind: kind, sampleRate: sampleRate)
    }

    override func configure() {
        feedback = 0.7 + p(0) * 0.28
        damp = p(1) * 0.4
    }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let mix = p(4), width = p(2), pre = Int(p(3) * 0.001 * sampleRate)
        let wet1 = (width / 2 + 0.5), wet2 = (1 - width) / 2
        for i in 0..<frames {
            let l = audio[2 * i], r = audio[2 * i + 1]
            preDelay.push(l, r)
            let (pl, pr) = pre > 0 ? preDelay.tap(pre) : (l, r)
            let input = (pl + pr) * 0.015
            var outL: Float = 0, outR: Float = 0
            for comb in combsL { outL += comb.process(input, feedback: feedback, damp: damp) }
            for comb in combsR { outR += comb.process(input, feedback: feedback, damp: damp) }
            for allPass in allPassesL { outL = allPass.process(outL) }
            for allPass in allPassesR { outR = allPass.process(outR) }
            let wetL = outL * wet1 + outR * wet2, wetR = outR * wet1 + outL * wet2
            audio[2 * i] = l * (1 - mix) + wetL * mix * 3
            audio[2 * i + 1] = r * (1 - mix) + wetR * mix * 3
        }
    }
}

nonisolated final class EchoDelay: Effect {
    private let line: StereoDelayLine
    private var toneL = MonoBiquad(), toneR = MonoBiquad()

    override init(kind: EffectKind, sampleRate: Float) {
        line = StereoDelayLine(maxFrames: Int(sampleRate * 2.05))
        super.init(kind: kind, sampleRate: sampleRate)
    }

    override func configure() {
        toneL.c = .lowPass(frequency: p(2), q: 0.707, sampleRate: sampleRate)
        toneR.c = toneL.c
    }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let delay = max(Int(p(0) * 0.001 * sampleRate), 1), feedback = p(1), pingPong = p(3) >= 0.5, mix = p(4)
        for i in 0..<frames {
            let l = audio[2 * i], r = audio[2 * i + 1]
            let (dl, dr) = line.tap(delay)
            let fl = toneL.process(pingPong ? dr : dl) * feedback
            let fr = toneR.process(pingPong ? dl : dr) * feedback
            line.push(l + fl, r + fr)
            audio[2 * i] = l + dl * mix
            audio[2 * i + 1] = r + dr * mix
        }
    }
}

/// Two grains that slide through a delay line at a different speed from the one they write at.
nonisolated final class PitchShifter: Effect {
    private let line: StereoDelayLine
    private let window: Float
    private var phase: Float = 0

    override init(kind: EffectKind, sampleRate: Float) {
        window = sampleRate * 0.05
        line = StereoDelayLine(maxFrames: Int(sampleRate * 0.1))
        super.init(kind: kind, sampleRate: sampleRate)
    }

    override var latency: Int { Int(window / 2) }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let ratio = powf(2, p(0) / 12), mix = p(1)
        if abs(p(0)) < 0.01 { return }
        let step = (1 - ratio) / window
        for i in 0..<frames {
            let l = audio[2 * i], r = audio[2 * i + 1]
            line.push(l, r)
            phase += step
            phase -= floorf(phase)
            let other = phase + 0.5 - floorf(phase + 0.5)
            let a = line.tap(fractional: phase * window + 2), b = line.tap(fractional: other * window + 2)
            let ga = sinf(.pi * phase), gb = sinf(.pi * other)
            let wl = a.0 * ga * ga + b.0 * gb * gb, wr = a.1 * ga * ga + b.1 * gb * gb
            audio[2 * i] = l * (1 - mix) + wl * mix
            audio[2 * i + 1] = r * (1 - mix) + wr * mix
        }
    }
}

// MARK: - Creative

nonisolated final class Chorus: Effect {
    private let line: StereoDelayLine
    private var phase: Float = 0

    override init(kind: EffectKind, sampleRate: Float) {
        line = StereoDelayLine(maxFrames: Int(sampleRate * 0.06))
        super.init(kind: kind, sampleRate: sampleRate)
    }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let rate = p(0), depth = p(1), mix = p(2)
        let base = 0.018 * sampleRate, swing = 0.007 * sampleRate * depth
        for i in 0..<frames {
            let l = audio[2 * i], r = audio[2 * i + 1]
            line.push(l, r)
            phase += rate / sampleRate
            phase -= floorf(phase)
            let a = sinf(2 * .pi * phase), b = sinf(2 * .pi * (phase + 0.25))
            let left = line.tap(fractional: base + swing * a), right = line.tap(fractional: base + swing * b)
            audio[2 * i] = l * (1 - mix * 0.5) + left.0 * mix * 0.5
            audio[2 * i + 1] = r * (1 - mix * 0.5) + right.1 * mix * 0.5
        }
    }
}

nonisolated final class Tremolo: Effect {
    private var phase: Float = 0

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let rate = p(0), depth = p(1)
        for i in 0..<frames {
            phase += rate / sampleRate
            phase -= floorf(phase)
            let gain = 1 - depth * 0.5 * (1 + sinf(2 * .pi * phase))
            audio[2 * i] *= gain
            audio[2 * i + 1] *= gain
        }
    }
}

nonisolated final class Bitcrusher: Effect {
    private var held: (Float, Float) = (0, 0)
    private var counter = 0

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        let levels = powf(2, p(0) - 1), factor = max(Int(p(1)), 1), mix = p(2)
        for i in 0..<frames {
            if counter == 0 {
                held = ((audio[2 * i] * levels).rounded() / levels, (audio[2 * i + 1] * levels).rounded() / levels)
            }
            counter = (counter + 1) % factor
            audio[2 * i] += (held.0 - audio[2 * i]) * mix
            audio[2 * i + 1] += (held.1 - audio[2 * i + 1]) * mix
        }
    }
}

/// An impulse response applied directly, in blocks, with Accelerate. Up to about 170 ms, which
/// covers speaker and headphone corrections and small rooms.
nonisolated final class Convolver: Effect {
    static let maxTaps = 8192
    static let maxFrames = 8192

    private var taps = 0
    private var impulseL: UnsafeMutablePointer<Float>?
    private var impulseR: UnsafeMutablePointer<Float>?
    private let historyL = UnsafeMutablePointer<Float>.allocate(capacity: maxTaps + maxFrames)
    private let historyR = UnsafeMutablePointer<Float>.allocate(capacity: maxTaps + maxFrames)
    private let outputL = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
    private let outputR = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
    private(set) var loadedName: String?

    override init(kind: EffectKind, sampleRate: Float) {
        super.init(kind: kind, sampleRate: sampleRate)
        historyL.initialize(repeating: 0, count: Self.maxTaps + Self.maxFrames)
        historyR.initialize(repeating: 0, count: Self.maxTaps + Self.maxFrames)
    }

    deinit {
        impulseL?.deallocate()
        impulseR?.deallocate()
        historyL.deallocate(); historyR.deallocate(); outputL.deallocate(); outputR.deallocate()
    }

    override func prepare(text: [String: String]) {
        guard let path = text["path"] else { return }
        loadImpulse(from: URL(fileURLWithPath: path))
    }

    /// Reads a WAV (or any file Core Audio opens) and keeps its first channels at this sample rate.
    func loadImpulse(from url: URL) {
        guard let samples = AudioFileLoader.read(url, sampleRate: Double(sampleRate), channels: 2, maxFrames: Self.maxTaps) else { return }
        let count = samples.left.count
        let l = UnsafeMutablePointer<Float>.allocate(capacity: count)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: count)
        // Stored reversed, which is what vDSP_conv wants for a convolution.
        for i in 0..<count {
            l[count - 1 - i] = samples.left[i]
            r[count - 1 - i] = samples.right[i]
        }
        loadedName = url.lastPathComponent
        // The audio thread sees the pointers only after the length, and never a half-set pair.
        let oldL = impulseL, oldR = impulseR
        impulseL = l
        impulseR = r
        taps = count
        _ = (oldL, oldR) // Left allocated: the audio thread might still be reading them.
    }

    override var latency: Int { 0 }

    override func render(_ audio: UnsafeMutablePointer<Float>, frames: Int) {
        guard taps > 0, let impulseL, let impulseR, frames <= Self.maxFrames else { return }
        let mix = p(0), gain = DSP.linear(p(1))
        let n = taps, tail = n - 1

        // History holds the last n - 1 frames, then this buffer.
        for i in 0..<frames {
            historyL[tail + i] = audio[2 * i]
            historyR[tail + i] = audio[2 * i + 1]
        }
        vDSP_conv(historyL, 1, impulseL, 1, outputL, 1, vDSP_Length(frames), vDSP_Length(n))
        vDSP_conv(historyR, 1, impulseR, 1, outputR, 1, vDSP_Length(frames), vDSP_Length(n))
        for i in 0..<frames {
            audio[2 * i] += (outputL[i] * gain - audio[2 * i]) * mix
            audio[2 * i + 1] += (outputR[i] * gain - audio[2 * i + 1]) * mix
        }
        // Keep the last n - 1 frames for next time.
        memmove(historyL, historyL + frames, tail * MemoryLayout<Float>.size)
        memmove(historyR, historyR + frames, tail * MemoryLayout<Float>.size)
    }
}

// MARK: - Making them

nonisolated enum EffectFactory {
    /// The running effect for a description. Nil for a plug-in that couldn't be loaded.
    static func make(_ spec: EffectSpec, sampleRate: Float) -> Effect? {
        let effect: Effect?
        switch spec.kind {
        case .eq10: effect = GraphicEQ(kind: spec.kind, sampleRate: sampleRate)
        case .parametricEQ: effect = ParametricEQ(kind: spec.kind, sampleRate: sampleRate)
        case .highPass: effect = PassFilter(kind: spec.kind, sampleRate: sampleRate, high: true)
        case .lowPass: effect = PassFilter(kind: spec.kind, sampleRate: sampleRate, high: false)
        case .compressor: effect = Compressor(kind: spec.kind, sampleRate: sampleRate)
        case .limiter: effect = Limiter(kind: spec.kind, sampleRate: sampleRate)
        case .gate: effect = Gate(kind: spec.kind, sampleRate: sampleRate)
        case .noiseSuppression: effect = NoiseSuppressor(kind: spec.kind, sampleRate: sampleRate)
        case .agc, .normalize: effect = AutoGain(kind: spec.kind, sampleRate: sampleRate)
        case .ducker: effect = Ducker(kind: spec.kind, sampleRate: sampleRate)
        case .widener: effect = StereoWidener(kind: spec.kind, sampleRate: sampleRate)
        case .crossfeed: effect = Crossfeed(kind: spec.kind, sampleRate: sampleRate)
        case .surround: effect = SurroundMatrix(kind: spec.kind, sampleRate: sampleRate)
        case .reverb: effect = Reverb(kind: spec.kind, sampleRate: sampleRate)
        case .delay: effect = EchoDelay(kind: spec.kind, sampleRate: sampleRate)
        case .pitch: effect = PitchShifter(kind: spec.kind, sampleRate: sampleRate)
        case .chorus: effect = Chorus(kind: spec.kind, sampleRate: sampleRate)
        case .tremolo: effect = Tremolo(kind: spec.kind, sampleRate: sampleRate)
        case .bitcrusher: effect = Bitcrusher(kind: spec.kind, sampleRate: sampleRate)
        case .convolution: effect = Convolver(kind: spec.kind, sampleRate: sampleRate)
        case .audioUnit: effect = nil
        }
        guard let effect else { return nil }
        effect.prepare(text: spec.text)
        effect.set(values: spec.paddedValues)
        effect.bypass = spec.bypass
        return effect
    }
}
