//
//  IslandTheme.swift
//  Cutout
//

import SwiftUI
import AppKit

/// What the open island is drawn on. The top is black in all of them, to join the real notch.
enum IslandTheme: String, CaseIterable, Identifiable {
    case black
    case smoked
    case frosted
    /// Only for the music that's playing. It has its own switch and isn't one of the backgrounds.
    case songGlow

    /// The choices for the whole open island.
    static let backgrounds: [IslandTheme] = [.black, .smoked, .frosted]

    /// The saved background, or the standard one if there is none. Song glow was once saved here too.
    static func background(named name: String) -> IslandTheme {
        guard let theme = IslandTheme(rawValue: name), backgrounds.contains(theme) else { return .smoked }
        return theme
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .black: return "Dark"
        case .smoked: return "Tinted"
        case .frosted: return "Frosted"
        case .songGlow: return "Artwork Tint"
        }
    }

    var detail: String {
        switch self {
        case .black: return "Black all over, like the notch"
        case .smoked: return "Fades into dark glass"
        case .frosted: return "Lighter, with more showing through"
        case .songGlow: return "Glass tinted by the song's artwork"
        }
    }

    var isGlass: Bool { self != .black }

    /// How macOS blurs what is behind the glass.
    var material: NSVisualEffectView.Material {
        self == .frosted ? .fullScreenUI : .hudWindow
    }

    /// How much black is left at the bottom edge. `clarity` runs from 0, darkest, to 1, clearest.
    func bottomShade(clarity: Double) -> Double {
        let clarity = min(max(clarity, 0), 1)
        switch self {
        case .black: return 1
        case .smoked: return 0.75 - 0.55 * clarity
        case .frosted: return 0.5 - 0.45 * clarity
        case .songGlow: return 0.65 - 0.5 * clarity
        }
    }

    /// A little light toward the bottom, as on a pane of glass.
    var sheen: Double {
        switch self {
        case .black: return 0
        case .smoked, .songGlow: return 0.03
        case .frosted: return 0.1
        }
    }
}

/// The glass part of the island's fill.
struct IslandGlass {
    let theme: IslandTheme
    let clarity: Double
    /// From the top of the screen, the part that stays solid black.
    let solidHeight: CGFloat
    /// The song's color, for the theme that uses it.
    let tint: Color
    /// False while the island shows something that is always black, such as the closed notch.
    let isShowing: Bool
}

/// The black that thins out downward, with the light and color that sit on the glass.
/// The settings window draws its previews with it too.
struct IslandGlassShade: View {
    let theme: IslandTheme
    let clarity: Double
    let solidHeight: CGFloat
    let tint: Color

    /// Black at the top, thinning to the theme's shade at the bottom edge.
    var fade: some View {
        let bottom = theme.bottomShade(clarity: clarity)
        return LinearGradient(
            stops: [
                .init(color: .black, location: 0),
                .init(color: .black.opacity((1 + bottom) / 2), location: 0.45),
                .init(color: .black.opacity(bottom), location: 1)
            ],
            startPoint: .top, endPoint: .bottom
        )
        .padding(.top, solidHeight)
        // The solid part reaches a point into the gradient. Where two pieces only touch, a
        // see-through hairline shows between them.
        .overlay(alignment: .top) {
            Color.black.frame(height: solidHeight + 1)
        }
    }

    /// Drawn over the fade, below the solid part.
    var body: some View {
        ZStack {
            LinearGradient(colors: [.clear, .white.opacity(theme.sheen)],
                           startPoint: .top, endPoint: .bottom)
            if theme == .songGlow {
                LinearGradient(colors: [.clear, tint.opacity(0.32)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .allowsHitTesting(false)
    }
}
