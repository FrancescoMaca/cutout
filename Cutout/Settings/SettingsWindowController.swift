import AppKit
import SwiftUI
import Combine

/// A split view that doesn't draw its divider.
private final class PlainSplitView: NSSplitView {
    override var dividerColor: NSColor { .clear }
    override var dividerThickness: CGFloat { 0 }
}

/// A flat tint that follows light and dark appearance.
private final class TintView: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.42).cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}

@MainActor
final class SettingsWindowController: NSObject {
    private static let windowSize = NSSize(width: 800, height: 600)
    private static let minimumSize = NSSize(width: 760, height: 520)

    private unowned let environment: AppEnvironment
    private let navigation = SettingsNavigation()
    private var window: NSWindow?
    private var titleUpdates: AnyCancellable?
    private var layoutObservers: [NSObjectProtocol] = []

    init(environment: AppEnvironment) {
        self.environment = environment
        super.init()
    }

    func show(highlighting setting: SettingID? = nil) {
        if window == nil {
            window = makeWindow()
        }
        // Opens the page the setting is on, and lights it up.
        if let setting { navigation.open(.setting(setting)) }

        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        placeWindowButtons()
        // Nothing has focus yet, so the search field doesn't open with a ring around it.
        window?.makeFirstResponder(nil)
    }

    func show(addon id: String) {
        if window == nil { window = makeWindow() }
        navigation.show(.addon(id))

        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        placeWindowButtons()
    }

    /// The sidebar's glass is inset from the window's edges with a wide corner, which left the
    /// window buttons sitting on its rim. AppKit puts them back whenever it lays the window out,
    /// so this runs again then.
    private func placeWindowButtons() {
        guard let window, !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton),
              let titlebar = close.superview, let container = titlebar.superview else { return }
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap(window.standardWindowButton)

        // Taller than usual, so that the lowered buttons can still be clicked.
        let height: CGFloat = 52
        var frame = container.frame
        frame.size.height = height
        frame.origin.y = window.frame.height - height
        if container.frame != frame { container.frame = frame }

        for (index, button) in buttons.enumerated() {
            let origin = NSPoint(x: 20 + CGFloat(index) * 23, y: height - 27 - button.frame.height / 2)
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }

    /// An AppKit split view: the sidebar runs the full height with the window buttons inside it.
    private func makeWindow() -> NSWindow {
        let sidebar = NSHostingController(rootView: SettingsSidebar(navigation: navigation, addons: environment.addons))
        let page = NSHostingController(rootView: SettingsView(
            navigation: navigation,
            settings: environment.settings,
            weather: environment.weather,
            calendar: environment.calendar,
            prepareIdleItem: { [unowned environment] in environment.prepareIdleItem($0) },
            notifications: environment.notifications,
            calls: environment.calls,
            discord: environment.discord,
            claude: environment.claudeHooks,
            codex: environment.codexHooks,
            cursor: environment.cursorHooks,
            testing: environment.testing,
            projects: environment.projects,
            addons: environment.addons,
            displays: environment.displays
        ))
        // The window sets the sizes. SwiftUI would otherwise resize it to fit each page.
        sidebar.sizingOptions = []
        page.sizingOptions = []

        // A plain item rather than a sidebar one. On macOS 26 a sidebar item is drawn as a
        // floating pane with a bright rim around it. The view brings its own sidebar material.
        let sidebarItem = NSSplitViewItem(viewController: sidebar)
        sidebarItem.minimumThickness = SettingsMetrics.sidebarWidth
        sidebarItem.maximumThickness = SettingsMetrics.sidebarWidth
        sidebarItem.canCollapse = false
        sidebarItem.holdingPriority = .defaultHigh

        let split = NSSplitViewController()
        // The sidebar is a floating pane of glass, so the line between the two sides goes.
        let plain = PlainSplitView()
        plain.isVertical = true
        plain.dividerStyle = .thin
        split.splitView = plain
        split.addSplitViewItem(sidebarItem)
        let pageItem = NSSplitViewItem(viewController: page)
        // Neither side asks for a size of its own, so this stops the window collapsing around them.
        pageItem.minimumThickness = Self.minimumSize.width - SettingsMetrics.sidebarWidth - 20
        split.addSplitViewItem(pageItem)
        split.view.frame = NSRect(origin: .zero, size: Self.windowSize)
        split.view.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumSize.height).isActive = true

        let window = NSWindow(contentViewController: split)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // Each page draws its own larger title. The window keeps the name for the Window menu
        // and VoiceOver.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // An empty toolbar on purpose: on macOS 26 a window with one gets the large corners of
        // System Settings, which the sidebar's glass is cut to sit inside. Without it the window's
        // own corner is tighter than the glass's and the glass pokes out of it.
        if #available(macOS 26.0, *) {
            let toolbar = NSToolbar(identifier: "CutoutSettingsToolbar")
            toolbar.showsBaselineSeparator = false
            window.toolbar = toolbar
            window.toolbarStyle = .unified
        }
        // One translucent material under the whole window, sidebar and pages alike, with a
        // light tint over it so that labels keep their contrast.
        window.isOpaque = false
        window.backgroundColor = .clear
        let content = split.view
        let blur = NSVisualEffectView(frame: content.bounds)
        blur.material = .underWindowBackground
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.autoresizingMask = [.width, .height]
        let tint = TintView(frame: content.bounds)
        tint.wantsLayer = true
        tint.autoresizingMask = [.width, .height]
        content.addSubview(blur, positioned: .below, relativeTo: nil)
        content.addSubview(tint, positioned: .above, relativeTo: blur)
        window.isReleasedWhenClosed = false
        window.contentMinSize = Self.minimumSize
        window.setContentSize(Self.windowSize)
        window.center()
        // Brings back the size and place it was last left at.
        window.setFrameAutosaveName("CutoutSettingsWindow")

        for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didResignKeyNotification, NSWindow.didExitFullScreenNotification,
                     NSWindow.didUpdateNotification] {
            layoutObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeWindowButtons() }
            })
        }

        titleUpdates = navigation.$category
            .combineLatest(navigation.$addonID, environment.addons.$installed)
            .sink { [weak window, weak navigation] category, id, installed in
                guard category == .addon else { window?.title = category.title; return }
                window?.title = installed.first { $0.id == id }?.name ?? "Add-on"
                navigation?.leaveRemovedAddon(installed)
            }
        return window
    }
}
