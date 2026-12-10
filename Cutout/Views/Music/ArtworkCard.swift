import SwiftUI
import AppKit

/// Square album art that turns over like a card when the track changes.
struct ArtworkCard: View {
    let artwork: NSImage?
    /// The playing app's icon, for when there is no artwork.
    let appIcon: NSImage?
    /// Changes with the track.
    let trackKey: String
    let size: CGFloat

    /// The two sides of the card. The one facing front is the one an even number of half turns away.
    @State private var faces: [NSImage?] = [nil, nil]
    @State private var icons: [NSImage?] = [nil, nil]
    @State private var turns = 0
    @State private var angle: Double = 0

    private var visible: Int { turns % 2 }

    var body: some View {
        ZStack {
            face(0)
            face(1)
        }
        .frame(width: size, height: size)
        .onAppear {
            faces[0] = artwork
            icons[0] = appIcon
        }
        .onChange(of: trackKey) { _, _ in flip() }
        .onChange(of: artwork) { _, new in
            // Artwork that arrives a moment after the track changes goes on the side showing.
            faces[visible] = new
        }
        .onChange(of: appIcon) { _, new in icons[visible] = new }
        .geometryGroup()
    }

    private func flip() {
        let next = 1 - visible
        faces[next] = artwork
        icons[next] = appIcon
        turns += 1
        withAnimation(.easeInOut(duration: 0.6)) { angle += 180 }
    }

    private func face(_ index: Int) -> some View {
        let degrees = angle - 180 * Double(index)
        let facing = cos(degrees * .pi / 180) > 0
        return content(faces[index], icons[index])
            .rotation3DEffect(.degrees(degrees), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .opacity(facing ? 1 : 0)
    }

    @ViewBuilder
    private func content(_ art: NSImage?, _ icon: NSImage?) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
        if let art {
            Image(nsImage: art)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(shape)
        } else if let icon {
            Image(nsImage: icon)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Image(systemName: "music.note")
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(.white.opacity(0.1), in: shape)
        }
    }
}
