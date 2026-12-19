import SwiftUI
import AppKit
import Combine

/// The hover preview: a closer look at whatever the closed island is showing.
struct PeekView: View {
    let model: IslandModel
    let size: CGSize
    /// What's in the middle. Passed in, so that a swap always redraws this view.
    let content: PeekContent
    @ObservedObject var music: MusicManager
    @ObservedObject var timer: TimerManager
    @ObservedObject var battery: BatteryManager
    @ObservedObject var settings: SettingsManager
    @ObservedObject var calls: CallMonitor
    @ObservedObject var discord: DiscordManager
    @ObservedObject var lyrics: NotchLyrics

    /// Links each thing's place beside the notch with its place in the middle, so it travels between them.
    @Namespace private var swap
    @State private var hasArrived = false

    init(model: IslandModel, size: CGSize, content: PeekContent) {
        let environment = model.environment
        self.model = model
        self.size = size
        self.content = content
        self.music = environment.music
        self.timer = environment.timer
        self.battery = environment.battery
        self.settings = environment.settings
        self.calls = environment.calls
        self.discord = environment.discord
        self.lyrics = environment.notchLyrics
    }

    var body: some View {
        VStack(spacing: 0) {
            notchRow

            // On top of each other, so that during a swap the one leaving takes no room from the other.
            ZStack(alignment: .top) {
                switch content {
                case .call: callPeek
                case .music: musicPeek
                case .timer: timerPeek
                case .status: statusPeek
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .frame(width: size.width, height: max(0, size.height - model.closedHeight), alignment: .top)
            .offset(y: hasArrived ? 0 : -10)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        // Clicking anywhere that is not a control opens the full island.
        .onTapGesture { model.handleClick() }
        .onAppear {
            withAnimation(IslandModel.spring) { hasArrived = true }
        }
    }

    // MARK: Beside the notch

    private var hasPlayer: Bool { settings.showMusic && music.hasNowPlayingContent }

    /// Whatever isn't in the middle, where the closed island has it: calls and timers left of
    /// the notch, music right. A call and a timer without music take a side each.
    private var notchRow: some View {
        let hasCall = calls.call != nil
        let hasTimers = timer.showsInIsland

        return HStack(spacing: 0) {
            if hasCall && content != .call {
                callCorner
            }
            if hasPlayer && hasTimers && content != .timer {
                timerCorner
            }
            Spacer(minLength: 0)
            if hasPlayer && content != .music {
                musicCorner
            }
            if !hasPlayer && hasCall && hasTimers && content != .timer {
                timerCorner
            }
        }
        // With the buttons' own padding, the same inset as on the closed island.
        .padding(.horizontal, 8)
        .frame(width: size.width, height: model.closedHeight)
        // The closed island sits this much lower under the pointer.
        .offset(y: 3)
    }

    @ViewBuilder
    private var callCorner: some View {
        if let call = calls.call {
            Button { model.showInPeek(.call) } label: {
                HStack(spacing: IdleArrangement.Activity.pairSpacing) {
                    CallIcon(icon: calls.icon, person: call.person, size: 20)
                        .frame(width: IdleArrangement.Activity.call.iconWidth)
                        .matchedGeometryEffect(id: "call", in: swap, properties: .position)
                    CallDuration(started: call.started)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.green)
                }
                .padding(.horizontal, 4)
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(IslandControlButtonStyle(hoverScale: 1.04))
            .help("Show the call")
            .accessibilityLabel("Show the call")
        }
    }

    private var timerCorner: some View {
        Button { model.showInPeek(.timer) } label: {
            HStack(spacing: IdleArrangement.Activity.pairSpacing) {
                TimerGlyph(timer: timer)
                    .frame(width: IdleArrangement.Activity.timer.iconWidth)
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    Text(timeText(at: context.date))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                        .opacity(timer.featured?.isRunning == true ? 1 : 0.55)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .matchedGeometryEffect(id: "timer", in: swap, properties: .position)
            .padding(.horizontal, 4)
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(IslandControlButtonStyle(hoverScale: 1.04))
        .help("Show the timers")
        .accessibilityLabel("Show the timers")
    }

    private var musicCorner: some View {
        Button { model.showInPeek(.music) } label: {
            HStack(spacing: IdleArrangement.Activity.pairSpacing) {
                ArtworkRing(artwork: music.artworkImage, appIcon: music.sourceIcon, progress: progress,
                            color: music.waveformColor, diameter: min(26, model.closedHeight - 4))
                    .matchedGeometryEffect(id: "artwork", in: swap, properties: .position)
                MusicWaveformView(isPlaying: music.isPlaying, color: music.waveformColor,
                                  skipIndicator: model.skipIndicator)
                    .frame(width: 36, height: 18)
                    .matchedGeometryEffect(id: "bars", in: swap, properties: .position)
            }
            .padding(.horizontal, 4)
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(IslandControlButtonStyle(hoverScale: 1.04))
        .help("Show the music")
        .accessibilityLabel("Show the music")
    }

    // MARK: Call

    @ViewBuilder
    private var callPeek: some View {
        if let call = calls.call, discord.isDescribing(call) {
            DiscordCallCard(model: model, discord: discord, started: call.started,
                            appIcon: calls.icon, swap: swap)
        } else if let call = calls.call {
            HStack(spacing: 12) {
                CallIcon(icon: calls.icon, person: call.person, size: 40)
                    .matchedGeometryEffect(id: "call", in: swap, properties: .position)

                VStack(alignment: .leading, spacing: 2) {
                    Text(call.person?.name ?? call.name)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text((call.person == nil ? call.status : call.name) + " ·")
                        CallDuration(started: call.started)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.green)
                }

                Spacer(minLength: 6)

                if calls.needsContacts {
                    PanelChip(title: "Allow Contacts", isSelected: false) {
                        model.close()
                        calls.openContactsSettings()
                    }
                }

                PanelChip(title: "Open", isSelected: true) { model.openCallApp() }
            }
            .padding(.top, 8)
        }
    }

    // MARK: Music

    private var progress: CGFloat? {
        guard music.durationMs > 0 else { return nil }
        return CGFloat(min(max(music.playbackPosition / music.durationMs, 0), 1))
    }

    private var musicPeek: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                ArtworkRing(artwork: music.artworkImage, appIcon: music.sourceIcon, progress: progress,
                            color: music.waveformColor, diameter: 38, lineWidth: 2)
                    .matchedGeometryEffect(id: "artwork", in: swap, properties: .position)

                VStack(alignment: .leading, spacing: 1) {
                    Text(music.trackTitle.isEmpty ? "Now Playing" : music.trackTitle)
                        .font(.system(size: 13, weight: .bold))
                        .lineLimit(1)
                    Text(music.artistName.isEmpty ? music.sourceName : music.artistName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                MusicWaveformView(isPlaying: music.isPlaying, color: music.waveformColor,
                                  skipIndicator: model.skipIndicator)
                    .frame(width: 32, height: 16)
                    .matchedGeometryEffect(id: "bars", in: swap, properties: .position)
            }
            .frame(height: 38)

            if progress != nil {
                MusicScrubber(music: music)
            }

            ZStack {
                HStack(spacing: 14) {
                    control("backward.fill", "Previous", size: 13) { music.previousTrack() }
                    control(music.isPlaying ? "pause.fill" : "play.fill",
                            music.isPlaying ? "Pause" : "Play", size: 17) { model.togglePlay() }
                    control("forward.fill", "Next", size: 13) { music.nextTrack() }
                }
                .disabled(!music.isControllable)
                .opacity(music.isControllable ? 1 : 0.4)

                HStack(spacing: 2) {
                    if lyrics.offersLyrics() {
                        control(settings.notchLyrics ? "quote.bubble.fill" : "quote.bubble",
                                settings.notchLyrics ? "Hide lyrics" : "Show lyrics", size: 13,
                                tint: settings.notchLyrics ? music.waveformColor : .white) {
                            if !lyrics.offersLyrics(timedOnly: true) {
                                model.openFullLyrics()
                            } else {
                                model.toggleNotchLyrics()
                            }
                        }
                    }
                    Spacer()
                    MusicOutputButton(output: model.environment.audioOutput, router: model.environment.appAudio,
                                      player: music.routablePlayerID, playerName: music.sourceName)
                    control("arrow.up.forward.app", music.sourceName.isEmpty ? "Open the player" : "Open \(music.sourceName)",
                            size: 13) { model.openPlayerApp() }
                }
            }
            .frame(height: 28)

            if lyrics.content != .off {
                Button { model.openFullLyrics() } label: {
                    NotchLyricsLines(content: lyrics.content, music: music)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show all the lyrics")
            }
        }
    }

    private func control(_ symbol: String, _ label: String, size: CGFloat, tint: Color = .white,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 28)
        }
        .buttonStyle(IslandControlButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: Timers

    private func timeText(at date: Date) -> String {
        timer.featured?.clock(at: date) ?? ""
    }

    /// Every timer still going, in the order of the Timer page so that rows don't trade places.
    private var runningTimers: [TimerItem] {
        timer.items.filter { !$0.isDone }
    }

    private var timerPeek: some View {
        let items = runningTimers

        return ScrollView(showsIndicators: false) {
            VStack(spacing: IslandLayout.peekTimerRowSpacing) {
                ForEach(items) { item in
                    timerRow(item, isAlone: items.count == 1)
                }
            }
        }
        .scrollDisabled(items.count <= IslandLayout.peekTimerMaxRows)
        // Without this, a row on its way from beside the notch is cut off at the top of the list.
        .scrollClipDisabled(items.count <= IslandLayout.peekTimerMaxRows)
        .frame(height: IslandLayout.peekTimerListHeight(count: items.count))
    }

    private func timerRow(_ item: TimerItem, isAlone: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                TimelineView(.periodic(from: .now, by: 0.2)) { context in
                    Text(item.clock(at: context.date))
                        .font(.system(size: isAlone ? 28 : 24, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .opacity(item.isRunning ? 1 : 0.5)
                }
            }
            // The one that was beside the notch travels to and from its own row.
            .matchedGeometryEffect(id: item.id == timer.featured?.id ? "timer" : "timer \(item.id)",
                                   in: swap, properties: .position)

            Spacer()

            PanelChip(title: "Remove", isSelected: false) { remove(item) }
            PanelChip(title: item.isRunning ? "Pause" : "Resume", isSelected: true) {
                timer.toggle(item.id)
            }
        }
        .frame(height: IslandLayout.peekTimerRowHeight)
    }

    private func remove(_ item: TimerItem) {
        // The preview is about to change size under the pointer.
        model.noteResize()
        timer.remove(item.id)
        guard !timer.showsInIsland else { return }
        if hasPlayer {
            model.showInPeek(.music)
        } else if calls.call != nil {
            model.showInPeek(.call)
        } else {
            model.close()
        }
    }

    // MARK: Nothing playing or timing

    private var statusPeek: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    Text(context.date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }

                Spacer()

                if settings.showBattery && battery.isBatteryAvailable {
                    Label("\(battery.batteryLevel)%",
                          systemImage: battery.isCharging ? "battery.100.bolt" : BatterySymbol.name(for: battery.batteryLevel))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(battery.isCharging ? Color.green : .white)
                }
            }
        }
        .padding(.top, 4)
    }
}
