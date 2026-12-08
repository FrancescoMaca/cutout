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
    /// The output and level chosen for each player.
    @ObservedObject var appAudio: AppAudioRouter
    /// The player shown, when its sound can be set apart from the Mac's.
    let routablePlayer: String?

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
        if let problem = appAudio.problems[player] {
            volumeNote(problem.message)
        } else {
            let volume = appAudio.route(for: player).volume
            MusicVolumeControl(
                volume: volume,
                isMuted: volume <= 0.01,
                waveformColor: waveformColor,
                icon: appIcon,
                name: sourceName.isEmpty ? "This app" : sourceName,
                onVolumeChange: { appAudio.setVolume($0, for: player) },
                onToggleMute: { appAudio.toggleMute(player) }
            )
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
                    ArtworkRing(artwork: artwork, appIcon: appIcon, progress: isLivestream ? nil : progress,
                                color: waveformColor, diameter: 48, lineWidth: 2.5)
                        .id(artworkTransitionKey)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .animation(.easeInOut(duration: 0.28), value: artworkTransitionKey)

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
                    MusicOutputButton(output: audioOutput, router: appAudio, player: routablePlayer,
                                      playerName: sourceName, width: 28, height: 34)
                }
            }

            if isVolumeControlExpanded {
                VStack(spacing: MusicPageMetrics.volumeSpacing) {
                    if let routablePlayer {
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

private struct MusicVolumeControl: View {
    let volume: Double
    let isMuted: Bool
    let waveformColor: Color
    /// An app's icon in place of the speaker, for that app's own level.
    var icon: NSImage?
    let name: String
    let onVolumeChange: (Double) -> Void
    let onToggleMute: () -> Void

    private var displayVolume: Double {
        isMuted ? 0 : min(max(volume, 0), 1)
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

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggleMute) {
                Group {
                    if let icon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 16, height: 16)
                            .opacity(isMuted ? 0.4 : 1)
                    } else {
                        Image(systemName: volumeIconName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isMuted ? .white.opacity(0.45) : .white.opacity(0.86))
                    }
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(IslandControlButtonStyle())
            .help(isMuted ? "Unmute \(name)" : "Mute \(name)")
            .accessibilityLabel(isMuted ? "Unmute \(name)" : "Mute \(name)")

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let fillWidth = width * displayVolume
                let scrollStep = 0.006

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.12))
                        .frame(height: 5)

                    Capsule()
                        .fill(isMuted ? Color.white.opacity(0.35) : waveformColor)
                        .frame(width: fillWidth, height: 5)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                        .offset(x: min(max(fillWidth - 5.5, 0), width - 11))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let nextVolume = min(max(value.location.x / width, 0), 1)
                            onVolumeChange(nextVolume)
                        }
                )
                .overlay(
                    ScrollSwipeCatcher { _, deltaY in
                        let nextVolume = min(max(displayVolume + (Double(deltaY) * scrollStep), 0), 1)
                        onVolumeChange(nextVolume)
                    }
                )
            }
            .frame(height: 24)
            .help("\(name) volume")
            .accessibilityElement()
            .accessibilityLabel("\(name) volume")
            .accessibilityValue("\(Int((displayVolume * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in
                onVolumeChange(min(max(displayVolume + (direction == .increment ? 0.05 : -0.05), 0), 1))
            }

            Text("\(Int((displayVolume * 100).rounded()))%")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.56))
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 2)
    }
}
