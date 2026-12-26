//
//  EffectSpec.swift
//  Cutout
//
//  What an effect is, as data: its kind and its numbers. The settings, profiles, the network and
//  the local API all describe effects this way, and `makeEffect` turns the description into the
//  code that runs on the audio thread.
//

import Foundation

nonisolated struct ParamDef {
    let key: String
    let title: String
    let min: Float
    let max: Float
    let initial: Float
    let unit: String
    /// True for frequencies and times, which are felt on a log scale.
    var logarithmic = false
    var step: Float = 0
    /// Shown as a switch, or a short list, instead of a slider.
    var options: [String] = []

    init(_ key: String, _ title: String, _ min: Float, _ max: Float, _ initial: Float, _ unit: String = "",
         log: Bool = false, step: Float = 0, options: [String] = []) {
        self.key = key; self.title = title; self.min = min; self.max = max; self.initial = initial
        self.unit = unit; self.logarithmic = log; self.step = step; self.options = options
    }
}

nonisolated enum EffectCategory: String, CaseIterable {
    case tone = "Tone", dynamics = "Dynamics", voice = "Voice", spatial = "Spatial", time = "Time and Space", creative = "Creative", plugin = "Plug-ins"
}

nonisolated enum EffectKind: String, Codable, CaseIterable, Identifiable {
    case eq10, parametricEQ, highPass, lowPass
    case compressor, limiter, gate, noiseSuppression, agc, normalize, ducker
    case widener, crossfeed, surround
    case reverb, delay, pitch
    case chorus, tremolo, bitcrusher
    case convolution
    case audioUnit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .eq10: return "Graphic EQ"
        case .parametricEQ: return "Parametric EQ"
        case .highPass: return "High-Pass Filter"
        case .lowPass: return "Low-Pass Filter"
        case .compressor: return "Compressor"
        case .limiter: return "Limiter"
        case .gate: return "Noise Gate"
        case .noiseSuppression: return "Noise Suppression"
        case .agc: return "Automatic Gain Control"
        case .normalize: return "Normalizer"
        case .ducker: return "Ducking"
        case .widener: return "Stereo Widener"
        case .crossfeed: return "Headphone Crossfeed"
        case .surround: return "Surround Matrix"
        case .reverb: return "Reverb"
        case .delay: return "Delay"
        case .pitch: return "Pitch Shifter"
        case .chorus: return "Chorus"
        case .tremolo: return "Tremolo"
        case .bitcrusher: return "Bitcrusher"
        case .convolution: return "Convolution / Headphone Correction"
        case .audioUnit: return "Audio Unit"
        }
    }

    var summary: String {
        switch self {
        case .eq10: return "Ten fixed bands from 31 Hz to 16 kHz."
        case .parametricEQ: return "Up to ten filters you place yourself. Imports AutoEq headphone corrections."
        case .highPass: return "Removes low rumble."
        case .lowPass: return "Removes harsh highs."
        case .compressor: return "Turns down what is too loud."
        case .limiter: return "A ceiling that sound can't pass."
        case .gate: return "Silences the signal while it is quiet."
        case .noiseSuppression: return "Quiets steady background noise such as fans and hiss. An adaptive expander, not a neural model."
        case .agc: return "Keeps the level steady by raising and lowering the gain."
        case .normalize: return "Slowly moves the level to a target loudness."
        case .ducker: return "Turns this down while another source is playing."
        case .widener: return "Makes the stereo image wider or narrower."
        case .crossfeed: return "Blends a little of each side into the other, so headphones sound more like speakers."
        case .surround: return "Spreads the difference between the sides around you, like a surround matrix."
        case .reverb: return "The sound of a room."
        case .delay: return "Echoes."
        case .pitch: return "Moves the pitch up or down without changing the speed."
        case .chorus: return "Thickens the sound with a slightly detuned copy."
        case .tremolo: return "Makes the volume pulse."
        case .bitcrusher: return "Lo-fi: fewer bits and a lower sample rate."
        case .convolution: return "Applies an impulse response: a room, a speaker or a headphone correction (WAV)."
        case .audioUnit: return "An Audio Unit plug-in installed on this Mac."
        }
    }

    var category: EffectCategory {
        switch self {
        case .eq10, .parametricEQ, .highPass, .lowPass: return .tone
        case .compressor, .limiter, .gate, .agc, .normalize, .ducker: return .dynamics
        case .noiseSuppression: return .voice
        case .widener, .crossfeed, .surround: return .spatial
        case .reverb, .delay, .pitch, .convolution: return .time
        case .chorus, .tremolo, .bitcrusher: return .creative
        case .audioUnit: return .plugin
        }
    }

    static let eqFrequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let peqBands = 10
    static let peqDefaultFrequencies: [Float] = [60, 150, 400, 1000, 2500, 6000, 12000, 80, 3000, 9000]

    var params: [ParamDef] {
        switch self {
        case .eq10:
            let names = ["31 Hz", "62 Hz", "125 Hz", "250 Hz", "500 Hz", "1 kHz", "2 kHz", "4 kHz", "8 kHz", "16 kHz"]
            return names.enumerated().map { ParamDef("band\($0.offset)", $0.element, -12, 12, 0, "dB", step: 0.5) }
                + [ParamDef("preamp", "Preamp", -12, 12, 0, "dB", step: 0.5)]
        case .parametricEQ:
            var list = [ParamDef("preamp", "Preamp", -24, 12, 0, "dB", step: 0.1)]
            for band in 0..<Self.peqBands {
                list.append(ParamDef("type\(band)", "Type \(band + 1)", 0, 3, 3, "", step: 1, options: ["Peak", "Low Shelf", "High Shelf", "Off"]))
                list.append(ParamDef("freq\(band)", "Frequency \(band + 1)", 20, 20000, Self.peqDefaultFrequencies[band], "Hz", log: true))
                list.append(ParamDef("gain\(band)", "Gain \(band + 1)", -18, 18, 0, "dB", step: 0.1))
                list.append(ParamDef("q\(band)", "Q \(band + 1)", 0.1, 10, 1, "", log: true))
            }
            return list
        case .highPass:
            return [ParamDef("freq", "Frequency", 20, 2000, 80, "Hz", log: true),
                    ParamDef("q", "Resonance", 0.3, 2, 0.707),
                    ParamDef("order", "Slope", 0, 1, 1, "", step: 1, options: ["12 dB per octave", "24 dB per octave"])]
        case .lowPass:
            return [ParamDef("freq", "Frequency", 1000, 20000, 12000, "Hz", log: true),
                    ParamDef("q", "Resonance", 0.3, 2, 0.707),
                    ParamDef("order", "Slope", 0, 1, 1, "", step: 1, options: ["12 dB per octave", "24 dB per octave"])]
        case .compressor:
            return [ParamDef("threshold", "Threshold", -60, 0, -18, "dB", step: 0.5),
                    ParamDef("ratio", "Ratio", 1, 20, 3, ":1", log: true, step: 0.1),
                    ParamDef("attack", "Attack", 0.1, 200, 10, "ms", log: true),
                    ParamDef("release", "Release", 10, 2000, 120, "ms", log: true),
                    ParamDef("knee", "Knee", 0, 24, 6, "dB", step: 0.5),
                    ParamDef("makeup", "Make-up Gain", 0, 24, 0, "dB", step: 0.5),
                    ParamDef("mix", "Mix", 0, 1, 1, "%")]
        case .limiter:
            return [ParamDef("ceiling", "Ceiling", -20, 0, -1, "dB", step: 0.1),
                    ParamDef("release", "Release", 5, 1000, 80, "ms", log: true),
                    ParamDef("makeup", "Input Gain", 0, 24, 0, "dB", step: 0.5)]
        case .gate:
            return [ParamDef("threshold", "Threshold", -90, 0, -50, "dB", step: 0.5),
                    ParamDef("attack", "Attack", 0.1, 100, 2, "ms", log: true),
                    ParamDef("hold", "Hold", 0, 500, 50, "ms"),
                    ParamDef("release", "Release", 5, 2000, 150, "ms", log: true),
                    ParamDef("range", "Reduction", 0, 90, 80, "dB", step: 1)]
        case .noiseSuppression:
            return [ParamDef("strength", "Strength", 0, 1, 0.6, "%"),
                    ParamDef("reduction", "Maximum Reduction", 3, 30, 18, "dB", step: 1),
                    ParamDef("release", "Release", 20, 1000, 200, "ms", log: true)]
        case .agc:
            return [ParamDef("target", "Target Level", -40, -3, -18, "dB", step: 0.5),
                    ParamDef("maxGain", "Most Boost", 0, 30, 18, "dB", step: 0.5),
                    ParamDef("maxCut", "Most Cut", 0, 30, 12, "dB", step: 0.5),
                    ParamDef("speed", "Speed", 0, 1, 0.5, "%"),
                    ParamDef("floor", "Ignore Below", -90, -30, -55, "dB", step: 1)]
        case .normalize:
            return [ParamDef("target", "Target Loudness", -30, -6, -16, "dB", step: 0.5),
                    ParamDef("maxGain", "Most Boost", 0, 24, 12, "dB", step: 0.5),
                    ParamDef("maxCut", "Most Cut", 0, 24, 12, "dB", step: 0.5)]
        case .ducker:
            return [ParamDef("threshold", "Trigger Level", -60, 0, -35, "dB", step: 0.5),
                    ParamDef("amount", "Reduction", -40, 0, -12, "dB", step: 0.5),
                    ParamDef("attack", "Attack", 1, 500, 30, "ms", log: true),
                    ParamDef("release", "Release", 20, 3000, 500, "ms", log: true)]
        case .widener:
            return [ParamDef("width", "Width", 0, 2, 1.4, "%"),
                    ParamDef("bassMono", "Keep Bass Centred Below", 20, 400, 20, "Hz", log: true)]
        case .crossfeed:
            return [ParamDef("amount", "Amount", 0, 1, 0.45, "%"),
                    ParamDef("cutoff", "Cut-off", 300, 2000, 700, "Hz", log: true)]
        case .surround:
            return [ParamDef("amount", "Amount", 0, 1, 0.5, "%"),
                    ParamDef("delay", "Delay", 5, 40, 15, "ms")]
        case .reverb:
            return [ParamDef("room", "Room Size", 0, 1, 0.55, "%"),
                    ParamDef("damping", "Damping", 0, 1, 0.5, "%"),
                    ParamDef("width", "Width", 0, 1, 1, "%"),
                    ParamDef("predelay", "Pre-delay", 0, 120, 12, "ms"),
                    ParamDef("mix", "Mix", 0, 1, 0.22, "%")]
        case .delay:
            return [ParamDef("time", "Time", 1, 2000, 350, "ms", log: true),
                    ParamDef("feedback", "Feedback", 0, 0.95, 0.35, "%"),
                    ParamDef("tone", "Tone", 500, 18000, 6000, "Hz", log: true),
                    ParamDef("pingpong", "Ping-pong", 0, 1, 0, "", step: 1, options: ["Off", "On"]),
                    ParamDef("mix", "Mix", 0, 1, 0.3, "%")]
        case .pitch:
            return [ParamDef("semitones", "Pitch", -12, 12, 0, "st", step: 0.5),
                    ParamDef("mix", "Mix", 0, 1, 1, "%")]
        case .chorus:
            return [ParamDef("rate", "Rate", 0.05, 5, 0.6, "Hz", log: true),
                    ParamDef("depth", "Depth", 0, 1, 0.5, "%"),
                    ParamDef("mix", "Mix", 0, 1, 0.4, "%")]
        case .tremolo:
            return [ParamDef("rate", "Rate", 0.2, 20, 5, "Hz", log: true),
                    ParamDef("depth", "Depth", 0, 1, 0.5, "%")]
        case .bitcrusher:
            return [ParamDef("bits", "Bits", 2, 16, 8, "", step: 1),
                    ParamDef("downsample", "Sample Rate Reduction", 1, 32, 1, "×", step: 1),
                    ParamDef("mix", "Mix", 0, 1, 1, "%")]
        case .convolution:
            return [ParamDef("mix", "Mix", 0, 1, 1, "%"),
                    ParamDef("gain", "Gain", -24, 12, 0, "dB", step: 0.5)]
        case .audioUnit:
            return []
        }
    }

    static let maxParams = 64
}

