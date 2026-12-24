import SwiftUI
import AppKit
import Combine

struct MusicTabView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var music: MusicManager
    @ObservedObject var settings: SettingsManager
    @ObservedObject var lyrics: NotchLyrics
    let size: CGSize

    var body: some View {
        if !settings.showMusic {
            VStack(spacing: 0) {
                PanelEmptyState(symbolName: "music.note", title: "Now playing is off")
                PanelChip(title: "Turn it on", isSelected: true) { settings.showMusic = true }
                    .padding(.bottom, 28)
            }
        } else if music.hasNowPlayingContent {
            if model.showsLyrics && lyrics.offersLyrics() {
                LyricsView(model: model, music: music, store: model.environment.lyrics, size: size)
            } else {
                player
                    // Shuffle can also be changed in Music itself.
                    .task(id: music.currentTrackIdentity) { music.refreshShuffleState() }
                    .task(id: LyricsQuery(playing: music)) { await searchOtherPlayers() }
            }
        } else {
            VStack(spacing: 0) {
                PanelEmptyState(symbolName: "music.note", title: "Nothing is playing",
                                detail: "Start a song or video and the controls show up here.")
                PanelChip(title: "Open Music", isSelected: true) { openMusicApp() }
                    .padding(.bottom, 24)
            }
        }
    }

    /// Songs from other players are looked up as they start, so the lyrics button can appear.
    private func searchOtherPlayers() async {
        let query = LyricsQuery(playing: music)
        guard music.currentSource == .system || music.currentSource == .spotify, query.couldBeSong,
              !query.title.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(800))
        guard !Task.isCancelled else { return }
        model.environment.lyrics.load(query)
    }

    private func openMusicApp() {
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: "com.apple.Music") else { return }
        model.close()
        workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private var player: some View {
        ExpandedMusicView(
            artwork: music.artworkImage,
            appIcon: music.sourceIcon,
            artworkTransitionKey: "\(music.trackTitle)|\(music.artistName)|\(music.albumTitle)",
            title: music.trackTitle,
            artist: music.artistName,
            sourceName: music.sourceName,
            isPlaying: music.isPlaying,
            isShuffleEnabled: music.isShuffleEnabled,
            isShuffleControlAvailable: music.isShuffleControlAvailable,
            isControllable: music.isControllable,
            isLivestream: music.durationMs <= 0,
            waveformColor: music.waveformColor,
            playbackPositionText: timeText(music.playbackPosition / 1000),
            durationText: timeText(music.durationMs / 1000),
            progress: music.durationMs > 0 ? CGFloat(min(max(music.playbackPosition / music.durationMs, 0), 1)) : 0,
            outputVolume: music.outputVolume,
            isOutputMuted: music.isOutputMuted,
            canSetVolume: music.canSetOutputVolume,
            isVolumeControlExpanded: model.showsMusicVolume,
            size: size,
            showsLyricsButton: lyrics.offersLyrics(),
            isNotchLyricsOn: settings.notchLyrics,
            needsShuffleAccess: music.currentSource == .appleMusic && music.isMusicAutomationDenied,
            playPauseBounce: model.playPauseBounce,
            lyrics: lyrics.content,
            music: music,
            audioOutput: model.environment.audioOutput,
            addons: model.environment.addons,
            routablePlayer: music.routablePlayerID,
            showsAppVolume: !model.environment.addons.contributions(to: AddonContribution.musicVolume).isEmpty,
            onPreviewSeek: { music.previewSeek(toProgress: $0) },
            onSeek: { music.seek(toProgress: $0) },
            onVolumeChange: { music.setOutputVolume($0) },
            onToggleMute: { music.toggleOutputMute() },
            onToggleVolumeControl: {
                withAnimation(IslandModel.spring) { model.showsMusicVolume.toggle() }
            },
            onToggleShuffle: {
                music.toggleShuffle(allowSpotifyAppleScript: settings.enableSpotifyAppleScriptControl)
            },
            onPrevious: { music.previousTrack() },
            onTogglePlay: { model.togglePlay() },
            onNext: { music.nextTrack() },
            onOpenSourceApp: { model.openPlayerApp() },
            onToggleLyrics: {
                // Words without timings have no two-line strip to switch on, so the button
                // opens the whole text instead.
                if lyrics.offersLyrics(), !lyrics.offersLyrics(timedOnly: true) {
                    model.openFullLyrics()
                } else {
                    model.toggleNotchLyrics()
                }
            },
            onShowAllLyrics: { model.openFullLyrics() },
            onOpenAutomationSettings: { openAutomationSettings() }
        )
    }

    private func openAutomationSettings() {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        guard let url = URL(string: address) else { return }
        model.close()
        NSWorkspace.shared.open(url)
    }

    private func timeText(_ totalSeconds: Double) -> String {
        let seconds = max(0, Int(totalSeconds.rounded()))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
