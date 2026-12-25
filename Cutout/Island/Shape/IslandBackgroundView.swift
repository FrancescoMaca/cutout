//
//  IslandBackgroundView.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//

import SwiftUI

struct IslandBackgroundView: View {
    let size: CGSize
    let cornerRadius: CGFloat
    let shadowOpacity: Double
    /// Nil for the solid black theme.
    let glass: IslandGlass?

    @Environment(\.islandFloating) private var floating

    private var isGlassShowing: Bool { glass?.isShowing == true }

    var body: some View {
        ZStack(alignment: .top) {
            if let glass {
                glassFill(glass)
            }
            // Solid black lies over the glass and is lifted off to uncover it. It goes and comes
            // back at once, as the blur behind the glass does. Only its opacity is left out of
            // the animation, so it still changes size along with the rest of the island.
            IslandShape(cornerRadius: cornerRadius, floating: floating)
                .fill(.black)
                .animation(nil) { cover in
                    cover.opacity(isGlassShowing ? 0 : 1)
                }
        }
        // Held to the top. Centered, anything that came out too tall would push the outline off
        // the top of the screen, cutting off the tips of the ears.
        .frame(
            width: size.width + cornerRadius * 2,
            height: size.height,
            alignment: .top
        )
        .shadow(
            color: .black.opacity(shadowOpacity),
            radius: 10,
            x: 0,
            y: -1
        )
    }

    private func glassFill(_ glass: IslandGlass) -> some View {
        let shade = IslandGlassShade(theme: glass.theme, clarity: glass.clarity,
                                     solidHeight: glass.solidHeight, tint: glass.tint)
        let bottom = UnevenRoundedRectangle(bottomLeadingRadius: cornerRadius,
                                            bottomTrailingRadius: cornerRadius)

        return ZStack(alignment: .top) {
            IslandShape(cornerRadius: cornerRadius, floating: floating)
                .fill(.black)
                .mask(alignment: .top) { shade.fade }

            shade
                .frame(width: size.width, height: max(0, size.height - glass.solidHeight))
                .clipShape(bottom)
                // On a closed island the solid part is taller than the island. Padding by all of
                // it would make this whole view taller too.
                .padding(.top, min(glass.solidHeight, size.height))

            // A thin bright edge, strongest along the bottom.
            bottom
                .strokeBorder(
                    LinearGradient(colors: [.clear, .white.opacity(0.05), .white.opacity(0.2)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
                .frame(width: size.width, height: size.height)
        }
    }
}
