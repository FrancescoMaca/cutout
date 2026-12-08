//
//  NotchLyricsViews.swift
//  Cutout
//

import SwiftUI

/// Three dots standing for a stretch without singing.
struct LyricDots: View {
    /// How bright each dot is, from the left.
    let levels: [Double]
    let diameter: CGFloat

    var body: some View {
        HStack(spacing: diameter * 0.7) {
            ForEach(levels.indices, id: \.self) { index in
                Circle()
                    .fill(.white.opacity(levels[index]))
                    .frame(width: diameter, height: diameter)
            }
        }
    }
}

/// The dots during the break that is playing now. They light up one after another, left to
/// right, over exactly as long as it lasts.
struct LyricBreakDots: View {
    let pause: LyricPause
    /// Not observed. Only the song's position is read, a few times a second.
    let music: MusicManager
    let diameter: CGFloat

    private static let dimmed = 0.25

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            LyricDots(levels: levels(at: music.livePositionMs / 1000 + Lyrics.lead), diameter: diameter)
        }
    }

    private func levels(at time: Double) -> [Double] {
        let progress = pause.progress(at: time)
        return (0..<3).map { index in
            Self.dimmed + (1 - Self.dimmed) * min(max(progress * 3 - Double(index), 0), 1)
        }
    }
}

/// The line being sung with the next one under it.
struct NotchLyricsLines: View {
    let content: NotchLyrics.Content
    let music: MusicManager

    static let height: CGFloat = 40

    var body: some View {
        ZStack {
            switch content {
            case .off:
                EmptyView()
            case .loading:
                note("Finding lyrics…")
            case .message(let text):
                note(text)
            case .verse(let verse):
                lines(verse)
                    .id(verse.index)
                    // Each new line rises into place.
                    .transition(.asymmetric(insertion: .offset(y: 12).combined(with: .opacity),
                                            removal: .offset(y: -12).combined(with: .opacity)))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .clipped()
        .animation(.easeOut(duration: 0.25), value: content)
    }

    private func lines(_ verse: NotchLyrics.Verse) -> some View {
        VStack(spacing: 2) {
            Group {
                if let pause = verse.pause {
                    LyricBreakDots(pause: pause, music: music, diameter: 8)
                } else {
                    Text(verse.current.isEmpty ? "♪" : verse.current)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        // A long line shrinks a little before it is cut off.
                        .minimumScaleFactor(0.75)
                }
            }
            .frame(height: 20)

            Text(verse.next ?? " ")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.42))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: 16)
        }
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "quote.bubble")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.55))
            .lineLimit(1)
    }
}
