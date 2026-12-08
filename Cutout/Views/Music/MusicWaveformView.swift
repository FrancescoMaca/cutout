//
//  MusicWaveformView.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//

import SwiftUI

struct MusicWaveformView: View {
    let isPlaying: Bool
    let color: Color
    let skipIndicator: String?

    @ObservedObject private var audio = AudioLevelMonitor.shared

    init(isPlaying: Bool, color: Color, skipIndicator: String?) {
        self.isPlaying = isPlaying
        self.color = color
        self.skipIndicator = skipIndicator
    }

    var body: some View {
        ZStack {
            bars
                .frame(height: 18)
                .opacity(skipIndicator == nil ? 1 : 0.18)
                .scaleEffect(skipIndicator == nil ? 1 : 0.9)

            if let skipIndicator {
                Image(systemName: skipIndicator)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: skipIndicator)
        // The bars and the skip arrow move as one piece while the island resizes.
        .geometryGroup()
    }

    @ViewBuilder
    private var bars: some View {
        if audio.isLive {
            // Heights come from the audio itself, lowest pitch on the left.
            LiveEqualizerBars(isPlaying: isPlaying, color: color)
        } else {
            EqualizerGlyph(
                isActive: isPlaying,
                color: color,
                idleHeights: [4, 5, 4, 6, 4, 5],
                activeHeights: [8, 14, 10, 16, 11, 9],
                phaseOffsets: [0.0, 1.1, 2.2, 0.6, 1.7, 2.8],
                barWidth: 2,
                spacing: 3,
                speed: 4.8
            )
        }
    }
}
