//
//  AudioFileLoader.swift
//  Cutout
//
//  Reads an audio file into two channels of Floats at a chosen sample rate: impulse responses,
//  soundboard clips and recordings being played back.
//

import AVFoundation

nonisolated enum AudioFileLoader {
    struct Samples {
        var left: [Float]
        var right: [Float]
        var sampleRate: Double
        var frames: Int { left.count }
        var duration: Double { Double(frames) / sampleRate }
    }

    /// `sampleRate` of nil keeps the file's own. The channels are the first two; a mono file is
    /// used for both sides.
    static func read(_ url: URL, sampleRate: Double?, channels: Int = 2, maxFrames: Int = Int.max) -> Samples? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let source = file.processingFormat
        let rate = sampleRate ?? source.sampleRate
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false),
              let converter = AVAudioConverter(from: source, to: target) else { return nil }

        let ratio = rate / source.sampleRate
        let wantedOutput = Int(min(Double(maxFrames), Double(file.length) * ratio + 16))
        var left: [Float] = [], right: [Float] = []
        left.reserveCapacity(wantedOutput)
        right.reserveCapacity(wantedOutput)

        let chunk: AVAudioFrameCount = 16384
        guard let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: chunk),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(chunk) * max(ratio, 1)) + 64) else { return nil }

        var finished = false
        while left.count < maxFrames {
            output.frameLength = 0
            var failure: NSError?
            let status = converter.convert(to: output, error: &failure) { _, status in
                if finished { status.pointee = .endOfStream; return nil }
                input.frameLength = 0
                do { try file.read(into: input, frameCount: chunk) } catch { finished = true; status.pointee = .endOfStream; return nil }
                if input.frameLength == 0 { finished = true; status.pointee = .endOfStream; return nil }
                status.pointee = .haveData
                return input
            }
            if status == .error || failure != nil { return nil }
            let count = Int(output.frameLength)
            if count > 0, let data = output.floatChannelData {
                left.append(contentsOf: UnsafeBufferPointer(start: data[0], count: count))
                right.append(contentsOf: UnsafeBufferPointer(start: data[1], count: count))
            }
            if status == .endOfStream || count == 0 && finished { break }
        }
        if left.count > maxFrames {
            left.removeLast(left.count - maxFrames)
            right.removeLast(right.count - maxFrames)
        }
        return left.isEmpty ? nil : Samples(left: left, right: right, sampleRate: rate)
    }
}
