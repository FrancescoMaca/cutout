import AppKit
import SwiftUI
import Combine

/// A panel that never activates the app but can still take typing for the search fields.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The app has no Edit menu, so the usual editing shortcuts are passed to the text field here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command {
            let action: Selector?
            switch event.charactersIgnoringModifiers {
            case "v": action = #selector(NSText.paste(_:))
            case "c": action = #selector(NSText.copy(_:))
            case "x": action = #selector(NSText.cut(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            default: action = nil
            }
            if let action, firstResponder?.tryToPerform(action, with: nil) == true {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// AppKit normally pushes windows below the menu bar. This one belongs on top of it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class NotchWindowController {
    private let environment: AppEnvironment
    private let model: IslandModel
    private var panel: NotchPanel?
    private var hostingController: NSViewController?
    private var dragRepin: Task<Void, Never>?
    /// Nil if this version of macOS can't do it, or if it hid the island.
    /// Shared with Spotlight, so its window can sit in the same space (and above the island).
    private(set) var pinnedSpace = PinnedSpace()
    private var screenLock: ScreenLockMonitor?
    private var lockTransition: Task<Void, Never>?
    private var videoMonitor: FullScreenVideoMonitor?
    private var videoFade: Task<Void, Never>?
    private var isHiddenForVideo = false
    private var displayID: CGDirectDisplayID?
    private var observers: [NSObjectProtocol] = []
    private var cancellables = Set<AnyCancellable>()

    init(environment: AppEnvironment, model: IslandModel) {
        self.environment = environment
        self.model = model
    }

    func show() {
        guard panel == nil else { return }

        let panel = NotchPanel(
            contentRect: NSRect(origin: .zero, size: IslandLayout.windowSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true
        // Above the menu bar, below context menus.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.fullScreenAuxiliary, .stationary, .canJoinAllSpaces, .ignoresCycle]

        let rootView = IslandView(
            model: model,
            settings: environment.settings,
            music: environment.music,
            battery: environment.battery,
            brightness: environment.brightness,
            network: environment.network,
            keepAwake: environment.keepAwake,
            timer: environment.timer,
            prompter: environment.prompter,
            calls: environment.calls,
            discord: environment.discord,
            lyrics: environment.notchLyrics,
            fileJobs: environment.fileJobs
        )
        let hosting = NSHostingController(rootView: rootView)
        // The window has a fixed size. Without this, SwiftUI tries to resize it while animating.
        hosting.sizingOptions = []
        hostingController = hosting

        // Files are taken by AppKit directly. The catcher sits over SwiftUI's view, which doesn't
        // pass drags on to views laid inside it.
        let container = NSView(frame: NSRect(origin: .zero, size: IslandLayout.windowSize))
        hosting.view.frame = container.bounds
        hosting.view.autoresizingMask = [.width, .height]
        container.addSubview(hosting.view)
        let catcher = FileDropCatcher(frame: container.bounds)
        catcher.isDragActive = { [weak model] in model?.isFileDragActive == true }
        catcher.onTargeted = { [weak model] in model?.setDropTargeted($0) }
        catcher.onDrop = { [weak model] urls in model?.handleDroppedURLs(urls) ?? false }
        container.addSubview(catcher)
        panel.contentView = container

        // A window kept in the private space can't be dropped on: macOS only offers a drag to
        // windows on the desktops. So the island goes back to them while files are being dragged.
        model.$isFileDragActive.removeDuplicates().sink { [weak self] active in
            guard let self, let panel = self.panel else { return }
            self.dragRepin?.cancel()
            if active {
                self.pinnedSpace?.unpin(panel)
            } else {
                // A drop lands as the button comes up, so wait for it before pinning again.
                self.dragRepin = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(700))
                    guard !Task.isCancelled, let self, let panel = self.panel else { return }
                    self.pinnedSpace?.pin(panel)
                }
            }
        }.store(in: &cancellables)
        self.panel = panel

        videoMonitor = FullScreenVideoMonitor(
            display: { [weak self] in self?.displayID },
            onChange: { [weak self] hide in self?.setHiddenForVideo(hide) }
        )
        observe(panel)
        screenLock = ScreenLockMonitor(
            onLock: { [weak self] in self?.screenLocked() },
            onUnlock: { [weak self] in self?.screenUnlocked() }
        )
        reposition()
        panel.orderFrontRegardless()

        // The window server needs a moment to take the new window.
        DispatchQueue.main.async { [weak self] in
            self?.pin()
            self?.checkPinnedPanelIsVisible()
        }
    }

    private func pin() {
        guard let panel else { return }
        pinnedSpace?.pin(panel)
    }

    /// The island shrinks into the notch, on top of the lock screen so that it can be seen.
    private func screenLocked() {
        lockTransition?.cancel()
        // This empties the island straight away. Only its black shape is left to animate.
        model.tuck(for: .screenLock)

        lockTransition = Task { [weak self] in
            // Time to draw it empty before it goes over the lock screen.
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled, let self, let panel = self.panel else { return }
            self.pinnedSpace?.raiseAboveLockScreen(panel)

            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            panel.alphaValue = 0
            self.pin()
        }
    }

    /// The island comes back still tucked away, then grows out of the notch.
    private func screenUnlocked() {
        lockTransition?.cancel()
        panel?.alphaValue = 1
        pin()

        lockTransition = Task { [weak self] in
            // Let the lock screen finish fading, or the growing happens behind it.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.model.reveal(from: .screenLock)
            // A video may still be filling the screen.
            if self.isHiddenForVideo { self.fadeOutOnceTucked() }
        }
    }

    // MARK: - Full-screen video

    private func setHiddenForVideo(_ hide: Bool) {
        isHiddenForVideo = hide
        if hide {
            model.tuck(for: .fullScreenVideo)
            fadeOutOnceTucked()
        } else {
            videoFade?.cancel()
            panel?.alphaValue = 1
            model.reveal(from: .fullScreenVideo)
        }
    }

    /// Once it has shrunk away the window is cleared too, which matters on a display
    /// without a notch to hide in.
    private func fadeOutOnceTucked() {
        videoFade?.cancel()
        videoFade = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, self.isHiddenForVideo, self.model.isTucked else { return }
            self.panel?.alphaValue = 0
        }
    }

    /// An island that slides during a swipe is better than one that can't be seen.
    private func checkPinnedPanelIsVisible() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, let panel = self.panel, let pinnedSpace = self.pinnedSpace,
                  let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
                  !windows.isEmpty
            else { return }

            let isOnScreen = windows.contains { $0[kCGWindowNumber as String] as? Int == panel.windowNumber }
            guard !isOnScreen else { return }

            NSLog("Cutout: the pinned island wasn't on screen, so it is back on the normal desktops.")
            pinnedSpace.unpin(panel)
            self.pinnedSpace = nil
        }
    }

    private func observe(_ panel: NotchPanel) {
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.releaseKeyboardHold() }
        })

        // Any of these can put the window back on a desktop.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pin() }
            })
        }

        // Opening the island from the menu bar brings it back while the video is still up.
        model.$isTucked
            .filter { !$0 }
            .sink { [weak self] _ in
                self?.videoFade?.cancel()
                self?.panel?.alphaValue = 1
            }
            .store(in: &cancellables)

        environment.settings.$hideForFullScreenVideo
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                if enabled { self?.videoMonitor?.start() } else { self?.videoMonitor?.stop() }
            }
            .store(in: &cancellables)

        environment.settings.$displayTarget.map { _ in () }
            .merge(with: environment.settings.$islandWidth.map { _ in () },
                   environment.settings.$edgeColor.map { _ in () },
                   environment.settings.$edgeClearance.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.reposition() }
            .store(in: &cancellables)
    }

    private func reposition() {
        guard let panel, let screen = targetScreen() else { return }

        model.hasHardwareNotch = screen.safeAreaInsets.top > 0
        // The glow runs just inside the island's edge, and nothing can be seen where the real notch
        // is. So with the glow on, the island reaches a little past it.
        let settings = environment.settings
        let overhang = model.hasHardwareNotch && settings.edgeColor != .off ? CGFloat(settings.edgeClearance) : 0
        model.notchOverhang = overhang
        model.closedHeight = IslandHeightResolver.closedHeight(for: screen) + overhang
        model.idleWidth = IslandWidthResolver.idleWidth(
            for: screen, configuredIslandWidth: CGFloat(settings.islandWidth)
        ) + 2 * overhang

        displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value

        let size = IslandLayout.windowSize
        let frame = NSRect(
            x: (screen.frame.midX - size.width / 2).rounded(),
            y: screen.frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        panel.setFrame(frame, display: true)
        pin()
    }

    /// The display the island is on.
    func currentScreen() -> NSScreen? { targetScreen() }

    private func targetScreen() -> NSScreen? {
        let screens = NSScreen.screens

        switch environment.settings.displayTarget {
        case .main:
            return NSScreen.main ?? screens.first
        case .builtIn:
            let builtIn = screens.first { screen in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    return false
                }
                return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
            }
            return builtIn
                ?? screens.first { $0.safeAreaInsets.top > 0 }
                ?? NSScreen.main
                ?? screens.first
        }
    }
}
