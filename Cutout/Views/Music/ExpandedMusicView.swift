//
//  ExpandedMusicView.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//

import SwiftUI
import AppKit

struct ExpandedMusicView: View {
    let artwork: NSImage?
    let appIcon: NSImage?
    let artworkTransitionKey: String
    let title: String
    let artist: String
    let sourceName: String
    let isPlaying: Bool
    let isShuffleEnabled: Bool
    let isShuffleControlAvailable: Bool
    /// False when macOS won't pass commands to the player shown.
    let isControllable: Bool
    let isLivestream: Bool
    let waveformColor: Color
    let playbackPositionText: String
    let durationText: String
    let progress: CGFloat
    let outputVolume: Double
    let isOutputMuted: Bool
    /// False when the output in use has no volume of its own to change.
    let canSetVolume: Bool
    let isVolumeControlExpanded: Bool
    let size: CGSize
    let showsLyricsButton: Bool
    let isNotchLyricsOn: Bool
    let needsShuffleAccess: Bool
    let playPauseBounce: Bool
    /// The two lines shown under the controls while lyrics are on.
    let lyrics: NotchLyrics.Content
    /// Handed on to the lyric dots, which follow the song's position.
    let music: MusicManager
    /// Where the sound is going, shown opposite the lyrics button.
    let audioOutput: AudioOutputMonitor
    /// What add-ons add to the volume rows and the output menu, such as a level for each player.
    @ObservedObject var addons: AddonManager
    /// The player shown, when its sound can be set apart from the Mac's.
    let routablePlayer: String?
    /// Whether an add-on has a row for that player.
    let showsAppVolume: Bool

    let onPreviewSeek: (CGFloat) -> Void
    let onSeek: (CGFloat) -> Void
    let onVolumeChange: (Double) -> Void
    let onToggleMute: () -> Void
    let onToggleVolumeControl: () -> Void
    let onToggleShuffle: () -> Void
    let onPrevious: () -> Void
    let onTogglePlay: () -> Void
    let onNext: () -> Void
    let onOpenSourceApp: () -> Void
    let onToggleLyrics: () -> Void
    let onShowAllLyrics: () -> Void
    let onOpenAutomationSettings: () -> Void

    private var displayVolume: Double {
        isOutputMuted ? 0 : min(max(outputVolume, 0), 1)
    }

    private var volumeIconName: String {
        switch displayVolume {
        case ...0.01:
            return "speaker.slash.fill"
        case ..<0.34:
            return "speaker.wave.1.fill"
        case ..<0.67:
            return "speaker.wave.2.fill"
        default:
            return "speaker.wave.3.fill"
        }
    }

    private var shuffleIconColor: Color {
        guard isShuffleControlAvailable else {
            return .white.opacity(0.28)
        }

        return isShuffleEnabled ? waveformColor : .white.opacity(0.68)
    }

    /// This player's own level, a share of what the Mac is set to.
    @ViewBuilder
    private func appVolumeRow(_ player: String) -> some View {
        let context: [String: Any] = [
            "player": player, "playerName": sourceName, "icon": appIcon as Any, "tint": waveformColor
        ]
        ForEach(addons.contributions(to: AddonContribution.musicVolume)) { contribution in
            addons.view(for: contribution, context: context)
        }
    }

    @ViewBuilder
    private var macVolumeRow: some View {
        if canSetVolume {
            MusicVolumeControl(
                volume: outputVolume,
                isMuted: isOutputMuted,
                waveformColor: routablePlayer == nil ? waveformColor : .white.opacity(0.7),
                name: "Mac",
                onVolumeChange: onVolumeChange,
                onToggleMute: onToggleMute
            )
        } else {
            volumeNote("This output has no volume control. Use its own buttons.")
        }
    }