/// One effect in a chain.
nonisolated struct EffectSpec: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: EffectKind
    var values: [Float]
    var bypass = false
    /// Things that aren't numbers: an impulse response's path, the source a ducker listens to,
    /// the identity and saved state of a plug-in.
    var text: [String: String] = [:]

    init(kind: EffectKind, values: [Float]? = nil) {
        self.kind = kind
        self.values = values ?? kind.params.map(\.initial)
    }

    /// A value by its key, or the default if this description doesn't have it (a newer version
    /// may have added one).
    func value(_ key: String) -> Float {
        let defs = kind.params
        guard let index = defs.firstIndex(where: { $0.key == key }) else { return 0 }
        return index < values.count ? values[index] : defs[index].initial
    }

    mutating func set(_ key: String, _ value: Float) {
        let defs = kind.params
        guard let index = defs.firstIndex(where: { $0.key == key }) else { return }
        while values.count < defs.count { values.append(defs[values.count].initial) }
        values[index] = min(max(value, defs[index].min), defs[index].max)
    }

    /// The numbers padded with defaults for anything missing.
    var paddedValues: [Float] {
        let defs = kind.params
        return defs.enumerated().map { $0.offset < values.count ? values[$0.offset] : $0.element.initial }
    }

    /// Changing only the numbers can be done while the effect runs. Anything else needs a new one.
    func sameShape(as other: EffectSpec) -> Bool {
        id == other.id && kind == other.kind && text == other.text
    }
}

