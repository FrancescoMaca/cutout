import SwiftUI
import AppKit
import Combine

/// The island state machine. Every system event and user gesture goes through here.
/// One `sequence` task owns timed presentations, so a new one always cancels the old one cleanly.
@MainActor
final class IslandModel: ObservableObject {
    @Published private(set) var mode: IslandMode = .closed
    @Published var selectedTab: IslandTab = .home
    @Published private(set) var isHovered = false
    @Published private(set) var pinchShowsCompact = true
    @Published private(set) var showsAgentContent = false
    @Published private(set) var displayedAgentEvent: AgentEvent?
    @Published var showsMusicVolume = false
    @Published var skipIndicator: String?
    @Published var playPauseBounce = false
    /// What one display's island is built from.
    struct DisplayGeometry: Equatable {
        var closedHeight: CGFloat
        var idleWidth: CGFloat
        var hasHardwareNotch: Bool
        var notchOverhang: CGFloat
        /// A small floating island rather than a notch.
        var isPill: Bool
        /// What was chosen for this display.
        var prefs = DisplayPrefs()
    }

    /// Every display that has an island, which the island shown on one of them is sized from.
    @Published private(set) var displays: [CGDirectDisplayID: DisplayGeometry] = [:]
    /// The display the island is on. The others show a resting pill or notch, until the pointer
    /// goes to one of them while this one is closed.
    @Published private(set) var activeDisplay: CGDirectDisplayID = 0
    private var primaryDisplay: CGDirectDisplayID = 0
    @Published private(set) var isPill = false
    /// What was chosen for the display the island is on.
    private(set) var activePrefs = DisplayPrefs()
    /// The display the pointer is on, which live activities follow in that mode.
    private var pointerDisplay: CGDirectDisplayID?
    private var pointerMonitors: [Any] = []
    private var returnHomeTask: Task<Void, Never>?
    @Published var closedHeight: CGFloat = IslandHeightResolver.fallbackHeight
    @Published var idleWidth: CGFloat = 190
    /// How wide the island is at rest, with whatever it shows beside the notch.
    var restingWidth: CGFloat = 0
    @Published var hasHardwareNotch = false
    /// How far the resting island reaches past the real notch, below it and to each side.
    /// `closedHeight` and `idleWidth` include it.
    @Published var notchOverhang: CGFloat = 0
    /// True while the screen is locked or a video fills it. The island is empty and hidden
    /// inside the notch.
    @Published private(set) var isTucked = false
    /// Why it's tucked. It comes back once none of these are left.
    private var tuckReasons: Set<TuckReason> = []

    nonisolated enum TuckReason: Sendable {
        case screenLock
        case fullScreenVideo
        case menuBar
        case test
    }
    /// How size changes are animated.
    /// Nil while a drag is in progress, so the island follows the pointer exactly.
    private(set) var resizeAnimation: Animation? = IslandModel.spring

    /// Set while a text field is in use, so the island does not close under the cursor.
    var holdOpen = false
    /// The size an add-on's page asked for in place of the one it was named with, such as Passwords opened out.
    @Published private(set) var addonPageSize: CGSize?
    /// The pin button in the expanded header.
    @Published var isPinned = false
    /// The page that was pinned open when the island had to hide.
    private var pinnedTabWhileHidden: IslandTab?
    private var chargingAskedAt: Date?
    /// True while the camera mirror fills the Home page.
    @Published private(set) var showsMirror = false
    /// True while lyrics fill the Music page.
    @Published private(set) var showsLyrics = false
    /// True once the timers have swapped places with the music in the hover preview.
    @Published private(set) var peekChoice: PeekContent?
    /// True while files are being dragged over the island.
    @Published private(set) var isDropTargeted = false
    /// Files are being dragged towards the notch, from any app.
    @Published private(set) var isFileDragActive = false

    /// A drag that is opening or closing the island and hasn't been let go yet. `progress` is 0 where
    /// it started and 1 where it would end up, a little past either end while it is pulled too far.
    struct Drag: Equatable {
        var opening: Bool
        var progress: CGFloat
    }
    @Published private(set) var drag: Drag?
    /// How far the open island is being pulled out of shape by a drag that doesn't close it.
    @Published private(set) var stretch: CGSize = .zero
    private var rawSideways: CGFloat = 0
    /// Which way a sideways pull first went, so that going back the other way doesn't stretch the far side.
    private var sidewaysSign: CGFloat = 0
    private var mouseMonitor: Any?
    private var pressStart: CGPoint?
    private var closeAfterDrag: Task<Void, Never>?
    private var pressMoved = false
    private var pressSamples: [(time: TimeInterval, distance: CGFloat)] = []
    private var rawDown: CGFloat = 0
    private static let stretchLimit: CGFloat = 26
    private static func band(_ distance: CGFloat) -> CGFloat {
        stretchLimit * tanh(distance / 80)
    }
    private enum DragSource { case pointer, trackpad }
    private var dragSource: DragSource?
    /// How far the pointer or fingers travel for the island to go all the way.
    private static let dragTravel: CGFloat = 120
    private var dragPassedThreshold = false
    private enum ScrollAxis { case horizontal, vertical, ignored }
    private var scrollAxis: ScrollAxis?
    private var scrollTotal = CGSize.zero
    private var scrollSamples: [(time: Date, distance: CGFloat)] = []
    private var scrollWatchdog: Task<Void, Never>?

    nonisolated static let spring = Animation.interactiveSpring(duration: 0.5, extraBounce: 0.01, blendDuration: 0.125)
    /// For shrinking. Fully damped, so it eases into the final size in one motion and never dips
    /// below it, which would show the edges of the real notch.
    nonisolated static let closingSpring = Animation.spring(response: 0.46, dampingFraction: 1)
    nonisolated static let hoverSpring = Animation.interactiveSpring(duration: 0.28, extraBounce: 0.02)

    let environment: AppEnvironment
    private var settings: SettingsManager { environment.settings }
    private var music: MusicManager { environment.music }