    private func volumeNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.56))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicPageMetrics.rowSpacing) {
            Button(action: onOpenSourceApp) {
                HStack(alignment: .center, spacing: 10) {
                    ArtworkCard(artwork: artwork, appIcon: appIcon, trackKey: artworkTransitionKey, size: 48)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(title.isEmpty ? "Now Playing" : title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        // Video files and the like have no artist.
                        if !artist.isEmpty {
                            Text(artist)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    // With the buttons off, this says where they do work.
                    Text(sourceName.isEmpty ? "Spotify" : isControllable ? sourceName : "Controls in \(sourceName)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .padding(.horizontal, MusicPageMetrics.titleInset)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(SubtleHoverButtonStyle(
                pressedScale: 0.98,
                hoverScale: 1.01,
                hoverBackgroundOpacity: 0.06,
                cornerRadius: 13
            ))
            .switchesPlayers(music)
            .frame(height: MusicPageMetrics.titleHeight)
            // The highlight reaches out past the other rows, so the artwork still lines up
            // with the slider under it.
            .padding(.horizontal, -MusicPageMetrics.titleInset)

            VStack(spacing: 6) {
                if isLivestream {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 7, height: 7)

                        Text("Livestream")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))

                        Spacer()
                    }
                    .frame(height: 20)
                    .padding(.horizontal, 2)
                } else {
                    MusicProgressView(
                        progress: progress,
                        waveformColor: waveformColor,
                        onPreviewSeek: onPreviewSeek,
                        onSeek: onSeek
                    )

                    HStack {
                        Text(playbackPositionText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))

                        Spacer()

                        Text(durationText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
            .frame(height: MusicPageMetrics.progressHeight)

            HStack {
                Spacer()

                HStack(spacing: 16) {
                    Button(action: onToggleShuffle) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .foregroundStyle(shuffleIconColor)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .disabled(isLivestream || !isShuffleControlAvailable)
                    .buttonStyle(IslandControlButtonStyle())
                    .opacity((isLivestream || !isShuffleControlAvailable) ? 0.4 : 1.0)

                    Button(action: onPrevious) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .foregroundStyle(.white)
                    }
                    .disabled(isLivestream || !isControllable)
                    .buttonStyle(IslandControlButtonStyle())
                    .opacity(isLivestream || !isControllable ? 0.4 : 1.0)

                    Button(action: onTogglePlay) {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .bold))
                            .frame(width: 38, height: 38)
                            .foregroundStyle(.white)
                            .scaleEffect(playPauseBounce ? 1.08 : 1.0)
                            .animation(.interactiveSpring(duration: 0.22, extraBounce: 0.22), value: playPauseBounce)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(IslandControlButtonStyle(pressedScale: 0.9))
                    .disabled(!isControllable)
                    .opacity(isControllable ? 1 : 0.4)

                    Button(action: onNext) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .foregroundStyle(.white)
                    }
                    .disabled(isLivestream || !isControllable)
                    .buttonStyle(IslandControlButtonStyle())
                    .opacity(isLivestream || !isControllable ? 0.4 : 1.0)

                    Button(action: onToggleVolumeControl) {
                        Image(systemName: volumeIconName)
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .foregroundStyle(.white.opacity(isVolumeControlExpanded ? 1.0 : 0.78))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(IslandControlButtonStyle())
                }

                Spacer()
            }
            .frame(height: MusicPageMetrics.controlsHeight)
            // At the edges, so play stays in the middle. Lyrics sit on the left, as they do in
            // the hover preview and the full lyrics view.
            .overlay(alignment: .leading) {
                if showsLyricsButton {
                    Button(action: onToggleLyrics) {
                        Image(systemName: isNotchLyricsOn ? "quote.bubble.fill" : "quote.bubble")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .foregroundStyle(isNotchLyricsOn ? waveformColor : .white.opacity(0.78))
                    }
                    .buttonStyle(IslandControlButtonStyle())
                    .help(isNotchLyricsOn ? "Hide lyrics" : "Show lyrics")
                    .accessibilityLabel(isNotchLyricsOn ? "Hide lyrics" : "Show lyrics")
                }
            }
            .overlay(alignment: .trailing) {
                HStack(spacing: 6) {
                    if needsShuffleAccess {
                        PanelChip(title: "Allow shuffle", isSelected: false, action: onOpenAutomationSettings)
                            .help("Turn on Music for Cutout under Automation in System Settings")
                    }
                    MusicOutputButton(output: audioOutput, addons: addons, player: routablePlayer,
                                      playerName: sourceName, width: 28, height: 34)
                }
            }

            if isVolumeControlExpanded {
                VStack(spacing: MusicPageMetrics.volumeSpacing) {
                    if let routablePlayer, showsAppVolume {
                        appVolumeRow(routablePlayer)
                            .frame(height: MusicPageMetrics.volumeHeight)
                    }
                    macVolumeRow
                        .frame(height: MusicPageMetrics.volumeHeight)
                }
                .transition(.opacity.combined(with: .offset(y: -6)))
            }

            if lyrics != .off {
                Button(action: onShowAllLyrics) {
                    NotchLyricsLines(content: lyrics, music: music)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show all the lyrics")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, MusicPageMetrics.topPadding)
        .padding(.bottom, MusicPageMetrics.bottomPadding(showsVolume: isVolumeControlExpanded,
                                                        showsLyrics: lyrics != .off))
        .frame(width: size.width, height: size.height, alignment: .top)
        .foregroundStyle(.white)
    }
}

