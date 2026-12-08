//
//  DiscordCallViews.swift
//  Cutout
//
//  The hover preview for a Discord voice channel: where you are, who's there and the controls.
//

import SwiftUI
import AppKit

enum DiscordCardMetrics {
    static let width: CGFloat = 390
    static let headerHeight: CGFloat = 40
    static let membersHeight: CGFloat = 24
    static let buttonsHeight: CGFloat = 32
    static let soundboardHeight: CGFloat = 112
    static let spacing: CGFloat = 9
    static let topPadding: CGFloat = 4
    private static let bottomPadding: CGFloat = 12
    /// The room the preview already leaves above its content.
    private static let previewPadding: CGFloat = 4

    /// The height under the notch row.
    static func height(_ size: DiscordCardSize) -> CGFloat {
        let controls = previewPadding + topPadding + headerHeight + membersHeight + buttonsHeight
            + 2 * spacing + bottomPadding
        return size == .soundboard ? controls + spacing + soundboardHeight : controls
    }
}

/// The server's icon, shaped like in Discord. A direct call shows the other person instead.
struct DiscordServerIcon: View {
    @ObservedObject var discord: DiscordManager
    let fallback: NSImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let url = discord.guild?.iconURL, let image = discord.images[url] {
                picture(image)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            } else if let guild = discord.guild {
                // A server without an icon goes by its initials.
                Text(guild.name.split(separator: " ").prefix(3).compactMap(\.first).map { String($0) }.joined())
                    .font(.system(size: size * 0.34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(width: size, height: size)
                    .background(Color(red: 0.35, green: 0.40, blue: 0.95),
                                in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            } else if discord.channel?.guildID == nil, let url = discord.others.first?.avatarURL,
                      let image = discord.images[url] {
                picture(image)
                    .clipShape(Circle())
            } else if let fallback {
                picture(fallback)
            } else {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .frame(width: size, height: size)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(discord.placeName)
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
    }
}

struct DiscordCallCard: View {
    let model: IslandModel
    @ObservedObject var discord: DiscordManager
    let started: Date
    let appIcon: NSImage?
    /// Lets the icon travel to its place beside the notch.
    let swap: Namespace.ID

    var body: some View {
        VStack(spacing: DiscordCardMetrics.spacing) {
            header
                .frame(height: DiscordCardMetrics.headerHeight)

            Group {
                if let notice = discord.notice {
                    Text(notice)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(notice)
                } else {
                    DiscordMemberStrip(discord: discord, voices: discord.voices)
                }
            }
            .frame(height: DiscordCardMetrics.membersHeight)

            controls
                .frame(height: DiscordCardMetrics.buttonsHeight)

            if discord.showsSoundboard {
                DiscordSoundboard(discord: discord)
                    .frame(height: DiscordCardMetrics.soundboardHeight)
                    .transition(.opacity)
            }
        }
        .padding(.top, DiscordCardMetrics.topPadding)
    }

    private var header: some View {
        HStack(spacing: 11) {
            DiscordServerIcon(discord: discord, fallback: appIcon, size: 40)
                .matchedGeometryEffect(id: "call", in: swap, properties: .position)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                    Text(discord.channelTitle)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    Text(discord.placeName)
                        .lineLimit(1)
                    Text("·")
                    CallDuration(started: started)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.green)
            }

            Spacer(minLength: 6)

            PanelChip(title: "Open", isSelected: true) { model.openCallApp() }
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            button(discord.isMuted || discord.isDeafened ? "mic.slash.fill" : "mic.fill",
                   discord.isMuted || discord.isDeafened ? "Unmute" : "Mute",
                   fill: discord.isMuted || discord.isDeafened ? Color.red.opacity(0.75) : nil) {
                discord.toggleMute()
            }
            button(discord.isDeafened ? "speaker.slash.fill" : "headphones",
                   discord.isDeafened ? "Undeafen" : "Deafen",
                   fill: discord.isDeafened ? Color.red.opacity(0.75) : nil) {
                discord.toggleDeafen()
            }
            button("video.fill",
                   discord.isCameraOn == true ? "Turn the camera off"
                       : discord.isCameraOn == false ? "Turn the camera on" : "Switch the camera",
                   fill: discord.isCameraOn == true ? Color.green.opacity(0.7) : nil) {
                discord.toggleCamera()
            }
            button("square.grid.2x2.fill", discord.showsSoundboard ? "Hide the soundboard" : "Soundboard",
                   fill: discord.showsSoundboard ? Color.white.opacity(0.28) : nil) {
                // The preview is about to change size under the pointer.
                model.noteResize()
                withAnimation(IslandModel.spring) {
                    discord.setShowsSoundboard(!discord.showsSoundboard)
                }
            }
            button("phone.down.fill", "Leave the call", tint: .red, fill: nil) {
                discord.leave()
            }
        }
    }

    private func button(_ symbol: String, _ label: String, tint: Color = .white, fill: Color?,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity)
                .frame(height: DiscordCardMetrics.buttonsHeight)
                .background(fill ?? Color.white.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(IslandControlButtonStyle(hoverScale: 1.04, hoverBackgroundOpacity: 0.04))
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Everyone in the channel. A green ring marks whoever is talking.
private struct DiscordMemberStrip: View {
    @ObservedObject var discord: DiscordManager
    @ObservedObject var voices: DiscordVoices

    private static let limit = 9

    var body: some View {
        let members = discord.channel?.members ?? []

        HStack(spacing: 6) {
            ForEach(members.prefix(Self.limit)) { member in
                avatar(member)
            }
            if members.count > Self.limit {
                Text("+\(members.count - Self.limit)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 4)
            Text(members.count == 1 ? "1 person" : "\(members.count) people")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .fixedSize()
        }
    }

    private func avatar(_ member: DiscordMember) -> some View {
        let isSpeaking = voices.speaking.contains(member.id)

        return Group {
            if let url = member.avatarURL, let image = discord.images[url] {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(String(member.name.prefix(1)).uppercased())
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.gray.gradient)
            }
        }
        .frame(width: 22, height: 22)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.green, lineWidth: isSpeaking ? 2 : 0))
        .overlay(alignment: .bottomTrailing) {
            if member.isMuted || member.isDeafened {
                Image(systemName: member.isDeafened ? "speaker.slash.fill" : "mic.slash.fill")
                    .font(.system(size: 6, weight: .bold))
                    .frame(width: 11, height: 11)
                    .background(Color.red, in: Circle())
                    .offset(x: 2, y: 2)
            }
        }
        .help(member.name)
        .accessibilityElement()
        .accessibilityLabel(member.name + (isSpeaking ? ", talking" : "")
            + (member.isDeafened ? ", deafened" : member.isMuted ? ", muted" : ""))
    }
}

private struct DiscordSoundboard: View {
    @ObservedObject var discord: DiscordManager

    var body: some View {
        if discord.sounds.isEmpty {
            Text(discord.isLoadingSounds ? "Loading sounds…" : "Discord didn't list any sounds.")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(discord.sounds) { sound in
                        tile(sound)
                    }
                }
            }
            .panelScrollClip()
        }
    }

    private func tile(_ sound: DiscordSound) -> some View {
        Button { discord.play(sound) } label: {
            HStack(spacing: 5) {
                if let emoji = sound.emoji {
                    Text(emoji)
                } else {
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(.white.opacity(0.5))
                }
                Text(sound.name)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .panelCard(cornerRadius: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandControlButtonStyle(hoverScale: 1.03, hoverBackgroundOpacity: 0.06))
        .help("Play \(sound.name)")
    }
}
