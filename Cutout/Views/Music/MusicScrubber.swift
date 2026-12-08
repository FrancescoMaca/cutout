//
//  MusicScrubber.swift
//  Cutout
//

import SwiftUI

/// The time gone, a bar to drag through the song, and the time left.
struct MusicScrubber: View {
    @ObservedObject var music: MusicManager

    var body: some View {
        HStack(spacing: 8) {
            Text(TimerManager.clock(music.playbackPosition / 1000))
            MusicProgressView(
                progress: CGFloat(min(max(music.playbackPosition / max(music.durationMs, 1), 0), 1)),
                waveformColor: music.waveformColor,
                onPreviewSeek: { music.previewSeek(toProgress: $0) },
                onSeek: { music.seek(toProgress: $0) }
            )
            Text("-" + TimerManager.clock((music.durationMs - music.playbackPosition) / 1000))
        }
        .font(.system(size: 10, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(.white.opacity(0.55))
        .frame(height: 12)
    }
}
