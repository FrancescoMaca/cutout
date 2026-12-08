import SwiftUI
import AppKit
import Combine

/// An overview: what's active right now on top (or the time), then cards for weather, calendar and the camera.
/// Each part opens its full page.
struct HomeTabView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var music: MusicManager
    @ObservedObject var settings: SettingsManager
    @ObservedObject var weather: WeatherManager
    @ObservedObject var calendar: CalendarManager
    @ObservedObject var camera: CameraManager
    @ObservedObject var calls: CallMonitor
    @ObservedObject var discord: DiscordManager
    @ObservedObject var timer: TimerManager

    init(model: IslandModel) {
        let environment = model.environment
        self.model = model
        self.music = environment.music
        self.settings = environment.settings
        self.weather = environment.weather
        self.calendar = environment.calendar
        self.camera = environment.camera
        self.calls = environment.calls
        self.discord = environment.discord
        self.timer = environment.timer
    }

    var body: some View {
        Group {
            if model.showsMirror {
                mirror
            } else {
                VStack(spacing: 8) {
                    topStrip
                        .frame(height: 62)

                    HStack(spacing: 8) {
                        if settings.enableWeather {
                            weatherCard
                        }
                        calendarCard
                        cameraCard
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .onAppear {
            weather.refresh()
            calendar.refresh()
        }
        .onDisappear { camera.stop() }
    }

    // MARK: Top strip

    private var showsMusic: Bool { settings.showMusic && music.hasNowPlayingContent }

    private var activeCount: Int {
        [calls.call != nil, showsMusic, timer.showsInIsland].filter { $0 }.count
    }

    /// One tile for each thing going on right now. With nothing going on, the time.
    @ViewBuilder
    private var topStrip: some View {
        if activeCount == 0 {
            clock
                .panelCard()
        } else {
            HStack(spacing: 8) {
                if let call = calls.call {
                    callTile(call)
                }
                if showsMusic {
                    musicTile
                }
                if timer.showsInIsland {
                    timerTile
                }
            }
        }
    }

    /// With three tiles there's only room for the essentials.
    private var isCrowded: Bool { activeCount > 2 }

    private func callTile(_ call: ActiveCall) -> some View {
        // The voice channel and its server, when Discord is connected.
        let isChannel = discord.isDescribing(call)

        return HStack(spacing: 9) {
            if isChannel {
                DiscordServerIcon(discord: discord, fallback: calls.icon, size: isCrowded ? 30 : 38)
            } else {
                CallIcon(icon: calls.icon, person: call.person, size: isCrowded ? 30 : 38)
            }

            VStack(alignment: .leading, spacing: 2) {
                badge(call.meeting == nil && call.isBrowser ? "Mic in use" : "On a call", color: .green)
                Text(isChannel ? discord.channelTitle : call.meeting?.title ?? call.person?.name ?? call.name)
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    CallDuration(started: call.started)
                    if !isCrowded {
                        Text("· \(isChannel ? discord.placeName : call.meeting?.title == nil && call.person == nil ? call.status : call.name)")
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
            }

            Spacer(minLength: 0)

            if calls.needsAutomation && call.isBrowser && call.meeting == nil {
                PanelIconButton(symbolName: "exclamationmark.triangle.fill",
                                label: "Allow Automation so Cutout can name this call", isActive: true) {
                    model.close()
                    calls.openAutomationSettings()
                }
            }
            if isChannel && !isCrowded {
                let isSilenced = discord.isMuted || discord.isDeafened
                PanelIconButton(symbolName: isSilenced ? "mic.slash.fill" : "mic.fill",
                                label: isSilenced ? "Unmute" : "Mute", isActive: isSilenced) {
                    discord.toggleMute()
                }
                PanelIconButton(symbolName: discord.isDeafened ? "speaker.slash.fill" : "headphones",
                                label: discord.isDeafened ? "Undeafen" : "Deafen", isActive: discord.isDeafened) {
                    discord.toggleDeafen()
                }
            }
            PanelIconButton(symbolName: "arrow.up.forward.app", label: "Open \(call.appName)") {
                model.openCallApp()
            }
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panelCard()
    }

    private var musicTile: some View {
        // On its own the tile has room for every control and the artist.
        let isAlone = activeCount == 1

        return HStack(spacing: isAlone ? 8 : 2) {
            Button { model.select(.music) } label: {
                HStack(spacing: 9) {
                    if !isCrowded {
                        artwork
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        badge(music.isPlaying ? "Music" : "Paused", color: music.waveformColor)
                        Text(music.trackTitle.isEmpty ? "Now Playing" : music.trackTitle)
                            .font(.system(size: 12, weight: .bold))
                            .lineLimit(1)
                        Text(music.artistName.isEmpty ? music.sourceName : music.artistName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7)
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(SubtleHoverButtonStyle(cornerRadius: 12))

            Group {
                if isAlone {
                    PanelIconButton(symbolName: "backward.fill", label: "Previous") { music.previousTrack() }
                }
                PanelIconButton(symbolName: music.isPlaying ? "pause.fill" : "play.fill",
                                label: music.isPlaying ? "Pause" : "Play") { model.togglePlay() }
                if isAlone {
                    PanelIconButton(symbolName: "forward.fill", label: "Next") { music.nextTrack() }
                }
            }
            .disabled(!music.isControllable)
            .opacity(music.isControllable ? 1 : 0.4)
        }
        .padding(.trailing, isAlone ? 10 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .switchesPlayers(music)
        .panelCard()
    }

    @ViewBuilder
    private var timerTile: some View {
        if let item = timer.featured {
            HStack(spacing: 2) {
                Button { model.select(.timer) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        badge(timer.activeCount > 1 ? "\(item.name) +\(timer.activeCount - 1)" : item.name,
                              color: .orange)
                            .lineLimit(1)
                        TimelineView(.periodic(from: .now, by: 0.5)) { context in
                            Text(item.clock(at: context.date))
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .opacity(item.isRunning ? 1 : 0.5)
                        }
                    }
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
                .buttonStyle(SubtleHoverButtonStyle(cornerRadius: 12))

                Button { timer.toggle(item.id) } label: {
                    Image(systemName: item.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(IslandControlButtonStyle(pressedScale: 0.78))
                .accessibilityLabel(item.isRunning ? "Pause" : "Resume")
            }
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .panelCard()
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(text.uppercased())
                .font(.system(size: 8, weight: .bold))
                .kerning(0.4)
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
        }
    }

    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(alignment: .firstTextBaseline) {
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Spacer()
                Text(context.date, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 14)
            .frame(maxHeight: .infinity)
        }
    }

    private var artwork: some View {
        ArtworkRing(
            artwork: music.artworkImage, appIcon: music.sourceIcon,
            progress: music.durationMs > 0 ? CGFloat(music.playbackPosition / music.durationMs) : nil,
            color: music.waveformColor,
            diameter: activeCount == 1 ? 46 : 36
        )
    }

    // MARK: Cards

    private var weatherCard: some View {
        card(title: weather.place?.name ?? "Weather") {
            model.select(.weather)
        } content: {
            if let forecast = weather.forecast, weather.place != nil {
                let condition = WeatherCondition.describe(forecast.current.weather_code,
                                                          isDay: forecast.current.is_day == 1)
                HStack(spacing: 6) {
                    Image(systemName: condition.symbol)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 20))
                    Text("\(Int(forecast.current.temperature_2m.rounded()))°")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                }
                Text(condition.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            } else {
                hint(symbol: "cloud.sun.fill", text: weather.place == nil ? "Choose a city" : "Open forecast")
            }
        }
    }

    private var calendarCard: some View {
        card(title: "Up next") {
            if calendar.access == .granted {
                model.close()
                calendar.openCalendarApp()
            } else {
                calendar.requestAccess()
            }
        } content: {
            switch calendar.access {
            case .notAsked:
                hint(symbol: "calendar", text: "Show my events")
            case .denied:
                hint(symbol: "calendar.badge.exclamationmark", text: "Allow in Settings")
            case .granted:
                if calendar.events.isEmpty {
                    hint(symbol: "calendar", text: "Nothing this week")
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(calendar.events.prefix(2)) { event in
                            eventRow(event)
                        }
                    }
                }
            }
        }
    }

    private func eventRow(_ event: UpcomingEvent) -> some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(event.color)
                .frame(width: 3, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Text(timeLabel(event))
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timeLabel(_ event: UpcomingEvent) -> String {
        let day = Calendar.current.isDateInToday(event.start)
            ? "Today"
            : event.start.formatted(.dateTime.weekday(.abbreviated))
        if event.isAllDay { return "\(day), all day" }
        return "\(day) \(event.start.formatted(.dateTime.hour().minute()))"
    }

    private var cameraCard: some View {
        card(title: "Mirror") {
            model.setMirror(true)
        } content: {
            hint(symbol: "web.camera", text: "Check camera")
        }
    }

    private func card<Content: View>(title: String, action: @escaping () -> Void,
                                     @ViewBuilder content: () -> Content) -> some View {
        let inner = content()
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                Spacer(minLength: 0)
                inner
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .buttonStyle(SubtleHoverButtonStyle(hoverScale: 1.02, cornerRadius: 12))
        .panelCard()
    }

    private func hint(symbol: String, text: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Camera

    private var mirror: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.white.opacity(0.07))

            if camera.isDenied {
                VStack(spacing: 0) {
                    PanelEmptyState(symbolName: "video.slash", title: "Camera access is off")
                    PanelChip(title: "Open Privacy Settings", isSelected: true) { camera.openPrivacySettings() }
                        .padding(.bottom, 24)
                }
            } else if camera.isActive {
                CameraPreview(session: camera.session)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .topTrailing) {
            PanelChip(title: "Close", isSelected: true) {
                model.setMirror(false)
            }
            .background(.black.opacity(0.45), in: Capsule())
            .padding(8)
        }
    }
}
