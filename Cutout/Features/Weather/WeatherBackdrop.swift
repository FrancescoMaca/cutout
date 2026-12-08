//
//  WeatherBackdrop.swift
//  Cutout
//
//  The sky behind the Weather page. It's black at the top, to join the notch, and takes on the
//  weather further down. It only draws while the page is open.
//

import SwiftUI

/// The looks the sky can have. 
enum WeatherScene: String {
    case clear, partlyCloudy, cloudy, fog, rain, snow, storm

    /// From the WMO weather codes that Open-Meteo returns.
    init(code: Int) {
        switch code {
        case 0: self = .clear
        case 1, 2: self = .partlyCloudy
        case 45, 48: self = .fog
        case 51...67, 80...82: self = .rain
        case 71...77, 85, 86: self = .snow
        case 95...99: self = .storm
        default: self = .cloudy
        }
    }

    /// The colors from top to bottom. All stay dark enough for white text.
    func colors(isDay: Bool) -> [Color] {
        switch self {
        case .clear:
            return isDay ? [rgb(12, 36, 70), rgb(30, 84, 142), rgb(66, 124, 176)]
                : [rgb(5, 8, 24), rgb(14, 22, 54), rgb(34, 44, 86)]
        case .partlyCloudy:
            return isDay ? [rgb(14, 34, 60), rgb(36, 76, 118), rgb(78, 112, 146)]
                : [rgb(8, 11, 24), rgb(22, 30, 52), rgb(46, 56, 80)]
        case .cloudy:
            return isDay ? [rgb(24, 29, 37), rgb(50, 59, 70), rgb(78, 88, 100)]
                : [rgb(13, 15, 21), rgb(27, 31, 41), rgb(45, 50, 62)]
        case .fog:
            return isDay ? [rgb(34, 39, 44), rgb(66, 73, 79), rgb(94, 101, 106)]
                : [rgb(17, 19, 24), rgb(36, 40, 47), rgb(58, 63, 71)]
        case .rain:
            return isDay ? [rgb(13, 23, 37), rgb(25, 47, 70), rgb(42, 70, 96)]
                : [rgb(6, 12, 23), rgb(13, 28, 46), rgb(25, 44, 66)]
        case .snow:
            return isDay ? [rgb(28, 40, 58), rgb(58, 76, 102), rgb(92, 112, 138)]
                : [rgb(11, 17, 32), rgb(28, 40, 66), rgb(52, 68, 98)]
        case .storm:
            return [rgb(8, 8, 17), rgb(25, 24, 46), rgb(44, 41, 68)]
        }
    }

    private func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        Color(red: red / 255, green: green / 255, blue: blue / 255)
    }

    /// Falling things need more frames a second than drifting ones.
    var frameInterval: Double {
        switch self {
        case .rain, .snow, .storm: return 1.0 / 30
        case .clear, .partlyCloudy, .cloudy, .fog: return 1.0 / 20
        }
    }
}

struct WeatherBackdrop: View {
    @ObservedObject var weather: WeatherManager
    let size: CGSize
    let cornerRadius: CGFloat
    /// The notch row, which stays black.
    let solidHeight: CGFloat

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    private var sky: (scene: WeatherScene, isDay: Bool)? {
        guard weather.place != nil, let current = weather.forecast?.current else { return nil }
        return (WeatherScene(code: current.weather_code), current.is_day == 1)
    }

