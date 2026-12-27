//
//  Style.swift
//  Cutout
//
//  What the mixer's windows share: its colors (each means one thing), its icons, and the few
//  controls that every page uses. Spacing and type follow the settings window.
//

import AppKit
import SwiftUI

enum MX {
    static let radius: CGFloat = 11
    /// Selection and live routes.
    static let blue = Color.blue
    /// Sound that is present.
    static let signal = Color.green
    /// Warnings and solo.
    static let warn = Color.orange
    /// Recording, stop and clipping.
    static let record = Color.red
    /// Virtual devices and buses.
    static let purple = Color.purple

    static let fill = Color.primary.opacity(0.04)
    static let fillStrong = Color.primary.opacity(0.08)
    static let hairline = Color.primary.opacity(0.08)

    static let titleFont = Font.system(size: 21, weight: .semibold)
    static let sectionFont = Font.system(size: 13, weight: .semibold)
    static let labelFont = Font.system(size: 13)
    static let detailFont = Font.system(size: 11)
}

// MARK: Icons

/// An application's own icon.
struct AppIconView: View {
    let bundleID: String
    var size: CGFloat = 32
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable().interpolation(.high) }
            else { RoundedRectangle(cornerRadius: size * 0.22).fill(MX.fillStrong).overlay(Image(systemName: "app.dashed").font(.system(size: size * 0.45)).foregroundStyle(.secondary)) }
        }
        .frame(width: size, height: size)
        .task(id: bundleID) { icon = AppIcons.icon(for: bundleID) }
    }
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]
    static func icon(for bundleID: String) -> NSImage? {
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = image
        return image
    }
}

