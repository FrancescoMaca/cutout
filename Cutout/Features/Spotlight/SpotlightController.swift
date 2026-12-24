//
//  SpotlightController.swift
//  Cutout
//
//  Cutout's own search, opened with ⌘Space. It has a window of its own over the top of the screen:
//  it fades in over the middle of the screen. What Spotlight does is chosen in
//  Settings: Cutout's, the Mac's own, or nothing on ⌘Space at all.
//

import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox

@MainActor
final class SpotlightController {
    static let panelSize = CGSize(width: 720, height: 560)
    /// The search box and the room around it. The list of results hangs from it.
    static let boxTopInset: CGFloat = 40

    private let settings: SettingsManager
    private let state = SpotlightState()
    private let hotKey = GlobalHotKey()
    private var panel: NotchPanel?
    private var screen: (() -> NSScreen?)?
    private var pinnedSpace: (() -> PinnedSpace?)?
    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private var keyMonitor: Any?

    private(set) var isShown = false
    /// Whether ⌘Space is registered to Cutout.
    private(set) var hotKeyActive = false

    init(settings: SettingsManager) {
        self.settings = settings
        state.onClose = { [weak self] in self?.hide() }
        state.onOpen = { [weak self] result, reveal in self?.open(result, reveal: reveal) }
    }

    /// The screen to open on: the one with the island.
    func attach(screen: @escaping () -> NSScreen?, pinnedSpace: @escaping () -> PinnedSpace? = { nil }) {
        self.screen = screen
        self.pinnedSpace = pinnedSpace
    }

    func start() {
        state.search.refreshApps()
        hotKey.onPress = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.toggle() } }
        }
        settings.$spotlightMode
            .removeDuplicates()
            .sink { [weak self] mode in self?.apply(mode) }
            .store(in: &cancellables)
    }

    func stop() {
        cancellables.removeAll()
        hotKey.unregister()
        panel?.orderOut(nil)
        // With Cutout gone nothing would answer ⌘Space. A choice of Disabled is left as it was.
        if settings.spotlightMode == .on { SpotlightShortcut.restoreNative() }
    }

    private func apply(_ mode: SpotlightMode) {
        switch mode {
        case .on:
            SpotlightShortcut.releaseNative()
            hotKeyActive = hotKey.register(keyCode: kVK_Space, modifiers: cmdKey)
        case .native:
            hotKey.unregister()
            hotKeyActive = false
            SpotlightShortcut.restoreNative()
            if isShown { hide(animated: false) }
        case .disabled:
            hotKey.unregister()
            hotKeyActive = false
            SpotlightShortcut.releaseNative()
            if isShown { hide(animated: false) }
        }
    }

    // MARK: - Showing


    func toggle() {
        isShown ? hide() : show()
    }

    func show() {
        guard !isShown, let screen = screen?() ?? NSScreen.main else { return }
        isShown = true

        let look = SpotlightLook(rawValue: settings.spotlightLook) ?? .island
        state.liquid = look == .liquid
        state.prepare(theme: look.theme ?? settings.islandTheme,
                      clarity: look == .island || look == .liquid ? settings.glassClarity : settings.spotlightClarity,
                      searchesPhoneApps: settings.spotlightPhoneApps,
                      webEngine: WebSearchEngine(rawValue: settings.spotlightWebEngine) ?? .google)
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let size = Self.panelSize
        // The box sits a third of the way down. The rest of the window is for the results.
        let boxCenter = screen.frame.maxY - screen.frame.height / 3
        let top = boxCenter + SpotlightView.boxSize.height / 2 + Self.boxTopInset
        panel.setFrame(NSRect(x: (screen.frame.midX - size.width / 2).rounded(),
                              y: (top - size.height).rounded(),
                              width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        // The island lives in its own space above the desktops. Joining it lets the window level
        // put the search above the island instead of below it.
        pinnedSpace?()?.pin(panel)
        panel.makeKey()
        watchKeys()
        state.content = 1
        state.focusToken += 1
        // Apps may have been installed since.
        state.search.refreshApps()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    func hide(animated: Bool = true) {
        guard isShown else { return }
        isShown = false
        stopWatchingKeys()
        state.content = 0

        guard animated, let panel else {
            panel?.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // Only if it has not been opened again in the meantime.
                if self?.isShown == false { panel.orderOut(nil) }
            }
        })
    }

    // MARK: - The window

    private func makePanel() -> NotchPanel {
        let panel = NotchPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = false
        // Over the island, which is over the menu bar.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 4)
        panel.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces, .ignoresCycle]

        let hosting = NSHostingController(rootView: SpotlightView(state: state))
        hosting.sizingOptions = []
        panel.contentViewController = hosting

        // Clicking anywhere else, or switching to another app, puts it away.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.content > 0.5 else { return }
                self.hide()
            }
        })
        return panel
    }

    private func watchKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isShown, event.window === self.panel else { return event }
            // Letters being composed (Japanese, Chinese…) use these keys for themselves.
            if let editor = self.panel?.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
            switch Int(event.keyCode) {
            case kVK_Escape:
                self.hide()
            case kVK_DownArrow:
                self.state.move(by: 1)
            case kVK_UpArrow:
                self.state.move(by: -1)
            case kVK_Return, kVK_ANSI_KeypadEnter:
                self.state.openSelected(reveal: event.modifierFlags.contains(.command))
            case kVK_Tab:
                // Tab fills in an answer when there is one, and otherwise moves down the list.
                if !self.state.acceptGhost() { self.state.move(by: event.modifierFlags.contains(.shift) ? -1 : 1) }
            default:
                return event
            }
            return nil
        }
    }

    /// Opens a result and puts the search away. With ⌘, it is shown in Finder instead.
    private func open(_ result: SpotlightResult, reveal: Bool) {
        hide()
        RecentItems.record(result)
        if let text = result.copyText {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        } else if reveal && result.isLocal {
            NSWorkspace.shared.activateFileViewerSelecting([result.url])
        } else {
            // The asynchronous call: the plain `open` waits for the app to finish launching, which for a
            // heavy app is long enough to freeze the fade-out and leave the search on screen.
            NSWorkspace.shared.open(result.url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
    }

    private func stopWatchingKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

}
