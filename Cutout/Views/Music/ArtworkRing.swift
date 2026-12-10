import SwiftUI
import AppKit

/// Album art as a rounded square. It used to be a circle with the track position drawn around
/// it, and the position and color are still accepted so that the callers didn't have to change.
struct ArtworkRing: View {
    let artwork: NSImage?
    /// The playing app's icon, for when there is no artwork.
    let appIcon: NSImage?
    var progress: CGFloat? = nil
    var color: Color = .white
    let diameter: CGFloat
    var lineWidth: CGFloat = 2

    var body: some View {
        // Kept in from the edges of its frame, so that on the island it doesn't touch the border.
        let side = (diameter * 0.8).rounded()
        let shape = RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
        ZStack {
            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(shape)
            } else if let appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: side, height: side)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: side * 0.45, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: side, height: side)
                    .background(.white.opacity(0.1), in: shape)
            }
        }
        .frame(width: diameter, height: diameter)
        // The island resizing moves the art as one piece.
        .geometryGroup()
    }
}