    var body: some View {
        let bottom = UnevenRoundedRectangle(bottomLeadingRadius: cornerRadius,
                                            bottomTrailingRadius: cornerRadius)

        ZStack {
            if let sky {
                WeatherSky(scene: sky.scene, isDay: sky.isDay, isStill: reduceMotion)
                    .mask(alignment: .top) { fade }
                    .clipShape(bottom)

                // The same thin bright edge the glass has along the bottom.
                bottom.strokeBorder(
                    LinearGradient(colors: [.clear, .white.opacity(0.04), .white.opacity(0.18)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
                .padding(.top, solidHeight)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Nothing over the notch, then the sky comes through behind the menu.
    private var fade: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: solidHeight)
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black.opacity(0.6), location: 0.5),
                .init(color: .black, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: 76)
            Color.black
        }
    }
}

private struct WeatherSky: View {
    let scene: WeatherScene
    let isDay: Bool
    /// With Reduce Motion on, nothing moves or flashes.
    let isStill: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: scene.colors(isDay: isDay), startPoint: .top, endPoint: .bottom)

            TimelineView(.animation(minimumInterval: scene.frameInterval, paused: isStill)) { context in
                let time = isStill ? 0 : context.date.timeIntervalSinceReferenceDate
                let flash = isStill || scene != .storm ? 0 : Self.lightning(at: time)

                Canvas { canvas, size in
                    draw(in: &canvas, size: size, time: time, flash: flash)
                }
            }
        }
    }

    private func draw(in canvas: inout GraphicsContext, size: CGSize, time: Double, flash: Double) {
        switch scene {
        case .clear:
            if isDay {
                sun(&canvas, size, time, strength: 1)
            } else {
                stars(&canvas, size, time, count: 46)
                moonlight(&canvas, size)
            }
        case .partlyCloudy:
            if isDay {
                sun(&canvas, size, time, strength: 0.75)
            } else {
                stars(&canvas, size, time, count: 20)
                moonlight(&canvas, size)
            }
            clouds(&canvas, size, time, count: 5, shade: .white, opacity: isDay ? 0.17 : 0.09)
        case .cloudy:
            // Smoke: a darker layer moving one speed and a lighter one another.
            clouds(&canvas, size, time * 0.6, count: 7, shade: .black, opacity: 0.2, salt: 11)
            clouds(&canvas, size, time, count: 10, shade: .white, opacity: isDay ? 0.15 : 0.08)
        case .fog:
            fogBanks(&canvas, size, time)
        case .rain:
            clouds(&canvas, size, time, count: 6, shade: .white, opacity: 0.08)
            rain(&canvas, size, time, count: 110)
        case .snow:
            clouds(&canvas, size, time, count: 5, shade: .white, opacity: 0.1)
            snow(&canvas, size, time, count: 75)
        case .storm:
            clouds(&canvas, size, time * 1.6, count: 8, shade: .black, opacity: 0.35, salt: 11)
            clouds(&canvas, size, time, count: 6, shade: .white, opacity: 0.07 + 0.3 * flash)
            if flash > 0.01 {
                lightUp(&canvas, size, time, strength: flash)
            }
            rain(&canvas, size, time, count: 140)
        }
    }

    // MARK: Lightning

    private static let strikeSpacing = 6.0

    /// How bright the lightning is. A strike lands at a different moment in most six-second
    /// stretches, as one flash and a weaker second one. That stays well under three flashes a
    /// second, the usual limit for people sensitive to flashing.
    private static func lightning(at time: Double) -> Double {
        let stretch = (time / strikeSpacing).rounded(.down)
        guard noise(stretch, 31) > 0.15 else { return 0 }
        let since = time - stretch * strikeSpacing - (0.5 + noise(stretch, 32) * 4.3)

        func pulse(_ start: Double, _ peak: Double) -> Double {
            let age = since - start
            guard age >= 0 else { return 0 }
            return peak * min(age / 0.05, 1) * exp(-max(age - 0.05, 0) / 0.11)
        }
        return min(pulse(0, 1) + pulse(0.4, 0.6), 1)
    }

    private func lightUp(_ canvas: inout GraphicsContext, _ size: CGSize, _ time: Double, strength: Double) {
        let whole = Path(CGRect(origin: .zero, size: size))
        canvas.fill(whole, with: .color(Color(red: 0.76, green: 0.78, blue: 1).opacity(0.16 * strength)))

        // Brightest where this strike is.
        let stretch = (time / Self.strikeSpacing).rounded(.down)
        let center = CGPoint(x: size.width * (0.15 + 0.7 * Self.noise(stretch, 33)), y: size.height * 0.34)
        glow(&canvas, at: center, radius: size.width * 0.45, squash: 0.7,
             color: Color(red: 0.86, green: 0.86, blue: 1).opacity(0.42 * strength))
    }

    // MARK: Pieces

    /// A number from 0 to 1 that stays the same for the same pair, so each drop keeps its place.
    private static func noise(_ index: Double, _ salt: Double) -> Double {
        let value = sin(index * 12.9898 + salt * 78.233) * 43758.5453
        return value - value.rounded(.down)
    }

    private func noise(_ index: Int, _ salt: Double) -> Double {
        Self.noise(Double(index), salt)
    }

    /// A soft round light or puff. Squashing it makes it wider than tall.
    private func glow(_ canvas: inout GraphicsContext, at center: CGPoint, radius: CGFloat,
                      squash: CGFloat = 1, color: Color) {
        var layer = canvas
        layer.translateBy(x: center.x, y: center.y)
        layer.scaleBy(x: 1, y: squash)
        let circle = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        layer.fill(circle, with: .radialGradient(
            Gradient(stops: [
                .init(color: color, location: 0),
                .init(color: color.opacity(0.55), location: 0.45),
                .init(color: color.opacity(0), location: 1)
            ]),
            center: .zero, startRadius: 0, endRadius: radius))
    }

    /// Warm, blurred light from the upper right that slowly swells and settles.
    private func sun(_ canvas: inout GraphicsContext, _ size: CGSize, _ time: Double, strength: Double) {
        let swell = 1 + 0.05 * sin(time * 0.7)
        // Low enough that the fade under the notch doesn't swallow it.
        let center = CGPoint(x: size.width * 0.84, y: size.height * 0.37)

        glow(&canvas, at: center, radius: size.width * 0.52 * swell,
             color: Color(red: 1, green: 0.74, blue: 0.36).opacity(0.52 * strength))
        glow(&canvas, at: center, radius: size.width * 0.19 * swell,
             color: Color(red: 1, green: 0.9, blue: 0.64).opacity(0.82 * strength))
        // A paler haze drifting low on the other side.
        glow(&canvas, at: CGPoint(x: size.width * (0.22 + 0.04 * sin(time * 0.19)), y: size.height * 0.95),
             radius: size.width * 0.42, squash: 0.6,
             color: Color(red: 0.62, green: 0.86, blue: 1).opacity(0.24 * strength))
    }

    private func moonlight(_ canvas: inout GraphicsContext, _ size: CGSize) {
        glow(&canvas, at: CGPoint(x: size.width * 0.84, y: size.height * 0.3), radius: size.width * 0.34,
             color: Color(red: 0.66, green: 0.74, blue: 1).opacity(0.25))
    }

    private func stars(_ canvas: inout GraphicsContext, _ size: CGSize, _ time: Double, count: Int) {
        for index in 0..<count {
            let phase: Double = time * (0.6 + noise(index, 4)) + noise(index, 5) * 6.28
            let brightness: Double = 0.6 * (0.65 + 0.35 * sin(phase))
            let width: Double = 0.8 + noise(index, 3) * 1.1
            let x: Double = noise(index, 1) * Double(size.width)
            let y: Double = noise(index, 2) * Double(size.height)

            canvas.fill(Path(ellipseIn: CGRect(x: x, y: y, width: width, height: width)),
                        with: .color(.white.opacity(brightness)))
        }
    }

    /// Wide soft puffs drifting across. One that leaves on the right comes back on the left.
    private func clouds(_ canvas: inout GraphicsContext, _ size: CGSize, _ time: Double, count: Int,
                        shade: Color, opacity: Double, salt: Double = 0) {
        let width = Double(size.width)
        let height = Double(size.height)

        for index in 0..<count {
            let radius: Double = width * (0.17 + 0.17 * noise(index, salt + 1))
            let track: Double = width + radius * 2
            let speed: Double = 5 + 11 * noise(index, salt + 2)
            let travelled: Double = noise(index, salt + 3) * track + time * speed
            let x: Double = travelled.truncatingRemainder(dividingBy: track) - radius
            let bob: Double = 5 * sin(time * 0.25 + Double(index))
            let y: Double = height * (0.22 + 0.76 * noise(index, salt + 4)) + bob
            let squash: Double = 0.36 + 0.2 * noise(index, salt + 5)

            glow(&canvas, at: CGPoint(x: x, y: y), radius: CGFloat(radius),
                 squash: CGFloat(squash), color: shade.opacity(opacity))
        }
    }

    private func fogBanks(_ canvas: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        for index in 0..<6 {
            let sway: Double = sin(time * (0.1 + 0.05 * noise(index, 21)) + noise(index, 22) * 6.28)
            let x: Double = Double(size.width) * (0.5 + 0.34 * sway)
            let y: Double = Double(size.height) * (0.3 + 0.13 * Double(index))
            let radius: Double = Double(size.width) * (0.55 + 0.2 * noise(index, 23))

            glow(&canvas, at: CGPoint(x: x, y: y), radius: CGFloat(radius), squash: 0.11,
                 color: .white.opacity(isDay ? 0.2 : 0.11))
        }
    }

    /// Slanted streaks at three depths. The near ones are longer, faster and brighter.
    private func rain(_ canvas: inout GraphicsContext, _ size: CGSize, _ time: Double, count: Int) {
        let width = Double(size.width)
        let height = Double(size.height)
        let slant = 0.18
        let drift: Double = height * slant

        for depth in 0..<3 {
            var streaks = Path()
            let level = Double(depth)
            let length: Double = 7 + level * 4
            let speed: Double = 230 + level * 80
            let track: Double = height + length

            for index in stride(from: depth, to: count, by: 3) {
                let own: Double = speed * (0.85 + 0.3 * noise(index, 8))
                let travelled: Double = noise(index, 7) * track + time * own
                let y: Double = travelled.truncatingRemainder(dividingBy: track) - length
                // Starting further left makes up for the sideways travel.
                let start: Double = noise(index, 6) * (width + drift) - drift
                let x: Double = start + max(y, 0) * slant

                streaks.move(to: CGPoint(x: x, y: y))
                streaks.addLine(to: CGPoint(x: x + length * slant, y: y + length))
            }

            let brightness: Double = 0.16 + 0.08 * level
            let thickness: Double = 0.7 + 0.3 * level
            canvas.stroke(streaks,
                          with: .color(Color(red: 0.68, green: 0.82, blue: 1).opacity(brightness)),
                          style: StrokeStyle(lineWidth: CGFloat(thickness), lineCap: .round))
        }
    }

    private func snow(_ canvas: inout GraphicsContext, _ size: CGSize, _ time: Double, count: Int) {
        for index in 0..<count {
            let flake: Double = 1.4 + 2.4 * noise(index, 14)
            let track: Double = Double(size.height) + flake
            let travelled: Double = noise(index, 12) * track + time * (13 + 8 * flake)
            let y: Double = travelled.truncatingRemainder(dividingBy: track) - flake
            let sway: Double = 8 * sin(time * 0.8 + noise(index, 13) * 6.28)
            let x: Double = noise(index, 11) * Double(size.width) + sway
            let brightness: Double = 0.25 + 0.4 * noise(index, 15)

            canvas.fill(Path(ellipseIn: CGRect(x: x, y: y, width: flake, height: flake)),
                        with: .color(.white.opacity(brightness)))
        }
    }
}
