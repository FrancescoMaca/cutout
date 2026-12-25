//
//  IslandEdgeGlow.swift
//  Cutout
//

import SwiftUI

/// The color of the line around the island, which keeps it visible on a black background.
enum IslandEdgeColor: String, CaseIterable, Identifiable {
    case off
    case automatic
    case white
    case blue
    case purple
    case pink
    case green
    case orange

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .automatic: return "Automatic"
        case .white: return "White"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .green: return "Green"
        case .orange: return "Orange"
        }
    }

    /// Nil for no line. `automatic` is the color of what the island is showing right now.
    func color(automatic: Color) -> Color? {
        switch self {
        case .off: return nil
        case .automatic: return automatic
        case .white: return .white
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        case .green: return .green
        case .orange: return .orange
        }
    }

    /// What Automatic uses while nothing in particular is going on.
    static let resting = Color(red: 0.55, green: 0.68, blue: 1.0)
}

/// A thin colored line along the island's sides and bottom, with a soft light around it. It is
/// strongest at the bottom and gone by the top, where the island meets the edge of the screen.
///
/// It fills the same frame as the island's outline.
struct IslandEdgeGlow: View {
    let cornerRadius: CGFloat
    let color: Color
    @Environment(\.islandFloating) private var floating

    var body: some View {
        let outline = IslandShape(cornerRadius: cornerRadius, floating: floating)

        // Half of the stroke falls outside the outline and is cut off, which leaves a line just
        // inside it. The outline's top edge is where the color has faded to nothing.
        Rectangle()
            .fill(color)
            .mask {
                outline.stroke(.white, lineWidth: 3)
                    .clipShape(outline)
            }
            .shadow(color: color.opacity(0.75), radius: 5)
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .white.opacity(0.35), location: 0.5),
                    .init(color: .white, location: 1)
                ], startPoint: .top, endPoint: .bottom)
                // The light spills past the sides and the bottom.
                .padding(.horizontal, -12)
                .padding(.bottom, -12)
            }
            // No animation of its own, even for the color. It would take over the line's size too
            // whenever both changed at once, as they often do on opening, and the line would
            // trail behind the island. Everything here moves with the island's own animation.
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