/// A colored rounded square with a symbol in it, the way the settings sidebar draws its icons.
struct IconBadge: View {
    let symbol: String
    var color: Color = .gray
    var size: CGFloat = 28
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

enum DeviceSymbol {
    static func name(for device: AudioDeviceInfo?, output: Bool) -> String {
        guard let device else { return output ? "speaker.slash" : "mic.slash" }
        let name = device.name.lowercased()
        if name.contains("airpods") { return output ? "airpods" : "mic.fill" }
        if name.contains("headphone") || name.contains("headset") || name.contains("beats") || name.contains("buds") { return output ? "headphones" : "mic.fill" }
        switch device.transport {
        case .hdmi, .displayPort: return "display"
        case .airPlay: return "airplayaudio"
        case .bluetooth: return output ? "headphones" : "mic.fill"
        case .builtIn:
            if output { return name.contains("headphone") ? "headphones" : "laptopcomputer" }
            return "mic.fill"
        case .aggregate: return "square.stack.3d.up.fill"
        case .virtual: return output ? "hifispeaker.fill" : "mic.fill"
        case .usb, .thunderbolt, .firewire, .pci, .other:
            if device.inputChannels > 2 && device.outputChannels > 2 { return "pianokeys.inverse" }
            if output { return name.contains("speaker") ? "hifispeaker.fill" : "hifispeaker.2.fill" }
            return "mic.fill"
        }
    }
}

/// A device's own symbol; a virtual one is purple and wears a small cube.
struct DeviceIcon: View {
    let device: AudioDeviceInfo?
    var output = true
    var size: CGFloat = 32
    var virtual: Bool { device?.transport == .virtual }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            IconBadge(symbol: DeviceSymbol.name(for: device, output: output),
                      color: virtual ? MX.purple.opacity(0.6) : (device == nil ? .gray : Color(nsColor: .systemGray)), size: size)
            if virtual {
                Image(systemName: "cube.transparent.fill")
                    .font(.system(size: size * 0.32, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(2)
                    .background(MX.purple.opacity(0.8), in: Circle())
                    .overlay(Circle().stroke(.background, lineWidth: 1.5))
                    .offset(x: size * 0.15, y: size * 0.15)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The icon of whatever a channel is.
struct ChannelIcon: View {
    @ObservedObject var engine: AudioEngine
    let endpoint: String
    var size: CGFloat = 32

    var body: some View {
        if let bundle = Endpoint.value(endpoint, prefix: "app:") {
            AppIconView(bundleID: bundle, size: size)
        } else if let uid = Endpoint.value(endpoint, prefix: "in:") {
            DeviceIcon(device: engine.device(uid: uid), output: false, size: size)
        } else if let uid = Endpoint.value(endpoint, prefix: "dev:") {
            if uid == "default" { IconBadge(symbol: "speaker.wave.2.fill", color: MX.blue, size: size) }
            else { DeviceIcon(device: engine.device(uid: uid), output: true, size: size) }
        } else if endpoint.hasPrefix("bus:") {
            IconBadge(symbol: "arrow.triangle.merge", color: MX.purple, size: size)
        } else if let id = Endpoint.value(endpoint, prefix: "clip:") {
            let clip = engine.config.clips.first { $0.id == id }
            IconBadge(symbol: clip?.symbol ?? "waveform", color: ClipColor.color(clip?.color ?? "blue"), size: size)
        } else if endpoint == Endpoint.rest {
            IconBadge(symbol: "speaker.wave.2.fill", color: .gray, size: size)
        } else {
            IconBadge(symbol: "questionmark", color: .gray, size: size)
        }
    }
}

enum ClipColor {
    static let names = ["blue", "purple", "pink", "red", "orange", "yellow", "green", "teal", "gray"]
    static func color(_ name: String) -> Color {
        switch name {
        case "purple": return .purple
        case "pink": return .pink
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "teal": return .teal
        case "gray": return .gray
        default: return .blue
        }
    }
}

// MARK: Surfaces

extension View {
    /// The quiet fill that groups things, with the settings window's corner.
    func mixerGroup(_ fill: Color = MX.fill, radius: CGFloat = MX.radius) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    var message: String = ""
    var action: (title: String, run: () -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.tertiary)
            Text(title).font(.system(size: 15, weight: .semibold))
            if !message.isEmpty {
                Text(message).font(MX.detailFont).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 320)
            }
            if let action { Button(action.title, action: action.run).buttonStyle(.borderedProminent).controlSize(.regular).padding(.top, 4) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}

/// A small label that says what state something is in.
struct StatusPill: View {
    let text: String
    var color: Color = .secondary
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
    }
}

/// A toggle that looks like a small square button: M, S, and the like.
struct LetterToggle: View {
    let label: String
    let isOn: Bool
    let tint: Color
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .frame(width: 28, height: 22)
                .foregroundStyle(isOn ? Color.white : .secondary)
                .background(isOn ? tint : MX.fillStrong, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .animation(.easeOut(duration: 0.12), value: isOn)
    }
}

/// A mute-style toggle drawn with a symbol; `dot` marks that something is set (effects on).
struct IconToggle: View {
    let symbol: String
    let isOn: Bool
    let tint: Color
    let help: String
    var dot = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 22)
                .foregroundStyle(isOn ? Color.white : (dot ? tint : .secondary))
                .background(isOn ? tint : MX.fillStrong, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .animation(.easeOut(duration: 0.12), value: isOn)
    }
}

/// The fader's marks. The slider is squared into gain, so a mark sits where its dB lands.
struct FaderScale: View {
    private let marks: [(Double, String)] = [(1, "0"), (0.5, "−12"), (0.25, "−24"), (0.0625, "−48"), (0, "−∞")]
    var body: some View {
        GeometryReader { proxy in
            let usable = max(proxy.size.height - 18, 1)
            ForEach(marks, id: \.1) { fraction, label in
                HStack(spacing: 2) {
                    Text(label).font(.system(size: 8).monospacedDigit()).lineLimit(1).fixedSize().foregroundStyle(fraction == 1 ? .secondary : .tertiary)
                    Rectangle().fill(fraction == 1 ? Color.secondary : Color.secondary.opacity(0.4)).frame(width: 4, height: 1)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .position(x: proxy.size.width / 2, y: proxy.size.height - (9 + usable * fraction))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Level reading

/// What a meter draws: the levels and the peak that is held a moment.
struct LevelReading: Equatable {
    var levels = Levels()
    var heldL: Float = 0
    var heldR: Float = 0
    var clipped = false
}

/// Redraws on a timer for as long as it is shown, and tells the engine somebody is looking.
struct LiveLevels<Content: View>: View {
    let engine: AudioEngine
    let endpoint: String
    @ViewBuilder var content: (LevelReading, @escaping () -> Void) -> Content
    @State private var reading = LevelReading()

    var body: some View {
        content(reading) { reading.clipped = false; engine.bank.meter(endpoint)?.reset() }
            .onAppear { engine.meterViewAppeared() }
            .onDisappear { engine.meterViewDisappeared() }
            .task(id: endpoint) {
                while !Task.isCancelled {
                    let levels = engine.levels(of: endpoint)
                    var next = reading
                    next.levels = levels
                    next.heldL = max(levels.peakL, reading.heldL * 0.93)
                    next.heldR = max(levels.peakR, reading.heldR * 0.93)
                    if levels.clipped || levels.peakL >= 0.999 || levels.peakR >= 0.999 { next.clipped = true }
                    if next != reading { reading = next }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
    }
}

/// A stereo meter: the level as a bar, the peak as a tick, and a light that stays on after a clip.
struct MeterView: View {
    let reading: LevelReading
    var vertical = true
    var thickness: CGFloat = 5
    var showClip = true
    var onResetClip: () -> Void = {}

    private func fraction(_ linear: Float) -> CGFloat { CGFloat(min(max((DSP.db(linear) + 60) / 60, 0), 1)) }

    private func color(_ linear: Float) -> Color {
        let db = DSP.db(linear)
        return db > -1 ? MX.record : (db > -9 ? MX.warn : MX.signal)
    }

    var body: some View {
        VStack(spacing: 3) {
            if showClip && vertical {
                Button(action: onResetClip) {
                    Circle().fill(reading.clipped ? MX.record : MX.fillStrong).frame(width: 7, height: 7)
                }.buttonStyle(.plain).help(reading.clipped ? "It clipped. Click to clear." : "No clipping")
            }
            (vertical ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))) {
                bar(rms: reading.levels.rmsL, peak: reading.levels.peakL, held: reading.heldL)
                bar(rms: reading.levels.rmsR, peak: reading.levels.peakR, held: reading.heldR)
            }
        }
    }

    private func bar(rms: Float, peak: Float, held: Float) -> some View {
        GeometryReader { proxy in
            let length = vertical ? proxy.size.height : proxy.size.width
            let level = max(length * fraction(rms), 0)
            let peakAt = length * fraction(held)
            ZStack(alignment: vertical ? .bottom : .leading) {
                Capsule().fill(MX.fillStrong)
                Capsule().fill(color(peak))
                    .frame(width: vertical ? nil : level, height: vertical ? level : nil)
                Rectangle().fill(.white.opacity(held > 0.001 ? 0.85 : 0))
                    .frame(width: vertical ? nil : 1.5, height: vertical ? 1.5 : nil)
                    .offset(x: vertical ? 0 : peakAt, y: vertical ? -peakAt : 0)
            }
            .clipShape(Capsule())
        }
        .frame(width: vertical ? thickness : nil, height: vertical ? nil : thickness)
    }
}

func formatDB(_ value: Float) -> String { value <= -99 ? "−∞" : String(format: "%.1f", value) }

// MARK: Fader

/// A level control with a soft track. Double-click or Option-click puts it back to its resting
/// position; the number beside it can be clicked and typed over.
struct Fader: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var resting: Double = 1
    var vertical = true
    var tint: Color = MX.blue
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var dragging = false
    @State private var justPressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let inset: CGFloat = 9

    var body: some View {
        GeometryReader { proxy in
            let length = vertical ? proxy.size.height : proxy.size.width
            let usable = max(length - 2 * inset, 1)
            let fraction = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let along = inset + usable * min(max(fraction, 0), 1)
            ZStack {
                Capsule().fill(MX.fillStrong)
                    .frame(width: vertical ? 6 : nil, height: vertical ? nil : 6)
                Capsule().fill(tint.opacity(0.9))
                    .frame(width: vertical ? 6 : along, height: vertical ? along : 6)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: vertical ? .bottom : .leading)
                Circle().fill(.white)
                    .frame(width: 18, height: 18)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .scaleEffect(dragging ? 1.12 : 1)
                    .position(x: vertical ? proxy.size.width / 2 : along, y: vertical ? proxy.size.height - along : proxy.size.height / 2)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            // The thumb glides when the value jumps (a click on the track, a reset, a typed number)
            // and follows the pointer exactly while it is being dragged.
            .animation(reduceMotion || (dragging && !justPressed) ? nil : .smooth(duration: 0.22), value: value)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !dragging {
                        dragging = true; justPressed = true; onEditingChanged(true)
                        DispatchQueue.main.async { justPressed = false }
                        if NSEvent.modifierFlags.contains(.option) { value = resting; return }
                    }
                    let raw = vertical ? (proxy.size.height - drag.location.y - inset) / usable : (drag.location.x - inset) / usable
                    let clamped = min(max(Double(raw), 0), 1)
                    value = range.lowerBound + clamped * (range.upperBound - range.lowerBound)
                }
                .onEnded { _ in dragging = false; onEditingChanged(false) })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = resting })
        }
        .frame(width: vertical ? 22 : nil, height: vertical ? nil : 22)
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
    }
}

/// A number that can be clicked and typed over.
struct EditableNumber: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var unit = "%"
    /// What the stored value is multiplied by to show it.
    var scale = 100.0
    var width: CGFloat = 44
    @State private var editing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if editing {
                TextField("", text: $text)
                    .textFieldStyle(.plain).multilineTextAlignment(.center).focused($focused)
                    .onSubmit(commit)
                    .onChange(of: focused) { if !focused { commit() } }
            } else {
                Text(String(format: scale == 100 ? "%.0f" : "%.1f", value * scale) + unit)
                    .onTapGesture { text = String(format: "%.0f", value * scale); editing = true; focused = true }
            }
        }
        .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
        .frame(width: width, height: 20)
        .background(editing ? MX.fillStrong : .clear, in: RoundedRectangle(cornerRadius: 5))
        .help("Click to type a number")
    }

    private func commit() {
        guard editing else { return }
        editing = false
        if let number = Double(text.replacingOccurrences(of: unit, with: "").trimmingCharacters(in: .whitespaces)) {
            value = min(max(number / scale, range.lowerBound), range.upperBound)
        }
    }
}