    private var sequence: Task<Void, Never>?
    private var closeTask: Task<Void, Never>?
    private var hoverOpenTask: Task<Void, Never>?
    private var isPointerInside = false
    private var isMenuOpen = false
    private var pendingToast: IslandMode?
    private var pendingNetworkEvent = false
    private var lastPreviewKey = ""
    private var lastPauseDate: Date?
    private var scrollGestureLocked = false
    private var lastTrackSwipe = Date.distantPast
    private var lastResize = Date.distantPast
    private var pinnedForReading = false
    private var cancellables = Set<AnyCancellable>()
    private let launchDate = Date()

    init(environment: AppEnvironment) {
        self.environment = environment
        environment.island = self
        bind()
        watchMouseDrags()
        watchMenuBar()
    }

    // MARK: - Event wiring

    private func bind() {
        // @Published fires before the value is stored, so hop to the next main-queue turn before reading.
        music.$trackTitle.map { _ in () }
            .merge(with: music.$artistName.map { _ in () }, music.$isPlaying.map { _ in () })
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.handleMusicChange() }
            .store(in: &cancellables)

        music.$outputVolumeEventID.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] id in
                guard let self, id > 0, self.settings.showSoundStatus else { return }
                self.presentHUD(.volume)
            }
            .store(in: &cancellables)

        environment.brightness.$brightnessEventID.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.settings.showBrightnessStatus else { return }
                self.presentHUD(.brightness)
            }
            .store(in: &cancellables)

        environment.focus.$focusEventID.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.settings.showFocusAnimations else { return }
                self.presentHUD(.focus(isActive: self.environment.focus.focusEventIsActive))
            }
            .store(in: &cancellables)

        environment.network.$eventID.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.settings.showNetworkStatus else { return }
                self.presentNetwork()
            }
            .store(in: &cancellables)

        environment.agents.$eventID.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.handleAgentChange() }
            .store(in: &cancellables)

        environment.battery.$isCharging
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isCharging in
                guard let self, isCharging, self.settings.showBattery,
                      Date().timeIntervalSince(self.launchDate) > 2 else { return }
                self.presentCharging()
            }
            .store(in: &cancellables)

        environment.bluetooth.connected
            .sink { [weak self] device in self?.presentToast(.device(device)) }
            .store(in: &cancellables)

        environment.timer.finished
            .sink { [weak self] in
                guard let self else { return }
                // The timer page already shows that it ended.
                if self.mode == .expanded && self.selectedTab == .timer { return }
                self.presentToast(.timerDone)
            }
            .store(in: &cancellables)

        environment.notifications.received
            .sink { [weak self] notification in self?.presentToast(.notification(notification)) }
            .store(in: &cancellables)

        environment.screenshots.captured
            .sink { [weak self] item in self?.presentToast(.screenshot(item)) }
            .store(in: &cancellables)

        // A pop-up menu from the island, such as the sound output, is a window of its own. The
        // pointer is on it and not on the island, which must not close under it.
        NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)
            .sink { [weak self] _ in self?.isMenuOpen = true }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)
            .sink { [weak self] _ in self?.menuClosed() }
            .store(in: &cancellables)

        environment.testing.islandRequests
            .sink { [weak self] request in self?.perform(request) }
            .store(in: &cancellables)
    }

    // MARK: - Testing

    /// Popups asked for on the Testing page. They show even with their setting switched off.
    private func perform(_ request: TestingCenter.IslandRequest) {
        switch request {
        case .charging:
            presentCharging()
        case .hud(let kind):
            presentHUD(kind)
        case .network:
            presentNetwork()
        case .hide(let seconds):
            tuck(for: .test)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                self?.reveal(from: .test)
            }
        case .open:
            open(.home)
        }
    }

    // MARK: - Priorities

    /// An agent alert, or a panel the user is actively using, is never interrupted.
    private var isBusy: Bool {
        switch mode {
        case .agent: return true
        case .expanded: return isPointerInside || holdOpen || isPinned || isDropTargeted || isFileDragActive || isMenuOpen
        default: return false
        }
    }

    private func transition(to next: IslandMode, _ animation: Animation = IslandModel.spring) {
        if next != .expanded {
            showsMusicVolume = false
            holdOpen = false
            resetAddonPageSize()
            isPinned = false
            pinnedForReading = false
            isDropTargeted = false
            isFileDragActive = false
            showsMirror = false
            showsLyrics = false
            environment.camera.stop()
        }
        // Anything that changes the island by itself ends a drag that was following the pointer.
        if drag != nil { drag = nil; dragSource = nil }
        // The preview always opens with the soundboard put away.
        if next != .peek { environment.discord.setShowsSoundboard(false) }
        // While locked, macOS shows its own banners.
        environment.notifications.setIslandCanShow(!isTucked && next != .expanded && next != .agent)
        resizeAnimation = next == .closed || next == .pinch ? Self.closingSpring : Self.spring
        withAnimation(animation) { mode = next }
    }

    private func run(_ body: @escaping @MainActor () async throws -> Void) {
        sequence?.cancel()
        closeTask?.cancel()
        sequence = Task { try? await body() }
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
        try Task.checkCancellation()
    }

    /// Called whenever the island settles back to closed.
    private func deliverPending() {
        guard !isTucked, mode == .closed else { return }

        if environment.agents.currentEvent != nil {
            presentAgent()
        } else if let toast = pendingToast {
            pendingToast = nil
            presentToast(toast)
        } else if let asked = chargingAskedAt, Date().timeIntervalSince(asked) < 8 {
            presentCharging()
        } else if pendingNetworkEvent {
            presentNetwork()
        }
    }

    /// Tells the island which displays it lives on. It keeps to the one it was on, if that is still there.
    func setDisplays(_ geometries: [CGDirectDisplayID: DisplayGeometry], primary: CGDirectDisplayID) {
        displays = geometries
        primaryDisplay = primary
        if pointerMonitors.isEmpty { watchPointerDisplay() }
        if geometries[activeDisplay] == nil { activeDisplay = primary }
        applyGeometry()
    }

    private func applyGeometry() {
        guard let geometry = displays[activeDisplay] else { return }
        closedHeight = geometry.closedHeight
        idleWidth = geometry.idleWidth
        hasHardwareNotch = geometry.hasHardwareNotch
        notchOverhang = geometry.notchOverhang
        isPill = geometry.isPill
        activePrefs = geometry.prefs
    }

    /// The display live activities rest on when they aren't following the pointer.
    private var homeDisplay: CGDirectDisplayID {
        environment.displays.displays.first { $0.isMain }?.id ?? primaryDisplay
    }

    /// Whether a display shows what is going on while it is closed.
    func showsActivities(on display: CGDirectDisplayID) -> Bool {
        switch settings.activityRouting {
        case .follow: return display == activeDisplay
        case .primary: return display == homeDisplay
        case .all: return true
        case .perDisplay: return displays[display]?.prefs.showsActivities ?? true
        }
    }

    /// Watches which display the pointer is on, so that activities can follow it.
    private func watchPointerDisplay() {
        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMovedToDisplay() }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: handler) {
            pointerMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { event in
            handler(event)
            return event
        }) {
            pointerMonitors.append(local)
        }
        settings.$activityRouting.dropFirst()
            .sink { [weak self] _ in self?.reconcileActiveDisplay() }
            .store(in: &cancellables)
    }

    private func pointerMovedToDisplay() {
        guard displays.count > 1 else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
              let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
              id != pointerDisplay else { return }
        pointerDisplay = id
        reconcileActiveDisplay()
    }

    /// Puts the island where the routing wants it, as soon as it is closed and not in use.
    private func reconcileActiveDisplay() {
        returnHomeTask?.cancel()
        guard displays.count > 1 else { return }
        let wanted = settings.activityRouting == .follow ? (pointerDisplay ?? homeDisplay) : homeDisplay
        guard wanted != activeDisplay else { return }
        // A moment's grace, so that a pointer passing over another display doesn't send it away.
        returnHomeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, !self.isPointerInside else { return }
            let wanted = self.settings.activityRouting == .follow ? (self.pointerDisplay ?? self.homeDisplay) : self.homeDisplay
            self.activate(wanted)
        }
    }

    /// Moves the island to another display, where the pointer has gone. Only while it is closed
    /// and not held: an open island stays where it is until it has closed.
    @discardableResult
    func activate(_ display: CGDirectDisplayID) -> Bool {
        if display == activeDisplay { return true }
        guard displays[display] != nil, mode == .closed, !isTucked, !isPinned, !holdOpen,
              !isFileDragActive, NSEvent.pressedMouseButtons == 0 else { return false }
        hoverOpenTask?.cancel()
        isPointerInside = false
        isHovered = false
        activeDisplay = display
        applyGeometry()
        return true
    }

    /// The pointer has reached the resting island or pill of a display that isn't the active one.
    func pointerReached(_ display: CGDirectDisplayID) {
        guard activate(display) else { return }
        handleHover(true)
    }

    private func settle(_ animation: Animation = IslandModel.closingSpring) {
        closedAt = Date()
        transition(to: .closed, animation)
        reconcileActiveDisplay()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            self?.deliverPending()
        }
    }

    // MARK: - Hiding

    func tuck(for reason: TuckReason) {
        // Hiding for a video or the lock screen isn't closing it. A pinned island comes back.
        if mode == .expanded && isPinned { pinnedTabWhileHidden = selectedTab }
        tuckReasons.insert(reason)
        sequence?.cancel()
        closeTask?.cancel()
        hoverOpenTask?.cancel()
        isPointerInside = false
        isHovered = false
        showsAgentContent = false
        skipIndicator = nil
        pinchShowsCompact = true
        withAnimation(Self.closingSpring) { isTucked = true }
        transition(to: .closed, Self.closingSpring)
    }

    func reveal(from reason: TuckReason) {
        guard tuckReasons.remove(reason) != nil, tuckReasons.isEmpty, isTucked else { return }
        resizeAnimation = Self.spring
        withAnimation(Self.spring) { isTucked = false }
        environment.notifications.setIslandCanShow(true)

        if let tab = pinnedTabWhileHidden {
            open(tab)
            isPinned = true
            return
        }

        // Anything that arrived in the meantime waits until the island is out.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            self?.deliverPending()
        }
    }

    // MARK: - Presentations

    private func presentHUD(_ kind: StatusHUDKind) {
        guard !isTucked, !isBusy else { return }

        let hold: Double
        if case .focus = kind { hold = settings.focusAnimationDuration } else { hold = 1.6 }

        let previous = mode
        run { [weak self] in
            guard let self else { return }

            switch previous {
            case .hud:
                // Already open: swap the content and restart the hold timer.
                self.mode = .hud(kind)
            case .pinch:
                self.transition(to: .hud(kind), .smooth(duration: 0.42, extraBounce: 0))
            default:
                self.pinchShowsCompact = previous == .closed
                self.transition(to: .pinch, .smooth(duration: 0.34, extraBounce: 0))
                try await self.pause(0.34)
                self.pinchShowsCompact = false
                self.transition(to: .hud(kind), .smooth(duration: 0.42, extraBounce: 0))
            }

            try await self.pause(hold)
            self.pinchShowsCompact = false
            self.transition(to: .pinch, .smooth(duration: 0.34, extraBounce: 0))
            try await self.pause(0.34)
            self.pinchShowsCompact = true
            self.settle(.smooth(duration: 0.64, extraBounce: 0))
        }
    }

    private func presentNetwork() {
        guard !isTucked, mode == .closed || mode == .musicPreview else {
            pendingNetworkEvent = true
            return
        }
        pendingNetworkEvent = false

        run { [weak self] in
            guard let self else { return }
            self.transition(to: .networkClosed, .smooth(duration: 0.42, extraBounce: 0))
            try await self.pause(0.42)
            self.transition(to: .networkOpen)
            try await self.pause(2.4)
            self.transition(to: .networkClosed)
            try await self.pause(0.5)
            self.settle(.smooth(duration: 0.42, extraBounce: 0))
        }
    }

    private func presentCharging() {
        guard !isTucked, mode == .closed || mode == .musicPreview else {
            // Behind another popup, it follows that one.
            if mode != .expanded && mode != .peek { chargingAskedAt = Date() }
            return
        }
        chargingAskedAt = nil

        run { [weak self] in
            guard let self else { return }
            self.transition(to: .charging, .spring(response: 0.38, dampingFraction: 0.84))
            try await self.pause(2.2)
            self.settle()
        }
    }

    func presentToast(_ toast: IslandMode) {
        let canShowNow = mode == .closed || mode == .musicPreview || mode == .charging || mode.isToast
        // Don't swap a popup out from under the pointer.
        guard !isTucked, canShowNow, !(mode.isToast && isPointerInside) else {
            // A finished timer is never dropped, and nothing else may take its place in the queue.
            if toast == .timerDone || (!isBusy && pendingToast != .timerDone) { pendingToast = toast }
            return
        }

        run { [weak self] in
            guard let self else { return }
            // If nobody answered, macOS shows it again.
            defer { if case .notification(let notification) = toast { self.environment.notifications.release(notification) } }
            self.transition(to: toast)
            switch toast {
            case .screenshot: try await self.pause(4)
            case .notification(let notification):
                // One that waits for an answer stays up longer.
                try await self.pause(notification.needsAnswer ? 12 : 5)
            case .addonToast: try await self.pause(6)
            default: try await self.pause(2.8)
            }
            // Keep it up while the pointer is on it, e.g. while dragging the screenshot away.
            // A pointer that is only resting on it doesn't keep it forever, but a drag or a press does.
            var waited = 0.0
            while NSEvent.pressedMouseButtons != 0 || (self.isPointerInside && waited < 3) {
                try await self.pause(0.3)
                waited += 0.3
            }
            self.settle()
        }
    }

    private func handleAgentChange() {
        if environment.agents.currentEvent != nil {
            // If the user is in the panel, the alert is delivered as soon as it closes.
            if mode == .expanded && isBusy { return }
            presentAgent()
        } else if mode == .agent {
            run { [weak self] in
                guard let self else { return }
                try await self.pause(0.6)
                withAnimation(.easeOut(duration: 0.16)) { self.showsAgentContent = false }
                try await self.pause(0.12)
                self.displayedAgentEvent = nil
                self.settle()
            }
        }
    }

    private func presentAgent() {
        guard !isTucked, let event = environment.agents.currentEvent else { return }

        run { [weak self] in
            guard let self else { return }
            self.showsAgentContent = false
            self.displayedAgentEvent = event
            self.transition(to: .agent)
            try await self.pause(0.09)
            withAnimation(.smooth(duration: 0.3, extraBounce: 0)) { self.showsAgentContent = true }
        }
    }

    // MARK: - Music

    private func handleMusicChange() {
        guard settings.showMusic, music.hasNowPlayingContent else {
            if mode == .musicPreview { settle() }
            return
        }

        guard music.isPlaying else {
            lastPauseDate = lastPauseDate ?? Date()
            if mode == .musicPreview { settle() }
            return
        }

        let resumedAfterLongPause = lastPauseDate.map { Date().timeIntervalSince($0) >= 15 } ?? false
        lastPauseDate = nil

        let key = "\(music.trackTitle)|\(music.artistName)"
        guard key != lastPreviewKey || resumedAfterLongPause else { return }
        lastPreviewKey = key

        // The popup would cover a call, or a timer shown beside the music, and squeeze the island
        // narrow and back. The closed island already shows the new artwork.
        let sharesWithTimer = settings.maxLiveActivities > 1 && environment.timer.showsInIsland
        // With lyrics under the notch, the new song's words take that place.
        guard environment.calls.call == nil, !sharesWithTimer, !environment.notchLyrics.isActive else { return }

        guard !isTucked, mode == .closed || mode == .musicPreview else { return }

        let duration = settings.musicPreviewDuration
        run { [weak self] in
            guard let self else { return }
            self.transition(to: .musicPreview)
            try await self.pause(duration)
            while self.isPointerInside {
                try await self.pause(0.3)
            }
            self.settle()
        }
    }

    func togglePlay() {
        guard music.isControllable else { return }
        playPauseBounce = true
        music.togglePlay()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            self?.playPauseBounce = false
        }
    }

    private func flashSkipIndicator(_ symbol: String) {
        withAnimation(.easeInOut(duration: 0.16)) { skipIndicator = symbol }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(320))
            withAnimation(.easeOut(duration: 0.18)) { self?.skipIndicator = nil }
        }
    }

    // MARK: - User interaction

    func open(_ tab: IslandTab? = nil) {
        // Opened by hand while hidden, the old pin no longer applies.
        pinnedTabWhileHidden = nil
        // Asking for the island outranks hiding it for a video.
        isHoldingForMenuBar = false
        if tuckReasons.contains(.menuBar) { reveal(from: .menuBar) }
        if tuckReasons == [.fullScreenVideo] { reveal(from: .fullScreenVideo) }
        guard !isTucked else { return }
        sequence?.cancel()
        closeTask?.cancel()
        if let tab { selectedTab = tab }
        lastResize = Date()
        performHaptic()
        transition(to: .expanded)
        if !isPointerInside { scheduleClose(after: 2.0) }
    }

    /// An add-on's page asks for another size, or gives the one it asked for back.
    func setAddonPageSize(_ size: CGSize?) {
        guard size != addonPageSize else { return }
        lastResize = Date()
        withAnimation(Self.spring) { addonPageSize = size }
    }

    /// The island closed or moved to another page, so what a page asked for is void.
    private func resetAddonPageSize() {
        guard addonPageSize != nil else { return }
        addonPageSize = nil
        environment.addons.islandPageDidReset()
    }

    func close() {
        sequence?.cancel()
        closeTask?.cancel()
        settle()
    }

    func select(_ tab: IslandTab) {
        guard tab != selectedTab else { return }
        holdOpen = false
        resetAddonPageSize()
        showsMusicVolume = false
        if showsMirror { setMirror(false) }
        showsLyrics = false
        lastResize = Date()
        performHaptic()
        withAnimation(Self.spring) { selectedTab = tab }
    }

    /// When the island last began to close.
    private var closedAt = Date.distantPast

    /// While the island is still shrinking its hover area is still large, so a pointer passing
    /// through the old area (over browser tabs, say) must not open it again. Only the notch counts.
    private var isClosingAwayFromNotch: Bool {
        guard Date().timeIntervalSince(closedAt) < 0.7 else { return false }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return false }
        let halfWidth = idleWidth / 2 + 12
        let overNotch = abs(mouse.x - screen.frame.midX) <= halfWidth && mouse.y >= screen.frame.maxY - closedHeight - (isPill ? CGFloat(activePrefs.topOffset) : 0) - 6
        return !overNotch
    }

    // MARK: Menu bar

    /// How far from the middle of the screen the island can reach when it is open. The icons and
    /// menus along the menu bar inside this are the ones it could be covering.
    private static let menuBarZoneHalfWidth: CGFloat = 390

    private var menuBarMonitors: [Any] = []
    private var isHoldingForMenuBar = false
    private var wasInMenuBarStrip = false
    private var risingIntoIsland = false

    /// Watches the pointer while the setting is on. The island is told nothing about a pointer
    /// that isn't over it, so this looks at where it is directly.
    private func watchMenuBar() {
        settings.$menuBarYield
            .removeDuplicates()
            .sink { [weak self] choice in
                guard let self else { return }
                self.menuBarMonitors.forEach { NSEvent.removeMonitor($0) }
                self.menuBarMonitors = []
                if choice == .off {
                    self.endMenuBarHold()
                    return
                }
                let handler: (NSEvent) -> Void = { [weak self] _ in
                    MainActor.assumeIsolated { self?.pointerMoved() }
                }
                if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: handler) {
                    self.menuBarMonitors.append(global)
                }
                if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { event in
                    handler(event)
                    return event
                }) {
                    self.menuBarMonitors.append(local)
                }
            }
            .store(in: &cancellables)
    }

    /// Where the pointer is in the menu bar, as a distance from the middle of its screen, and
    /// whether it is in the strip with `margin` added below it. Nil off any screen.
    private func menuBarPointer(margin: CGFloat) -> (distance: CGFloat, inStrip: Bool)? {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return nil }
        let menuBar = max(closedHeight, screen.frame.maxY - screen.visibleFrame.maxY)
        return (abs(mouse.x - screen.frame.midX), mouse.y >= screen.frame.maxY - menuBar - margin)
    }

    private func pointerMoved() {
        guard settings.menuBarYield != .off, !isPill else { return }
        guard let here = menuBarPointer(margin: isHoldingForMenuBar ? 14 : 0) else {
            endMenuBarHold()
            return
        }
        let inZone = here.inStrip && here.distance <= Self.menuBarZoneHalfWidth
        // Rising into the menu bar from below, anywhere the island could reach, is a visit to the
        // island and its wings, not a pointer on its way along the bar. That only ends when the
        // pointer leaves the bar again.
        if let plain = menuBarPointer(margin: 0), plain.inStrip {
            if !wasInMenuBarStrip { risingIntoIsland = plain.distance <= Self.menuBarZoneHalfWidth }
            wasInMenuBarStrip = true
        } else {
            wasInMenuBarStrip = false
            risingIntoIsland = false
        }
        if isHoldingForMenuBar {
            // The island stays out of the way until the pointer is done with the whole stretch
            // it could have covered, including the part over the notch itself.
            if !inZone { endMenuBarHold() }
        } else if inZone, !risingIntoIsland, here.distance > max(idleWidth, restingWidth) / 2 + 8 {
            // Only the menu bar beside the island counts: coming up onto the island's own wings from below is a visit to it.
            beginMenuBarHold()
        }
    }

    /// The pointer has come onto the menu bar beside the notch, toward icons the island could be
    /// covering. It collapses or hides, and stays that way while the pointer is anywhere along
    /// the stretch the open island would fill.
    private func beginMenuBarHold() {
        guard !isPinned, !holdOpen, !isFileDragActive, !isDropTargeted,
              NSEvent.pressedMouseButtons == 0 else { return }
        isHoldingForMenuBar = true
        hoverOpenTask?.cancel()

        switch mode {
        case .expanded, .peek:
            if settings.menuBarYield == .hide { tuck(for: .menuBar) } else { close() }
        case .closed, .musicPreview, .charging:
            if settings.menuBarYield == .hide { tuck(for: .menuBar) }
        default:
            break
        }
    }

    private func endMenuBarHold() {
        guard isHoldingForMenuBar else { return }
        isHoldingForMenuBar = false
        if tuckReasons.contains(.menuBar) { reveal(from: .menuBar) }
    }

    func handleHover(_ hovering: Bool) {
        guard !isTucked, isPointerInside != hovering else { return }
        isPointerInside = hovering
        withAnimation(Self.hoverSpring) { isHovered = hovering }
        hoverOpenTask?.cancel()

        if hovering {
            closeTask?.cancel()
            // Crossing the notch on the way along the menu bar is not a visit to it.
            if isHoldingForMenuBar { return }
            guard mode == .closed || mode == .musicPreview || mode == .charging else { return }
            guard !isClosingAwayFromNotch else { return }

            // A short rest, so sweeping past on the way to the menu bar does nothing.
            let opensFully = isPill ? activePrefs.expandOnHover : settings.openOnHover
            // Resting on a display without hover preview, or one that only opens on a click, does nothing.
            if !opensFully && isPill && !activePrefs.hoverPreview { return }
            let delay = activePrefs.hoverDelay * (opensFully ? 1 : 0.5)
            hoverOpenTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
                guard !Task.isCancelled, let self, self.isPointerInside, NSEvent.pressedMouseButtons == 0,
                      self.mode == .closed || self.mode == .musicPreview || self.mode == .charging,
                      !self.isClosingAwayFromNotch else { return }
                if opensFully { self.open() } else { self.peek() }
            }
        } else if mode == .expanded {
            // Just after a resize the pointer can be left outside without having moved away.
            scheduleClose(after: Date().timeIntervalSince(lastResize) < 0.8 ? 1.2 : max(activePrefs.collapseDelay, 0.05))
        } else if mode == .peek {
            schedulePeekEnd()
        }
    }

    // MARK: Hover preview

    private func peek() {
        sequence?.cancel()
        closeTask?.cancel()
        performHaptic()
        peekChoice = nil
        transition(to: .peek)
    }

    /// Puts one thing in the middle of the hover preview, and the rest beside the notch.
    func showInPeek(_ content: PeekContent) {
        lastResize = Date()
        performHaptic()
        resizeAnimation = Self.spring
        withAnimation(Self.spring) { peekChoice = content }
    }

    private func schedulePeekEnd() {
        closeTask?.cancel()
        // Just after a resize the pointer can be left outside without having moved away.
        let wait = Date().timeIntervalSince(lastResize) < 0.8 ? 1200 : 220
        closeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled, let self, self.mode == .peek, !self.isPointerInside, !self.isMenuOpen else { return }

            // Stay while the progress bar is being dragged.
            if NSEvent.pressedMouseButtons != 0 {
                self.schedulePeekEnd()
            } else {
                self.settle()
            }
        }
    }

    /// What the hover preview should be about: whatever was picked beside the notch, otherwise
    /// the music, a call or the timers, in that order. Paused music comes after a call.
    var peekContent: PeekContent {
        var running: [PeekContent] = []
        let hasMusic = settings.showMusic && music.hasNowPlayingContent
        if hasMusic && music.isPlaying { running.append(.music) }
        if environment.calls.call != nil { running.append(.call) }
        if hasMusic && !music.isPlaying { running.append(.music) }
        if environment.timer.showsInIsland { running.append(.timer) }
        if let peekChoice, running.contains(peekChoice) { return peekChoice }
        return running.first ?? .status
    }

    func setMirror(_ visible: Bool) {
        lastResize = Date()
        withAnimation(Self.spring) { showsMirror = visible }
        if visible {
            environment.camera.start()
        } else {
            environment.camera.stop()
        }
    }

    /// A page changed height by itself. The pointer may be left outside without having moved.
    func noteResize() {
        lastResize = Date()
    }

    func setLyrics(_ visible: Bool) {
        // The island changes size, so allow the pointer time to catch up.
        lastResize = Date()
        showsMusicVolume = false
        withAnimation(Self.spring) { showsLyrics = visible }
    }

    /// Switches the two lines under the closed island on or off.
    func toggleNotchLyrics() {
        lastResize = Date()
        performHaptic()
        settings.notchLyrics.toggle()
    }

    /// From the whole song back to the two lines under the closed island.
    func collapseLyrics() {
        performHaptic()
        settings.notchLyrics = true
        close()
    }

    /// The whole song's words, on the Music page.
    func openFullLyrics() {
        open(.music)
        setLyrics(true)
    }

    func openPlayerApp() {
        music.openCurrentPlayerApp()
        close()
    }

    private func scheduleClose(after seconds: Double) {
        closeTask?.cancel()
        closeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self,
                  self.mode == .expanded, !self.isPointerInside, !self.holdOpen,
                  !self.isPinned, !self.isDropTargeted, !self.isFileDragActive, !self.isMenuOpen else { return }

            // A pressed button usually means a drag out of the island is in progress.
            if NSEvent.pressedMouseButtons != 0 {
                self.scheduleClose(after: 0.3)
            } else {
                self.close()
            }
        }
    }

    /// Dragging files onto the island opens the shelf.
    func setDropTargeted(_ targeted: Bool) {
        if targeted {
            guard acceptsFileDrop else { return }
            if mode != .expanded {
                open(.shelf)
            } else if selectedTab != .shelf {
                select(.shelf)
            }
            closeTask?.cancel()
            isDropTargeted = true
        } else if isDropTargeted {
            isDropTargeted = false
            if !isPointerInside { scheduleClose(after: 0.6) }
        }
    }

    var isShelfShown: Bool { mode == .expanded && selectedTab == .shelf }

    /// Files are on their way to the notch: open the shelf and show where to let go.
    func fileDragChanged(_ active: Bool) {
        if active {
            guard acceptsFileDrop, !isTucked else { return }
            if mode != .expanded {
                open(.shelf)
            } else if selectedTab != .shelf {
                select(.shelf)
            }
            closeTask?.cancel()
            isFileDragActive = true
        } else if isFileDragActive {
            isFileDragActive = false
            // A drop schedules its own, longer wait.
            if !isPointerInside && !isDropTargeted { scheduleClose(after: 1.0) }
        }
    }

    func handleDroppedURLs(_ urls: [URL]) -> Bool {
        guard acceptsFileDrop, !urls.isEmpty else { return false }
        isFileDragActive = false
        isDropTargeted = false
        environment.shelf.add(urls)
        if !isPointerInside && mode == .expanded { scheduleClose(after: 2.5) }
        return true
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard acceptsFileDrop else { return false }
        isFileDragActive = false
        let accepted = environment.shelf.accept(providers)
        // Stay open long enough to see the file land.
        if !isPointerInside && mode == .expanded { scheduleClose(after: 2.5) }
        return accepted
    }

    /// Dragging a screenshot out of the island must not count as dropping it on the shelf.
    private var acceptsFileDrop: Bool {
        if case .screenshot = mode { return false }
        return !(mode == .expanded && selectedTab == .screenshots)
    }

    /// Reading a script should not close the island when the pointer wanders off, so it pins itself.
    /// The pin shows in the header and can be switched off.
    func setReadingPin(_ reading: Bool) {
        // Moving between the editor and the reader resizes the island, so allow the pointer time to catch up.
        lastResize = Date()
        if reading {
            guard !isPinned else { return }
            isPinned = true
            pinnedForReading = true
        } else if pinnedForReading {
            pinnedForReading = false
            isPinned = false
            if !isPointerInside { scheduleClose(after: 1.5) }
        }
    }

    private func menuClosed() {
        guard isMenuOpen else { return }
        isMenuOpen = false
        // Whatever was waiting for the menu to close can go on.
        if mode == .peek {
            schedulePeekEnd()
        } else if mode == .expanded, !isPointerInside {
            scheduleClose(after: 0.4)
        }
    }

    func togglePin() {
        performHaptic()
        pinnedForReading = false
        isPinned.toggle()
    }

    /// Called when the panel loses keyboard focus (the user clicked somewhere else).
    func releaseKeyboardHold() {
        guard holdOpen else { return }
        holdOpen = false
        if !isPointerInside { scheduleClose(after: 0.15) }
    }

    func handleClick() {
        // A pill set to open only when hovered doesn't take a click for the island.
        if isPill, !activePrefs.expandOnClick, mode == .closed || mode == .peek { return }
        switch mode {
        case .agent:
            openAgentSourceApp(displayedAgentEvent)
        case .screenshot:
            open(.screenshots)
        case .device:
            open(.devices)
        case .timerDone:
            open(.timer)
        case .notification(let notification):
            environment.notifications.open(notification)
            close()
        case .addonToast(let key):
            close()
            // Whatever the notice is about is set in the settings of the add-on that showed it.
            if let id = key.split(separator: "/").first { environment.openSettings(addon: String(id)) }
        case .musicPreview:
            open(.music)
        case .peek:
            switch peekContent {
            // Only the Open button switches to the calling app. The background opens the island.
            case .call:
                if settings.showMusic && music.hasNowPlayingContent {
                    open(.music)
                } else {
                    open(environment.timer.showsInIsland ? .timer : .home)
                }
            case .music: open(.music)
            case .timer: open(.timer)
            case .status: open(.home)
            }
        case .closed where environment.notchLyrics.showsStrip:
            open(.music)
        default:
            // If the closed island is counting, clicking it should land on the timer.
            open(environment.timer.showsInIsland ? .timer : nil)
        }
    }

    /// The Open button on the call preview.
    func openCallApp() {
        environment.calls.openApp()
        close()
    }

    // MARK: - Dragging

    /// A press that moves, on the closed island or the top of the open one.
    func handleDrag(_ event: IslandDragEvent) {
        // A notification popup is dismissed by pulling it up.
        if case .notification(let notification) = mode {
            switch event {
            case .began, .sideways: break
            case .changed(let distance): if distance < -24 { dismissNotification(notification) }
            case .ended(let velocity): if velocity < -300 { dismissNotification(notification) }
            }
            return
        }
        switch event {
        case .began: _ = beginDrag(.pointer)
        case .sideways(let distance):
            if sidewaysSign == 0, abs(distance) > 2 { sidewaysSign = distance < 0 ? -1 : 1 }
            // Only the way it first went counts: back past where it started is no stretch.
            rawSideways = sidewaysSign == 0 ? 0 : max(distance * sidewaysSign, 0) * sidewaysSign
        case .changed(let distance):
            updateDrag(down: distance)
            updateStretch(down: distance)
        case .ended(let velocity): endDrag(velocityDown: velocity)
        }
    }

    /// A press that moves anywhere on the open island, buttons included, pulls on it. If it moved, the
    /// button under it isn't pressed when it ends.
    private func watchMouseDrags() {
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handleMouse(event) ?? event }
        }
    }

    private func handleMouse(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown:
            pressStart = nil
            pressMoved = false
            pressSamples = []
            if event.window is NotchPanel, mode == .expanded, !isTucked, drag == nil {
                pressStart = NSEvent.mouseLocation
            }
        case .leftMouseDragged:
            guard let start = pressStart else { break }
            let here = NSEvent.mouseLocation
            // Screen coordinates point up, so moving down makes this larger.
            let down = start.y - here.y
            let across = here.x - start.x
            if !pressMoved {
                guard hypot(across, down) > 4 else { break }
                pressMoved = true
                handleDrag(.began)
                guard drag != nil else { pressStart = nil; pressMoved = false; break }
            }
            pressSamples.append((event.timestamp, down))
            if pressSamples.count > 8 { pressSamples.removeFirst() }
            handleDrag(.sideways(across))
            handleDrag(.changed(down))
        case .leftMouseUp:
            defer { pressStart = nil; pressMoved = false; pressSamples = [] }
            guard pressStart != nil, pressMoved else { break }
            var velocity: CGFloat = 0
            if let last = pressSamples.last, event.timestamp - last.time < 0.15,
               let first = pressSamples.first(where: { last.time - $0.time <= 0.1 }), last.time > first.time {
                velocity = (last.distance - first.distance) / CGFloat(last.time - first.time)
            }
            handleDrag(.ended(velocity: velocity))
            return nil
        default:
            break
        }
        return event
    }

    private func dismissNotification(_ notification: IslandNotification) {
        environment.notifications.dismiss(notification)
        performHaptic()
        close()
    }

    func performNotificationAction(_ action: NotificationAction, on notification: IslandNotification) {
        environment.notifications.perform(action, on: notification)
        performHaptic()
        close()
    }

    private func beginDrag(_ source: DragSource) -> Bool {
        guard !isTucked, drag == nil, !isOverSoundboard else { return false }
        closeTask?.cancel()
        hoverOpenTask?.cancel()
        dragSource = source
        dragPassedThreshold = false
        resizeAnimation = Self.dragEase
        setDrag(Drag(opening: mode != .expanded, progress: 0))
        return true
    }

    /// Pulling the open island down or sideways only stretches it, and it comes back when let go.
    private func updateStretch(down distance: CGFloat) {
        guard let current = drag, !current.opening else { return }
        rawDown = max(distance, 0)
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            stretch = CGSize(width: Self.band(abs(rawSideways)) * (rawSideways < 0 ? -1 : 1),
                             height: Self.band(rawDown))
        }
    }

    private func updateDrag(down distance: CGFloat) {
        guard let current = drag else { return }
        var progress = (current.opening ? distance : -distance) / Self.dragTravel
        // Pulled the wrong way, it doesn't move. Pulled past the end, it gives a little.
        if progress < 0 { progress = 0 }
        if progress > 1 { progress = 1 + min(0.08, (progress - 1) * 0.25) }
        setDrag(Drag(opening: current.opening, progress: progress))

        let passed = progress > 0.45
        if passed != dragPassedThreshold {
            dragPassedThreshold = passed
            performHaptic()
        }
    }

    /// Lets go: it goes all the way if it was pulled far enough or flicked, and otherwise springs back.
    private func endDrag(velocityDown: CGFloat) {
        guard let current = drag else { return }
        let velocity = current.opening ? velocityDown : -velocityDown
        let goes = velocity > -450 && (current.progress > 0.45 || (velocity > 450 && current.progress > 0.05))
        dragSource = nil
        rawSideways = 0
        rawDown = 0
        sidewaysSign = 0

        guard goes else {
            resizeAnimation = Self.spring
            withAnimation(Self.spring) { drag = nil; stretch = .zero }
            if !isPointerInside {
                if current.opening { if mode == .peek { schedulePeekEnd() } } else { scheduleClose(after: 1.2) }
            }
            return
        }
        if current.opening {
            resizeAnimation = Self.spring
            withAnimation(Self.spring) { drag = nil }
            open()
        } else {
            // It carries on from where the pointer left it. The drag is finished by animating it to
            // the closed end, and the island only changes mode once it has got there, so there is
            // no frame in between where it is drawn at its open size.
            resizeAnimation = Self.closingSpring
            withAnimation(Self.closingSpring) { drag = Drag(opening: false, progress: 1); stretch = .zero }
            closeAfterDrag = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled, let self, self.drag != nil else { return }
                self.close()
            }
        }
    }

    /// The island follows the pointer a little behind it, so a fast drag glides instead of jumping.
    private static let dragEase = Animation.easeInOut(duration: 0.2)

    private func setDrag(_ value: Drag) {
        withTransaction(Transaction(animation: Self.dragEase)) { drag = value }
    }

    // MARK: Scrolling

    /// Gestures on the island: two fingers down open it as far as they go, up close it, and
    /// sideways changes track. A mouse wheel only takes steps, so it just opens.
    func handleScroll(_ sample: ScrollSample) {
        guard !isTucked else { return }
        guard sample.isPrecise, !sample.phase.isEmpty || !sample.momentum.isEmpty else {
            handleWheel(deltaX: sample.dx, deltaY: sample.dy)
            return
        }
        // The slide that carries on after the fingers leave doesn't count.
        guard sample.momentum.isEmpty else { return }
        if sample.phase.contains(.mayBegin) { return }

        if sample.phase.contains(.began) {
            finishScroll()
            scrollAxis = nil
            scrollTotal = .zero
            scrollSamples = []
        }
        if sample.phase.contains(.ended) || sample.phase.contains(.cancelled) {
            finishScroll()
            scrollAxis = nil
            return
        }

        scrollTotal.width += sample.dx
        scrollTotal.height += sample.fingersDown

        if scrollAxis == nil {
            let across = abs(scrollTotal.width), along = abs(scrollTotal.height)
            guard max(across, along) > 5 else { return }
            scrollAxis = across > along ? .horizontal : .vertical
        }

        switch scrollAxis {
        case .horizontal?:
            if swipeTrack(by: scrollTotal.width) { scrollAxis = .ignored }
        case .vertical?:
            // Opening is a click; only the open island is pulled on.
            guard mode == .expanded else { scrollAxis = .ignored; return }
            if drag == nil {
                guard beginDrag(.trackpad) else { scrollAxis = .ignored; return }
            }
            guard dragSource == .trackpad else { return }
            updateDrag(down: scrollTotal.height)
            scrollSamples.append((Date(), scrollTotal.height))
            if scrollSamples.count > 8 { scrollSamples.removeFirst() }
            armScrollWatchdog()
        default:
            break
        }
    }

    /// Lets go of a drag made with the fingers.
    private func finishScroll() {
        scrollWatchdog?.cancel()
        guard dragSource == .trackpad else { return }
        var velocity: CGFloat = 0
        if let last = scrollSamples.last, Date().timeIntervalSince(last.time) < 0.15,
           let first = scrollSamples.first(where: { last.time.timeIntervalSince($0.time) <= 0.1 }),
           last.time > first.time {
            velocity = (last.distance - first.distance) / CGFloat(last.time.timeIntervalSince(first.time))
        }
        endDrag(velocityDown: velocity)
    }

    /// If the end of the swipe never arrives, say because the pointer ended up outside as the island
    /// shrank, the drag still ends.
    private func armScrollWatchdog() {
        scrollWatchdog?.cancel()
        scrollWatchdog = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.finishScroll()
        }
    }

    /// Sideways swipes change track. True once one has been used.
    private func swipeTrack(by deltaX: CGFloat) -> Bool {
        guard abs(deltaX) > 14, mode == .closed || mode == .musicPreview || mode == .peek,
              settings.showMusic, music.hasNowPlayingContent, music.isControllable,
              Date().timeIntervalSince(lastTrackSwipe) >= 0.75 else { return false }
        lastTrackSwipe = Date()
        performHaptic()
        if deltaX < 0 {
            flashSkipIndicator("forward.fill")
            music.nextTrack()
        } else {
            flashSkipIndicator("backward.fill")
            music.previousTrack()
        }
        return true
    }

    private func handleWheel(deltaX: CGFloat, deltaY: CGFloat) {
        if abs(deltaX) <= 2 && abs(deltaY) <= 2 {
            scrollGestureLocked = false
            return
        }
        guard !scrollGestureLocked, !isOverSoundboard, mode != .expanded else { return }

        if abs(deltaX) > abs(deltaY) {
            if swipeTrack(by: deltaX) { scrollGestureLocked = true }
        } else if deltaY > 8 && !isOverScrollingTimers {
            scrollGestureLocked = true
            open()
        }
    }

    /// There, scrolling moves the list rather than opening the island.
    private var isOverScrollingTimers: Bool {
        mode == .peek && peekContent == .timer
            && environment.timer.activeCount > IslandLayout.peekTimerMaxRows
    }

    /// Scrolling there moves through the sounds.
    private var isOverSoundboard: Bool {
        mode == .peek && peekContent == .call && environment.discord.cardSize(for: environment.calls.call) == .soundboard
    }

    func performHaptic() {
        guard settings.enableHaptics else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    // MARK: - Agents

    private func openAgentSourceApp(_ event: AgentEvent?) {
        guard let source = event?.source.lowercased() else { return }

        let identifiers: [String]
        switch source {
        case "codex": identifiers = ["com.openai.codex"]
        case "cursor": identifiers = ["com.todesktop.230313mzl4w4u92", "com.cursor.Cursor"]
        // Claude Code runs in a terminal or editor, so try the common hosts that are already running.
        default: identifiers = ["com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
                                "com.microsoft.VSCode", "com.apple.Terminal"]
        }

        let running = NSWorkspace.shared.runningApplications
        for identifier in identifiers {
            if let app = running.first(where: { $0.bundleIdentifier == identifier }) {
                app.activate(options: [.activateAllWindows])
                return
            }
        }

        if source != "claude",
           let url = identifiers.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
