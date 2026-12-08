import Accelerate
import Foundation

/// Turns raw samples into a few bar levels between 0 and 1.
/// Only ever used from the audio queue, so it needs no locking.
nonisolated final class SpectrumAnalyzer {
    static let bandCount = 6

    private static let size = 1024
    private static let log2Size = vDSP_Length(10)
    /// Band edges in Hz, spaced roughly the way we hear pitch.
    private static let edges: [Double] = [40, 120, 300, 750, 1800, 4500, 12000]
    /// How many dB below a band's recent peak still shows on its bar.
    private static let visibleRange: Float = 28

    private let setup = vDSP_create_fftsetup(SpectrumAnalyzer.log2Size, FFTRadix(kFFTRadix2))
    private var window = [Float](repeating: 0, count: SpectrumAnalyzer.size)
    private var history = [Float](repeating: 0, count: SpectrumAnalyzer.size)
    private var peaks = [Float](repeating: -45, count: SpectrumAnalyzer.bandCount)
    private var levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private var samplesSinceUpdate = 0

    var sampleRate: Double = 48_000

    init() {
        vDSP_hann_window(&window, vDSP_Length(Self.size), Int32(vDSP_HANN_NORM))
    }

    deinit {
        if let setup { vDSP_destroy_fftsetup(setup) }
    }

    /// Returns new levels about 30 times a second, and nil in between.
    func process(_ samples: [Float]) -> [Float]? {
        guard !samples.isEmpty else { return nil }

        if samples.count >= Self.size {
            history = Array(samples.suffix(Self.size))
        } else {
            history.removeFirst(samples.count)
            history.append(contentsOf: samples)
        }

        samplesSinceUpdate += samples.count
        guard samplesSinceUpdate >= Int(sampleRate / 30) else { return nil }
        samplesSinceUpdate = 0
        return analyze()
    }

    private func analyze() -> [Float] {
        guard let setup else { return levels }

        var loudness: Float = 0
        vDSP_rmsqv(history, 1, &loudness, vDSP_Length(Self.size))
        if loudness < 0.0002 {
            levels = levels.map { $0 * 0.7 < 0.02 ? 0 : $0 * 0.7 }
            return levels
        }

        let half = Self.size / 2
        var windowed = [Float](repeating: 0, count: Self.size)
        vDSP_vmul(history, 1, window, 1, &windowed, 1, vDSP_Length(Self.size))

        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        var magnitudes = [Float](repeating: 0, count: half)

        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                windowed.withUnsafeBytes { raw in
                    vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2Size, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(half))
            }
        }

        let hertzPerBin = sampleRate / Double(Self.size)

        for band in 0..<Self.bandCount {
            let low = min(max(Int(Self.edges[band] / hertzPerBin), 1), half - 1)
            let high = min(max(Int(Self.edges[band + 1] / hertzPerBin), low + 1), half)

            var strongest: Float = 0
            for bin in low..<high {
                strongest = max(strongest, magnitudes[bin])
            }
            let decibels = 20 * log10(strongest / Float(Self.size) + 1e-9)

            // Each band is scaled against its own recent peak, so quiet songs and quiet highs still move.
            peaks[band] = max(decibels, peaks[band] - 0.2, -55)
            let target = min(max((decibels - (peaks[band] - Self.visibleRange)) / Self.visibleRange, 0), 1)

            // Jump up quickly, fall back gently.
            let weight: Float = target > levels[band] ? 0.75 : 0.3
            levels[band] += (target - levels[band]) * weight
        }

        return levels
    }
}
