//
//  DSPBasics.swift
//  Cutout
//
//  The small pieces every effect is built from: filters, smoothing, delay lines and the level
//  meters. Everything here runs on the audio thread, so nothing allocates while it processes and
//  nothing takes a lock that the main thread could be holding.
//
//  Audio is stereo, interleaved (L R L R …) Float.
//

import Accelerate
import Foundation
import os

nonisolated enum DSP {
    static let silence: Float = -120

    @inline(__always) static func db(_ linear: Float) -> Float { 20 * log10f(max(linear, 1e-6)) }
    @inline(__always) static func linear(_ db: Float) -> Float { powf(10, db / 20) }

    /// The time constant of a one-pole smoother, as the coefficient to use per sample.
    @inline(__always) static func coefficient(milliseconds: Float, sampleRate: Float) -> Float {
        guard milliseconds > 0.001 else { return 0 }
        return expf(-1 / (milliseconds * 0.001 * sampleRate))
    }

    @inline(__always) static func clamp(_ x: Float, _ low: Float, _ high: Float) -> Float { min(max(x, low), high) }
}

// MARK: - Filters

/// A second-order filter with its coefficients divided by a0 (the RBJ cookbook shapes).
nonisolated struct BiquadCoefficients: Equatable {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0

    static let passThrough = BiquadCoefficients()

    private static func normalized(_ b0: Float, _ b1: Float, _ b2: Float, _ a0: Float, _ a1: Float, _ a2: Float) -> BiquadCoefficients {
        BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    private static func omega(_ frequency: Float, _ sampleRate: Float) -> Float {
        2 * .pi * DSP.clamp(frequency, 10, sampleRate * 0.49) / sampleRate
    }

    static func peaking(frequency: Float, gainDB: Float, q: Float, sampleRate: Float) -> BiquadCoefficients {
        guard abs(gainDB) > 0.01 else { return .passThrough }
        let w = omega(frequency, sampleRate), a = powf(10, gainDB / 40)
        let alpha = sinf(w) / (2 * max(q, 0.05)), c = cosf(w)
        return normalized(1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a)
    }

    static func lowShelf(frequency: Float, gainDB: Float, q: Float, sampleRate: Float) -> BiquadCoefficients {
        guard abs(gainDB) > 0.01 else { return .passThrough }
        let w = omega(frequency, sampleRate), a = powf(10, gainDB / 40)
        let c = cosf(w), alpha = sinf(w) / (2 * max(q, 0.05)), s = 2 * sqrtf(a) * alpha
        return normalized(a * ((a + 1) - (a - 1) * c + s), 2 * a * ((a - 1) - (a + 1) * c), a * ((a + 1) - (a - 1) * c - s),
                          (a + 1) + (a - 1) * c + s, -2 * ((a - 1) + (a + 1) * c), (a + 1) + (a - 1) * c - s)
    }

    static func highShelf(frequency: Float, gainDB: Float, q: Float, sampleRate: Float) -> BiquadCoefficients {
        guard abs(gainDB) > 0.01 else { return .passThrough }
        let w = omega(frequency, sampleRate), a = powf(10, gainDB / 40)
        let c = cosf(w), alpha = sinf(w) / (2 * max(q, 0.05)), s = 2 * sqrtf(a) * alpha
        return normalized(a * ((a + 1) + (a - 1) * c + s), -2 * a * ((a - 1) + (a + 1) * c), a * ((a + 1) + (a - 1) * c - s),
                          (a + 1) - (a - 1) * c + s, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - s)
    }

    static func lowPass(frequency: Float, q: Float, sampleRate: Float) -> BiquadCoefficients {
        let w = omega(frequency, sampleRate), c = cosf(w), alpha = sinf(w) / (2 * max(q, 0.05))
        return normalized((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + alpha, -2 * c, 1 - alpha)
    }

    static func highPass(frequency: Float, q: Float, sampleRate: Float) -> BiquadCoefficients {
        let w = omega(frequency, sampleRate), c = cosf(w), alpha = sinf(w) / (2 * max(q, 0.05))
        return normalized((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + alpha, -2 * c, 1 - alpha)
    }

    /// How much this filter passes at one frequency, in dB. For drawing curves and for tests.
    func magnitudeDB(at frequency: Float, sampleRate: Float) -> Float {
        let w = 2 * Float.pi * frequency / sampleRate
        let cw = cosf(w), sw = sinf(w), c2 = cosf(2 * w), s2 = sinf(2 * w)
        let nr = b0 + b1 * cw + b2 * c2, ni = -(b1 * sw + b2 * s2)
        let dr = 1 + a1 * cw + a2 * c2, di = -(a1 * sw + a2 * s2)
        let num = nr * nr + ni * ni, den = dr * dr + di * di
        return 10 * log10f(max(num / max(den, 1e-20), 1e-20))
    }
}

/// One filter over a stereo stream (transposed direct form II).
nonisolated struct StereoBiquad {
    var c = BiquadCoefficients.passThrough
    private var z1L: Float = 0, z2L: Float = 0, z1R: Float = 0, z2R: Float = 0

    mutating func reset() { z1L = 0; z2L = 0; z1R = 0; z2R = 0 }

    @inline(__always) mutating func process(_ l: Float, _ r: Float) -> (Float, Float) {
        let yl = c.b0 * l + z1L
        z1L = c.b1 * l - c.a1 * yl + z2L
        z2L = c.b2 * l - c.a2 * yl
        let yr = c.b0 * r + z1R
        z1R = c.b1 * r - c.a1 * yr + z2R
        z2R = c.b2 * r - c.a2 * yr
        return (yl, yr)
    }

    mutating func process(_ p: UnsafeMutablePointer<Float>, frames: Int) {
        if c == .passThrough { return }
        for i in 0..<frames {
            let (l, r) = process(p[2 * i], p[2 * i + 1])
            p[2 * i] = l
            p[2 * i + 1] = r
        }
    }
}

/// A filter over a single value, for detectors and the K-weighting of the loudness meter.
nonisolated struct MonoBiquad {
    var c = BiquadCoefficients.passThrough
    private var z1: Float = 0, z2: Float = 0

    mutating func reset() { z1 = 0; z2 = 0 }

    @inline(__always) mutating func process(_ x: Float) -> Float {
        let y = c.b0 * x + z1
        z1 = c.b1 * x - c.a1 * y + z2
        z2 = c.b2 * x - c.a2 * y
        return y
    }
}

// MARK: - Delay

/// A circular buffer for stereo frames. The length is fixed when it is made.
nonisolated final class StereoDelayLine {
    private let buffer: UnsafeMutablePointer<Float>
    private let capacity: Int
    private var write = 0

    init(maxFrames: Int) {
        capacity = max(maxFrames, 2)
        buffer = .allocate(capacity: capacity * 2)
        buffer.initialize(repeating: 0, count: capacity * 2)
    }

    deinit { buffer.deallocate() }

    func reset() {
        buffer.update(repeating: 0, count: capacity * 2)
        write = 0
    }

    @inline(__always) func push(_ l: Float, _ r: Float) {
        buffer[2 * write] = l
        buffer[2 * write + 1] = r
        write = write + 1 == capacity ? 0 : write + 1
    }

    /// The frame pushed `delay` frames ago (at least 1).
    @inline(__always) func tap(_ delay: Int) -> (Float, Float) {
        var index = write - max(1, min(delay, capacity - 1))
        if index < 0 { index += capacity }
        return (buffer[2 * index], buffer[2 * index + 1])
    }

    /// The same at a fractional delay, linearly interpolated.
    @inline(__always) func tap(fractional delay: Float) -> (Float, Float) {
        let clamped = DSP.clamp(delay, 1, Float(capacity - 2))
        let whole = Int(clamped), fraction = clamped - Float(whole)
        let a = tap(whole), b = tap(whole + 1)
        return (a.0 + (b.0 - a.0) * fraction, a.1 + (b.1 - a.1) * fraction)
    }

    var maxFrames: Int { capacity - 1 }
}

// MARK: - Meters

/// The values a meter publishes. Plain numbers, so the main thread can copy them in one go.
nonisolated struct Levels: Equatable {
    var peakL: Float = 0, peakR: Float = 0
    var rmsL: Float = 0, rmsR: Float = 0
    /// Frames since a sample reached full scale, so a display can hold the clip light.
    var clipped = false
    var momentary: Float = DSP.silence
    var shortTerm: Float = DSP.silence
    var integrated: Float = DSP.silence
    /// The most the peak has reached since the meter was last reset.
    var maxPeak: Float = 0

    var peakDB: Float { DSP.db(max(peakL, peakR)) }
    var rmsDB: Float { DSP.db(max(rmsL, rmsR)) }
}

/// ITU-R BS.1770 loudness: a shelf and a high-pass ("K" weighting), then the mean square.
nonisolated final class LevelMeter {
    private let published = OSAllocatedUnfairLock(initialState: Levels())
    private let sampleRate: Float
    private var shelfL = MonoBiquad(), shelfR = MonoBiquad(), rlbL = MonoBiquad(), rlbR = MonoBiquad()

    // Audio thread only.
    private var blockEnergy: Double = 0
    private var blockFrames = 0
    private let blockLength: Int
    private var recent = [Double](repeating: 0, count: 30) // the last 3 s in 100 ms blocks
    private var recentIndex = 0
    private var recentCount = 0
    private var maxPeak: Float = 0
    private var clipHold = 0

    /// Counts of 100 ms blocks by loudness, in steps of 0.1 LU from -70, for the integrated value.
    private static let histogramBins = 801
    private let histogram = UnsafeMutablePointer<UInt32>.allocate(capacity: histogramBins)
    private var windowEnergies = [Double](repeating: 0, count: 4)
    private var windowIndex = 0
    private var windowFilled = 0
    private var resetRequested = false

    init(sampleRate: Float) {
        self.sampleRate = sampleRate
        blockLength = max(Int(sampleRate / 10), 1)
        histogram.initialize(repeating: 0, count: Self.histogramBins)
        shelfL.c = BiquadCoefficients.highShelf(frequency: 1681.97, gainDB: 4.0, q: 0.7071752, sampleRate: sampleRate)
        shelfR.c = shelfL.c
        rlbL.c = BiquadCoefficients.highPass(frequency: 38.135, q: 0.5003, sampleRate: sampleRate)
        rlbR.c = rlbL.c
    }

    deinit { histogram.deallocate() }

    /// Asked from any thread; the audio thread clears at its next buffer.
    func reset() { published.withLock { $0.maxPeak = 0; $0.clipped = false }; resetRequested = true }

    var levels: Levels { published.withLock { $0 } }

    func process(_ p: UnsafePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        if resetRequested {
            resetRequested = false
            for i in 0..<Self.histogramBins { histogram[i] = 0 }
            windowFilled = 0
            maxPeak = 0
            clipHold = 0
        }

        var peakL: Float = 0, peakR: Float = 0
        var sumL: Float = 0, sumR: Float = 0
        vDSP_maxmgv(p, 2, &peakL, vDSP_Length(frames))
        vDSP_maxmgv(p + 1, 2, &peakR, vDSP_Length(frames))
        vDSP_svesq(p, 2, &sumL, vDSP_Length(frames))
        vDSP_svesq(p + 1, 2, &sumR, vDSP_Length(frames))

        for i in 0..<frames {
            let l = rlbL.process(shelfL.process(p[2 * i]))
            let r = rlbR.process(shelfR.process(p[2 * i + 1]))
            blockEnergy += Double(l * l + r * r)
            blockFrames += 1
            if blockFrames >= blockLength { finishBlock() }
        }

        maxPeak = max(maxPeak, peakL, peakR)
        if max(peakL, peakR) >= 0.999 { clipHold = Int(sampleRate * 2) } else { clipHold = max(0, clipHold - frames) }

        let n = Float(frames)
        let snapshot = momentaryAndShortTerm()
        let integrated = integratedLoudness()
        let clipped = clipHold > 0
        let top = maxPeak
        let rmsL = sqrtf(sumL / n), rmsR = sqrtf(sumR / n)
        _ = published.withLockIfAvailable { levels in
            levels.peakL = peakL
            levels.peakR = peakR
            levels.rmsL = rmsL
            levels.rmsR = rmsR
            levels.clipped = clipped || levels.clipped && clipHold > 0
            levels.maxPeak = top
            levels.momentary = snapshot.0
            levels.shortTerm = snapshot.1
            levels.integrated = integrated
        }
    }

    private func finishBlock() {
        let energy = blockEnergy / Double(blockFrames)
        blockEnergy = 0
        blockFrames = 0
        recent[recentIndex] = energy
        recentIndex = (recentIndex + 1) % recent.count
        recentCount = min(recentCount + 1, recent.count)

        // A 400 ms window every 100 ms, which is what the integrated measurement gates on.
        windowEnergies[windowIndex] = energy
        windowIndex = (windowIndex + 1) % 4
        windowFilled = min(windowFilled + 1, 4)
        if windowFilled == 4 {
            let mean = windowEnergies.reduce(0, +) / 4
            let loudness = Self.loudness(mean)
            if loudness > -70 {
                let bin = Int(((loudness + 70) * 10).rounded(.down))
                histogram[min(max(bin, 0), Self.histogramBins - 1)] += 1
            }
        }
    }

    static func loudness(_ meanSquare: Double) -> Float {
        meanSquare > 1e-10 ? Float(-0.691 + 10 * log10(meanSquare)) : DSP.silence
    }

    private func momentaryAndShortTerm() -> (Float, Float) {
        guard recentCount > 0 else { return (DSP.silence, DSP.silence) }
        var momentary = 0.0, shortTerm = 0.0
        let momentaryBlocks = min(4, recentCount)
        for i in 0..<recentCount {
            let value = recent[(recentIndex - 1 - i + recent.count * 2) % recent.count]
            shortTerm += value
            if i < momentaryBlocks { momentary += value }
        }
        return (Self.loudness(momentary / Double(momentaryBlocks)), Self.loudness(shortTerm / Double(recentCount)))
    }

    /// Two gates: nothing below -70 LUFS, then nothing more than 10 LU under what is left.
    private func integratedLoudness() -> Float {
        var total: UInt64 = 0
        var energy = 0.0
        for i in 0..<Self.histogramBins where histogram[i] > 0 {
            let count = Double(histogram[i])
            let loudness = Double(i) / 10 - 70 + 0.05
            energy += count * pow(10, (loudness + 0.691) / 10)
            total += UInt64(histogram[i])
        }
        guard total > 0 else { return DSP.silence }
        let relative = Float(-0.691 + 10 * log10(energy / Double(total))) - 10
        var gatedEnergy = 0.0
        var gatedCount = 0.0
        for i in 0..<Self.histogramBins where histogram[i] > 0 {
            let loudness = Double(i) / 10 - 70 + 0.05
            guard Float(loudness) >= relative else { continue }
            gatedEnergy += Double(histogram[i]) * pow(10, (loudness + 0.691) / 10)
            gatedCount += Double(histogram[i])
        }
        guard gatedCount > 0 else { return DSP.silence }
        return Float(-0.691 + 10 * log10(gatedEnergy / gatedCount))
    }
}

// MARK: - Gain

/// A level that arrives at its target over one buffer instead of jumping to it.
nonisolated struct GainRamp {
    private var current: Float = -1

    /// Multiplies `p` by the gain, moving from where it was to `target` across the buffer.
    mutating func apply(_ target: Float, to p: UnsafeMutablePointer<Float>, frames: Int) {
        let start = current < 0 ? target : current
        current = target
        if start == target {
            if target == 1 { return }
            var gain = target
            vDSP_vsmul(p, 1, &gain, p, 1, vDSP_Length(frames * 2))
            return
        }
        let step = (target - start) / Float(frames)
        for i in 0..<frames {
            let g = start + step * Float(i + 1)
            p[2 * i] *= g
            p[2 * i + 1] *= g
        }
    }
}
