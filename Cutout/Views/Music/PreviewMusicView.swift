//
//  PreviewMusicView.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//

import SwiftUI
import AppKit

struct PreviewMusicView: View {
    let artwork: NSImage?
    let appIcon: NSImage?
    let combinedPreviewText: String
    let waveformColor: Color
    let progress: CGFloat?
    let isPlaying: Bool
    let size: CGSize
    let skipIndicator: String?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                ArtworkRing(artwork: artwork, appIcon: appIcon, progress: progress, color: waveformColor, diameter: 26)

                Spacer()

                MusicWaveformView(
                    isPlaying: isPlaying,
                    color: waveformColor,
                    skipIndicator: skipIndicator
                )
                .frame(width: 36, height: 18)
            }

            HStack(spacing: 6) {
                // With the app's icon showing above, this may well not be music.
                if artwork != nil || appIcon == nil {
                    Image(systemName: "music.note")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }

                MarqueeText(
                    text: combinedPreviewText,
                    font: .system(size: 12, weight: .medium),
                    nsFont: .systemFont(ofSize: 12, weight: .medium),
                    color: NSColor.white.withAlphaComponent(0.5),
                    speed: 18,
                    maxLength: nil,
                    maxRenderWidth: nil
                )
                .frame(width: 220, height: 16)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height, alignment: .top)
        .foregroundStyle(.white)
    }
}
