import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var settings: SettingsManager
    @ObservedObject var music: MusicManager
    @ObservedObject var battery: BatteryManager
    @ObservedObject var brightness: BrightnessManager
    @ObservedObject var network: NetworkStatusManager
    @ObservedObject var keepAwake: KeepAwakeManager
    @ObservedObject var timer: TimerManager
    @ObservedObject var prompter: PrompterManager
    @ObservedObject var calls: CallMonitor
    @ObservedObject var discord: DiscordManager
    @ObservedObject var lyrics: NotchLyrics
    @ObservedObject var fileJobs: FileJobCenter
    /// The display this window is on. The island is drawn on one display at a time.
    let displayID: CGDirectDisplayID
    @State private var localHover = false

    private var geo: IslandModel.DisplayGeometry {
        model.displays[displayID] ?? IslandModel.DisplayGeometry(
            closedHeight: model.closedHeight, idleWidth: model.idleWidth, hasHardwareNotch: model.hasHardwareNotch,
            notchOverhang: model.notchOverhang, isPill: model.isPill)
    }
    /// An island on a display other than the one in use only shows what is going on, closed.
    private var isMirror: Bool { model.activeDisplay != displayID }
    private var mode: IslandMode { isMirror ? .closed : model.mode }
    private var isHovered: Bool { isMirror ? localHover : model.isHovered }
    private var activeDrag: IslandModel.Drag? { isMirror ? nil : model.drag }
    /// This display's own animation speed.
    private var resize: Animation? { model.resizeAnimation?.speed(geo.prefs.animationSpeed) }

    private var showsMusic: Bool { settings.showMusic && music.hasNowPlayingContent }

    private var runningActivities: [IdleArrangement.Activity] {
        var running: [IdleArrangement.Activity] = []
        if calls.call != nil { running.append(.call) }
        if timer.showsInIsland { running.append(.timer) }
        if showsMusic { running.append(.music) }
        return running
    }

    /// The activities this display is to show, in its order of priority.
    private func shown(_ running: [IdleArrangement.Activity]) -> [IdleArrangement.Activity] {
        guard model.showsActivities(on: displayID) else { return [] }
        // One for all displays leaves each one's own choices as they are, and ignores them.
        if settings.activityRouting == .all { return running }
        return geo.prefs.activities.compactMap { key in running.first { $0.key == key } }
    }

    /// Calls, music and timers normally take over the closed island, as many at once as the
    /// setting allows. Chosen items can stay beside them. A pill has no chosen items.
    private var idleArrangement: IdleArrangement {
        let limit = min(max(settings.maxLiveActivities, 1), IdleArrangement.maxActivities)
        let activities = Array(shown(runningActivities).prefix(limit))
        if geo.isPill { return IdleArrangement(left: [], right: [], activities: activities, showsKeepAwake: false) }
        let showsItems = activities.isEmpty || settings.keepIdleItemsDuringActivity

        return IdleArrangement(
            left: showsItems ? available(settings.idleItems(on: .left)) : [],
            right: showsItems ? available(settings.idleItems(on: .right)) : [],
            activities: activities,
            showsKeepAwake: keepAwake.isActive && showsItems && activities.isEmpty
        ).fitted()
    }

    private var pillStyle: PillStyle? {
        guard geo.isPill else { return nil }
        let prefs = geo.prefs
        return PillStyle(idle: prefs.idle, dotSize: CGFloat(prefs.dotSize), maxWidth: CGFloat(prefs.maxPillWidth),
                         padding: CGFloat(prefs.padding),
                         widgetWidth: IdleItem(rawValue: prefs.idleWidget)?.width ?? 50)
    }

    private func available(_ items: [IdleItem]) -> [IdleItem] {
        items.filter { item in
            switch item {
            case .battery: return battery.isBatteryAvailable
            case .weather: return settings.enableWeather
            default: return true
            }
        }
    }

    private var layout: IslandLayout {
        IslandLayout(
            mode: mode,
            closedHeight: geo.closedHeight,
            configuredWidth: CGFloat(settings.islandWidth),
            idleWidth: geo.idleWidth,
            idle: idleArrangement,
            isHovered: isHovered,
            showsVolumeSlider: model.showsMusicVolume && model.selectedTab == .music && showsMusic,
            showsAppVolume: music.routablePlayerID != nil
                && !model.environment.addons.contributions(to: AddonContribution.musicVolume).isEmpty,
            tab: settings.isAvailable(model.selectedTab) ? model.selectedTab : .home,
            showsMirror: model.showsMirror,
            showsLyrics: model.showsLyrics && model.selectedTab == .music && showsMusic
                && lyrics.offersLyrics(),
            showsLyricsStrip: lyrics.showsStrip && showsMusic && !geo.isPill,
            hasLyricsLines: lyrics.content != .off && showsMusic,
            hasMusicPlayer: showsMusic,
            timerCount: timer.items.count,
            activeTimerCount: timer.activeCount,
            peekActivities: runningActivities,
            peekContent: model.peekContent,
            discordCard: discord.cardSize(for: calls.call),
            isReadingPrompt: prompter.isReading && prompter.hasText,
            addonPageSize: model.addonPageSize,
            isTucked: model.isTucked,
            hasHardwareNotch: geo.hasHardwareNotch,
            pill: pillStyle,
            notchOverhang: geo.notchOverhang,
            shelfRowsSetting: settings.shelfRows,
            hasJobStrip: fileJobs.visible != nil,
            hasShelfReport: fileJobs.report != nil
        )
    }

    var body: some View {
        island
            // The model needs to know how wide the resting island really is, wings included.
            .onChange(of: layout.settled(as: .closed).size.width, initial: true) { _, width in
                model.restingWidth = width
            }
    }

    @ViewBuilder
    private var island: some View {
        let layout = self.layout
        let drag = activeDrag
        let restLayout = layout.settled(as: .closed)
        let openLayout = layout.settled(as: .expanded)
        let (size, radius) = displayedShape(layout, rest: restLayout, open: openLayout, drag: drag)
        // 0 where the island is closed and 1 where it is open, as far along as it has got.
        let openness: CGFloat = drag.map { $0.opening ? $0.progress : 1 - $0.progress }
            ?? (mode == .expanded ? 1 : 0)
        let showsGlass = self.showsGlass(layout)

        ZStack(alignment: .top) {
            Color.clear
                .allowsHitTesting(false)

            // The size of the resting island, which never moves. Whatever the island above it is
            // doing, the real notch's edges stay covered.
            IslandShape(cornerRadius: backingRadius, floating: geo.isPill ? CGFloat(geo.prefs.cornerRadius) : nil)
                .fill(geo.isPill ? .clear : .black)
                .frame(
                    width: model.isTucked ? layout.size.width + 16 : geo.idleWidth + 2 * backingRadius,
                    height: model.isTucked ? layout.size.height : geo.closedHeight
                )
                .allowsHitTesting(false)
                .animation(resize, value: model.isTucked)

            IslandGlassBackdrop(
                width: size.width,
                height: size.height,
                cornerRadius: radius,
                scale: layout.hoverScale,
                top: geo.closedHeight,
                material: surfaceTheme(layout).material,
                isShowing: showsGlass
            )
            // The frost fades out early on the way closed, as the dark core takes over. It is placed by
            // hand each frame and trails the island a little, which would show as a pale edge.
            .opacity(glassFade(openness))
            .animation(resize, value: glassFade(openness))
            // Timed exactly like the island, which it has to stay under.
            .animation(resize, value: size.width)
            .animation(resize, value: size.height)
            .animation(resize, value: radius)

            IslandContainerView(
                size: size,
                cornerRadius: radius,
                shadowOpacity: castsShadow ? 0.2 : 0,
                glass: glass(layout, isShowing: showsGlass)
            ) {
                if showsExpandedLayer(drag) && layout.tab == .weather && !model.isTucked {
                    // The sky sits over the island's own background and under the page.
                    WeatherBackdrop(weather: model.environment.weather, size: size,
                                    cornerRadius: radius, solidHeight: geo.closedHeight)
                        .transition(.opacity)
                }
                if !model.isTucked {
                    layers(layout, rest: restLayout, open: openLayout, drag: drag, openness: openness)
                        // Leaves at once on locking, and fades back in as the island grows.
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .frame(width: size.width + radius * 2, height: size.height, alignment: .top)
            // Between closed and open, a soft dark core grows out from the middle, as on iOS.
            .modifier(OpenMorph(kind: .dark, openness: openness))
            .clipShape(IslandShape(cornerRadius: radius, floating: geo.isPill ? CGFloat(geo.prefs.cornerRadius) : nil))
            .overlay(alignment: .top) {
                // The faint rim that brightens on hover over the empty notch.
                if layout.usesIdleNotch {
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(Color.white.opacity(isHovered ? 0.09 : 0.04), lineWidth: 1)
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if !model.isTucked, !geo.isPill, let color = settings.edgeColor.color(automatic: activityColor(layout)) {
                    IslandEdgeGlow(cornerRadius: radius, color: color)
                        .frame(width: size.width + radius * 2, height: size.height)
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .overlay { gestureLayer(size: size) }
            .overlay(alignment: .bottom) { stripsLayer(layout) }
            .shadow(color: .black.opacity(model.isTucked ? 0 : 0.12), radius: 12)
            .scaleEffect(layout.hoverScale, anchor: .top)
            .onHover { inside in
                if isMirror {
                    localHover = inside
                    if inside { model.pointerReached(displayID) }
                } else {
                    model.handleHover(inside)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: Binding(
                get: { model.isDropTargeted },
                set: { model.setDropTargeted($0) }
            )) { providers in
                model.handleDrop(providers)
            }
            .animation(resize, value: size.width)
            .animation(resize, value: size.height)
            .animation(resize, value: radius)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        // A floating island hangs clear of the top edge.
        .padding(.top, geo.isPill ? CGFloat(geo.prefs.topOffset) : 0)
        .environment(\.islandFloating, geo.isPill ? CGFloat(geo.prefs.cornerRadius) : nil)
        .preferredColorScheme(.dark)
    }

    /// The notch's own tight corners, where there is one to cover. Elsewhere the backing has to
    /// be as round as the island, or its corners would show around it.
    private var backingRadius: CGFloat {
        geo.hasHardwareNotch || model.isTucked ? 8 : 12
    }

    /// The color of what the island is showing: the thing in the middle of the preview or the
    /// open page, and otherwise the most important thing going on.
    private func activityColor(_ layout: IslandLayout) -> Color {
        let shown: IdleArrangement.Activity?
        switch (mode, layout.tab) {
        case (.peek, _):
            switch layout.peekContent {
            case .call: shown = .call
            case .music: shown = .music
            case .timer: shown = .timer
            case .status: shown = nil
            }
        case (.expanded, .music) where showsMusic: shown = .music
        case (.expanded, .timer) where timer.showsInIsland: shown = .timer
        case (.musicPreview, _): shown = .music
        default: shown = runningActivities.first
        }

        switch shown {
        case .call?: return .green
        case .timer?: return .orange
        case .music?: return music.waveformColor
        case nil: return IslandEdgeColor.resting
        }
    }

    /// What the open island is drawn on right now. The playing song can have a look of its own.
    private func surfaceTheme(_ layout: IslandLayout) -> IslandTheme {
        let showsSong: Bool
        switch mode {
        case .expanded: showsSong = layout.tab == .music
        case .peek: showsSong = layout.peekContent == .music
        default: showsSong = false
        }
        return settings.songGlowOnMusic && showsSong && showsMusic ? .songGlow : settings.islandTheme
    }

    /// Whether the island is somewhere that gets glass.
    private func showsGlass(_ layout: IslandLayout) -> Bool {
        let isOpen = mode == .expanded || (mode == .peek && settings.glassOnPreview)
        // With Reduce transparency on, the blur turns flat gray, so the island stays black.
        let isAllowed = !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        return surfaceTheme(layout).isGlass && isOpen && isAllowed && !model.isTucked && !geo.isPill
    }

    private func glass(_ layout: IslandLayout, isShowing: Bool) -> IslandGlass? {
        let theme = surfaceTheme(layout)
        guard theme.isGlass, !geo.isPill else { return nil }
        return IslandGlass(theme: theme, clarity: settings.glassClarity,
                           solidHeight: geo.closedHeight + 6, tint: music.waveformColor,
                           isShowing: isShowing)
    }

    private var castsShadow: Bool {
        switch mode {
        case .expanded, .peek, .charging, .notification, .addonToast: return true
        case .closed: return (lyrics.showsStrip && showsMusic) || fileJobs.visible != nil
        default: return false
        }
    }

    /// Click and swipe handling for the compact states. The expanded panel handles its own input,
    /// apart from the strip along the top, which is the island's own to pull up.
    @ViewBuilder
    private func gestureLayer(size: CGSize) -> some View {
        if isMirror {
            // Pressing the resting island of another display brings the island here.
            IslandClickCatcher(onClick: { if model.activate(displayID) { model.handleClick() } })
        } else if mode != .expanded {
            ZStack {
                // The hover preview has its own buttons, and screenshot toasts their own drag gesture.
                if mode == .peek {
                    EmptyView()
                } else if case .screenshot = mode {
                    EmptyView()
                } else if case .notification(let notification) = mode {
                    // Press to open it, pull it up to dismiss it, and the buttons it has sit on top.
                    IslandClickCatcher(onClick: { model.handleClick() }, onDrag: { model.handleDrag($0) })
                    if notification.actions.contains(where: { !$0.isDismissal }) {
                        VStack {
                            Spacer()
                            NotificationActionRow(notification: notification) { model.performNotificationAction($0, on: notification) }
                        }
                        // The overlay is wider than the island, because of the edge glow inside it.
                        .frame(width: size.width, height: size.height)
                    }
                } else {
                    IslandClickCatcher(onClick: { model.handleClick() })
                }

                ScrollSwipeCatcher { model.handleScroll($0) }
            }
        } else if !model.isTucked {
            ScrollSwipeCatcher { model.handleScroll($0) }
                .frame(height: geo.closedHeight)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// A file tool's bar, under the closed island and the hover preview. It sits over the click
    /// handling, as it has buttons of its own.
    @ViewBuilder
    private func stripsLayer(_ layout: IslandLayout) -> some View {
        if (mode == .closed || mode == .peek) && !model.isTucked && layout.stripsHeight > 0 {
            JobStripView(jobs: fileJobs, onOpenShelf: { model.open(.shelf) })
                .frame(width: layout.size.width, height: layout.stripsHeight)
                .transition(.opacity)
        }
    }

    // MARK: - Opening and closing

    /// How big the island is and how round, which follows the pointer while it is being dragged.
    private func displayedShape(_ layout: IslandLayout, rest: IslandLayout, open: IslandLayout,
                                drag: IslandModel.Drag?) -> (CGSize, CGFloat) {
        var (size, radius) = (layout.size, layout.cornerRadius)
        if let drag {
            let from = drag.opening ? layout : open
            let to = drag.opening ? open : rest
            // Closing stops at the closed island's size however far it is pulled.
            let t = drag.opening ? max(drag.progress, 0) : min(max(drag.progress, 0), 1)
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
            size = CGSize(width: mix(from.size.width, to.size.width), height: mix(from.size.height, to.size.height))
            radius = mix(from.cornerRadius, to.cornerRadius)
        }
        // Pulled down or sideways while open, the island stretches a little.
        let stretch = model.stretch
        size.width += abs(stretch.width) * 1.6
        size.height += stretch.height
        return (size, radius)
    }

    /// How much the open island's content is stretched along with it.
    private func stretchScale(open: IslandLayout) -> CGSize {
        let stretch = model.stretch
        guard mode == .expanded, open.size.width > 0, open.size.height > 0 else { return CGSize(width: 1, height: 1) }
        return CGSize(width: 1 + abs(stretch.width) * 1.6 / open.size.width,
                      height: 1 + stretch.height / open.size.height)
    }

    private func glassFade(_ openness: CGFloat) -> Double {
        let t = min(max((openness - 0.3) / 0.5, 0), 1)
        return Double(t * t * (3 - 2 * t))
    }

    private func showsExpandedLayer(_ drag: IslandModel.Drag?) -> Bool {
        mode == .expanded || drag?.opening == true
    }

    /// What is drawn on the island. The open page and the closed island's content are both kept
    /// while it is dragged, and one blurs into the other as the dark panel grows or shrinks.
    @ViewBuilder
    private func layers(_ layout: IslandLayout, rest: IslandLayout, open: IslandLayout,
                        drag: IslandModel.Drag?, openness: CGFloat) -> some View {
        ZStack(alignment: .top) {
            if showsExpandedLayer(drag) {
                ExpandedIslandView(model: model, layout: open)
                    // Laid out at its full size whatever the island is, which only reveals it.
                    .frame(width: open.size.width, height: max(open.size.height - geo.closedHeight, 0), alignment: .top)
                    .offset(y: geo.closedHeight)
                    .modifier(OpenMorph(kind: .expanded, openness: openness))
                    .transition(.openMorph)
                    .zIndex(3)
            }
            if drag?.opening == false {
                // Closing by hand, with the closed island's content coming back under the page.
                compact(rest)
                    .frame(width: rest.size.width, height: rest.size.height, alignment: .top)
                    .modifier(OpenMorph(kind: .compact, openness: openness))
                    // Handed over at once to the same content once the island has closed, so that
                    // no second copy is left fading out beside it.
                    .transition(.identity)
            }
            if mode != .expanded {
                content(layout)
                    .frame(width: drag == nil ? nil : layout.size.width,
                           height: drag == nil ? nil : layout.size.height, alignment: .top)
                    .modifier(OpenMorph(kind: .compact, openness: openness))
            }
        }
        // Everything on the island is stretched with it, not just the shape around it.
        .scaleEffect(stretchScale(open: open), anchor: .top)
    }

    @ViewBuilder
    private func content(_ layout: IslandLayout) -> some View {
        switch mode {
        case .closed:
            compact(layout)
        case .pinch:
            if model.pinchShowsCompact { compact(layout) }
        case .expanded:
            EmptyView()
        case .peek:
            // It slides its own content in, so that what stays beside the notch holds still.
            PeekView(model: model, size: layout.peekContentSize, content: layout.peekContent)
                .frame(width: layout.size.width, height: layout.size.height, alignment: .top)
                .transition(.opacity)
        case .musicPreview:
            PreviewMusicView(
                artwork: music.artworkImage,
                appIcon: music.sourceIcon,
                combinedPreviewText: previewText,
                waveformColor: music.waveformColor,
                progress: trackProgress,
                isPlaying: music.isPlaying,
                size: layout.previewSize,
                skipIndicator: model.skipIndicator
            )
            .offset(y: 10)
            .transition(.opacity.combined(with: .offset(y: 6)))
        case .charging:
            ChargingPopView(batteryLevel: battery.batteryLevel, symbolName: batterySymbol, size: layout.size)
                .offset(y: 1)
                .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .opacity))
        case .hud(let kind):
            hud(kind, size: layout.size)
        case .networkClosed, .networkOpen:
            NetworkStatusView(
                event: network.currentEvent,
                size: layout.size,
                isExpanded: mode == .networkOpen
            )
            .offset(y: mode == .networkOpen ? 10 : 4)
            .transition(.opacity.combined(with: .offset(y: 6)))
        case .agent:
            if model.showsAgentContent {
                AgentActivityView(event: model.displayedAgentEvent, size: layout.previewSize)
                    .offset(y: 10)
                    .transition(.opacity.combined(with: .offset(y: -14)))
            }
        case .device(let device):
            DeviceToastView(
                device: device,
                size: CGSize(width: layout.size.width, height: layout.size.height - geo.closedHeight)
            )
            .offset(y: geo.closedHeight)
            .id(device.id)
            .transition(.opacity.combined(with: .offset(y: -8)))
        case .notification(let notification):
            NotificationToastView(
                notification: notification,
                mirror: model.environment.notifications,
                size: CGSize(width: layout.size.width, height: layout.size.height - geo.closedHeight)
            )
            .offset(y: geo.closedHeight)
            .id(notification.id)
            .transition(.opacity.combined(with: .offset(y: -8)))
        case .addonToast(let key):
            if let toast = model.environment.addons.contributions(to: AddonContribution.toast).first(where: { $0.key == key }) {
                model.environment.addons.view(for: toast)
                    .frame(width: layout.size.width, height: max(0, layout.size.height - geo.closedHeight))
                    .offset(y: geo.closedHeight)
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }
        case .timerDone:
            TimerDoneToastView(name: timer.lastFinishedName, size: layout.previewSize)
                .offset(y: 10)
                .transition(.opacity.combined(with: .offset(y: 6)))
        case .screenshot(let item):
            ScreenshotToastView(
                item: item,
                manager: model.environment.screenshots,
                size: layout.previewSize,
                onOpen: { model.open(.screenshots) }
            )
            .offset(y: 10)
            .transition(.opacity.combined(with: .offset(y: 6)))
        }
    }

    /// What a pill shows while nothing is going on, beyond being a dot or a small pill.
    @ViewBuilder
    private func restingContent(_ pill: PillStyle) -> some View {
        switch pill.idle {
        case .clock:
            TimelineView(.everyMinute) { context in
                Text(context.date.formatted(.dateTime.hour().minute()))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .transition(.opacity)
        case .widget:
            if let item = IdleItem(rawValue: geo.prefs.idleWidget) {
                IdleItemView(item: item, model: model).transition(.opacity)
            }
        default:
            EmptyView()
        }
    }

    private func restsAsPill(_ layout: IslandLayout, _ idle: IdleArrangement) -> Bool {
        layout.pill != nil && !model.isTucked && !(idle.hasItems || !idle.activities.isEmpty || idle.showsKeepAwake)
    }

    @ViewBuilder
    private func compact(_ layout: IslandLayout) -> some View {
        let size = CGSize(width: layout.compactWidth, height: layout.closedHeight)
        let hoverOffset: CGFloat = isHovered ? 3 : 0
        let idle = layout.idle

        // One view covers every combination, so when something starts or stops, whatever
        // stays on the island is not drawn a second time on top of itself.
        VStack(spacing: 0) {
            Group {
                if idle.hasItems || !idle.activities.isEmpty || idle.showsKeepAwake {
                    IdleItemsView(model: model, arrangement: idle, size: size,
                                  hoverOffsetY: hoverOffset, trackProgress: trackProgress,
                                  edgeInset: layout.pill.map { CGFloat($0.padding) })
                } else if let pill = layout.pill, !model.isTucked {
                    restingContent(pill)
                }
            }
            // A resting pill is shorter than the closed height. Its content is centred in the pill
            // that is drawn, not in the room the pill could take.
            .frame(height: restsAsPill(layout, idle) ? min(layout.closedSize.height, layout.closedHeight) : layout.closedHeight)

            if layout.hasLyricsStrip {
                NotchLyricsLines(content: lyrics.content, music: music)
                    .padding(.horizontal, 18)
                    .frame(width: layout.compactWidth, height: IslandLayout.lyricsStripHeight, alignment: .top)
                    .offset(y: hoverOffset)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    @ViewBuilder
    private func hud(_ kind: StatusHUDKind, size: CGSize) -> some View {
        switch kind {
        case .volume:
            VolumeStatusView(
                volume: music.outputVolume,
                isMuted: music.isOutputMuted,
                lineWidth: 36,
                showsLine: !settings.showStatusPercent,
                showsPercent: settings.showStatusPercent,
                size: size
            )
            .transition(.identity)
        case .brightness:
            BrightnessStatusView(
                brightness: brightness.brightnessLevel,
                lineWidth: 36,
                showsLine: !settings.showStatusPercent,
                showsPercent: settings.showStatusPercent,
                size: size
            )
            .transition(.identity)
        case .focus(let isActive):
            FocusStatusView(isActive: isActive, hidesLabel: false, size: size)
                .transition(.opacity.animation(.easeInOut(duration: 0.18)))
        }
    }

    private var trackProgress: CGFloat? {
        guard music.durationMs > 0 else { return nil }
        return CGFloat(min(max(music.playbackPosition / music.durationMs, 0), 1))
    }

    private var previewText: String {
        let parts = [music.trackTitle, music.artistName].filter { !$0.isEmpty }
        return parts.isEmpty ? "Now Playing" : parts.joined(separator: " — ")
    }

    private var batterySymbol: String {
        BatterySymbol.name(for: battery.batteryLevel)
    }
}

enum BatterySymbol {
    static func name(for level: Int) -> String {
        switch level {
        case ..<10: return "battery.0"
        case ..<40: return "battery.25"
        case ..<70: return "battery.50"
        case ..<90: return "battery.75"
        default: return "battery.100"
        }
    }
}


/// The look the island has between closed and open: the page goes soft and a dark core grows out
/// of its middle, so that halfway the island is heavily blurred and very dark, as on iOS.
private struct OpenMorph: ViewModifier, Animatable {
    enum Kind { case expanded, compact, dark }

    let kind: Kind
    var openness: CGFloat

    var animatableData: CGFloat {
        get { openness }
        set { openness = newValue }
    }

    func body(content: Content) -> some View {
        let m = min(max(openness, 0), 1)
        switch kind {
        case .expanded:
            // Soft from early on, and still there while it is dark. It only goes at the very end.
            let sharp = Self.ease((m - 0.2) / 0.8)
            content.blur(radius: (1 - sharp) * 30).opacity(Double(Self.ease(m / 0.3)))
        case .compact:
            let shown = Self.ease(1 - m / 0.35)
            content.blur(radius: (1 - shown) * 16).opacity(Double(shown))
        case .dark:
            let d = sin(.pi * m)
            content.overlay {
                if d > 0.001 {
                    GeometryReader { proxy in
                        let w = max(proxy.size.width, 1), h = max(proxy.size.height, 1)
                        Rectangle()
                            .fill(RadialGradient(
                                stops: [
                                    .init(color: .black.opacity(min(1, d * 1.6)), location: 0),
                                    .init(color: .black.opacity(min(1, d * 1.25)), location: 0.4),
                                    .init(color: .black.opacity(pow(d, 1.3) * 0.95), location: 1)
                                ],
                                center: .center, startRadius: 0, endRadius: w / 2
                            ))
                            .frame(width: w, height: w)
                            // Stretched to the island's shape, so the core is an oval.
                            .scaleEffect(x: 1, y: h / w)
                            .frame(width: w, height: h)
                    }
                    .allowsHitTesting(false)
                }
            }
        }
    }

    private static func ease(_ x: CGFloat) -> CGFloat {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// The page blurs in as the island opens and out as it closes.
private struct MorphFade: ViewModifier {
    let blur: CGFloat
    let opacity: Double
    let scale: CGFloat

    func body(content: Content) -> some View {
        content
            .blur(radius: blur)
            .opacity(opacity)
            .scaleEffect(scale, anchor: .top)
    }
}

private extension AnyTransition {
    static var openMorph: AnyTransition {
        .modifier(active: MorphFade(blur: 34, opacity: 0, scale: 1),
                  identity: MorphFade(blur: 0, opacity: 1, scale: 1))
    }
}