/// The filters an AutoEq text file describes ("Filter 1: ON PK Fc 105 Hz Gain -2.3 dB Q 0.7").
nonisolated enum AutoEqImport {
    static func parse(_ text: String) -> EffectSpec? {
        var spec = EffectSpec(kind: .parametricEQ)
        var band = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let line = String(line)
            if line.lowercased().hasPrefix("preamp") {
                if let value = numbers(in: line).first { spec.set("preamp", Float(value)) }
                continue
            }
            guard line.contains("Filter"), line.contains(" ON "), band < EffectKind.peqBands else { continue }
            let tokens = line.split(separator: " ").map(String.init)
            guard let typeIndex = tokens.firstIndex(of: "ON"), typeIndex + 1 < tokens.count else { continue }
            let type: Float
            switch tokens[typeIndex + 1] {
            case "PK", "PEQ": type = 0
            case "LSC", "LS": type = 1
            case "HSC", "HS": type = 2
            default: continue
            }
            func after(_ key: String) -> Float? {
                guard let i = tokens.firstIndex(of: key), i + 1 < tokens.count else { return nil }
                return Float(tokens[i + 1])
            }
            guard let frequency = after("Fc"), let gain = after("Gain") else { continue }
            spec.set("type\(band)", type)
            spec.set("freq\(band)", frequency)
            spec.set("gain\(band)", gain)
            spec.set("q\(band)", after("Q") ?? 0.7)
            band += 1
        }
        return band > 0 ? spec : nil
    }

    private static func numbers(in text: String) -> [Double] {
        text.split(whereSeparator: { !"-0123456789.".contains($0) }).compactMap { Double($0) }
    }
}
