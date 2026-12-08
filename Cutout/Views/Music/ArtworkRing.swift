import SwiftUI
import AppKit

/// Round album art with the track position drawn as a ring that fills around it.
struct ArtworkRing: View {
    let artwork: NSImage?
    /// The playing app's icon, for when there is no artwork.
    let appIcon: NSImage?
    /// Nil when there is no known length, such as a livestream.
    let progress: CGFloat?
    let color: Color
    let diameter: CGFloat
    var lineWidth: CGFloat = 2

    private var artDiameter: CGFloat {
        diameter - lineWidth * 2 - 3
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.18), lineWidth: lineWidth)
                .padding(lineWidth / 2)

            if let progress {
                RingArc(progress: progress, color: color, lineWidth: lineWidth)
            }

            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: artDiameter, height: artDiameter)
                    .clipShape(Circle())
            } else if let appIcon {
                // Not cut to a circle, which would slice the corners off many icons.
                Image(nsImage: appIcon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: artDiameter, height: artDiameter)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: artDiameter * 0.55, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: diameter, height: diameter)
        // The island resizing moves the ring as one piece. Without this the arc follows on the
        // timing of its own animation and comes apart from the artwork.
        .geometryGroup()
    }
}

/// Moves in one step with each once-a-second position update, which on a ring this small is less
/// than a point for most songs. Don't glide between updates: a one second animation every second
/// never ends, so the whole island is redrawn at the screen's refresh rate for as long as music
/// plays, at about 20% of a CPU core.
private struct RingArc: View {
    let progress: CGFloat
    let color: Color
    let lineWidth: CGFloat

    var body: some View {
        Circle()
            .trim(from: 0, to: min(max(progress, 0), 1))
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .padding(lineWidth / 2)
    }
}
