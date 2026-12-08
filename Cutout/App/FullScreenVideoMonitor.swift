//
//  FullScreenVideoMonitor.swift
//  Cutout
//

import AppKit
import ApplicationServices
import ColorSync
import IOKit.pwr_mgt

/// Notices a video that is itself full screen, on the display the island is on.
///
/// Three things have to be true. A web browser or video player has the whole display, it is
/// asking macOS to keep the display awake, as happens while a video plays, and in a browser
/// the page has taken over the window. A browser that is only in full screen still shows its
/// toolbar. Seeing that takes Accessibility access, so without it browsers keep the island.
@MainActor
final class FullScreenVideoMonitor {
    /// A pause, an ad break or the gap between episodes shouldn't bring the island back.
    private static let pauseAllowance: TimeInterval = 10
    private static let displaySleepAssertions: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]

    private let display: () -> CGDirectDisplayID?
    private let onChange: (Bool) -> Void
    private let spaces = ManagedSpaces()
    private var loop: Task<Void, Never>?
    private var spaceObserver: NSObjectProtocol?
    /// When each app filling the screen was last seen playing.
    private var lastPlayed: [pid_t: Date] = [:]
    private var space: UInt64?
    private var isHiding = false

    init(display: @escaping () -> CGDirectDisplayID?, onChange: @escaping (Bool) -> Void) {
        self.display = display
        self.onChange = onChange
    }

    func start() {
        guard loop == nil else { return }

        // Leaving full screen should bring the island back at once, not at the next check.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }

        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
        }
        spaceObserver = nil
        lastPlayed = [:]
        report(false)
    }

    private func check() {
        guard let display = display() else {
            report(false)
            return
        }

        // What was playing on one space says nothing about the next one.
        let current = spaces?.current(on: display)
        if current?.id != space {
            space = current?.id
            lastPlayed = [:]
        }

        let screen = CGDisplayBounds(display)
        let apps = appsFillingScreen(screen, hasOwnSpace: current?.isFullScreen == true)
        lastPlayed = lastPlayed.filter { apps.contains($0.key) }

        var hide = false
        for app in apps {
            guard let kind = VideoApp(app) else { continue }

            if isKeepingDisplayAwake(app) {
                lastPlayed[app] = Date()
            }
            guard let played = lastPlayed[app], Date().timeIntervalSince(played) < Self.pauseAllowance else { continue }

            // A player's full screen is its video. A browser's may be any web page.
            if kind == .player || BrowserWindow.hasFullScreenPage(app, on: screen) {
                hide = true
            }
        }
        report(hide)
    }

    private func report(_ hide: Bool) {
        guard hide != isHiding else { return }
        isHiding = hide
        onChange(hide)
    }

    // MARK: - Full screen

    /// The processes with a window that has the whole width of this display, in full screen.
    private func appsFillingScreen(_ screen: CGRect, hasOwnSpace: Bool) -> Set<pid_t> {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return [] }

        let ownProcess = ProcessInfo.processInfo.processIdentifier
        var apps: Set<pid_t> = []

        for window in windows {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let owner = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  owner != ownProcess,
                  let boundsInfo = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary)
            else { continue }

            // Full screen the usual way gives the app a space of its own. Some video players
            // instead stretch a window over the whole display, menu bar included.
            let fills: Bool
            if hasOwnSpace {
                // The notch's strip may be left empty. Half of a Split View doesn't count.
                let visible = bounds.intersection(screen)
                fills = !visible.isNull && visible.width >= screen.width - 2
                    && visible.height >= screen.height * 0.85
            } else {
                // Exact, so that a window that is only maximized doesn't count.
                fills = bounds.insetBy(dx: -1, dy: -1).contains(screen)
            }

            if fills { apps.insert(owner) }
        }
        return apps
    }

    // MARK: - Playing

    /// Whether this app, or a helper working for it, is keeping the display on.
    private func isKeepingDisplayAwake(_ app: pid_t) -> Bool {
        var result: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess,
              let byProcess = result?.takeRetainedValue() as NSDictionary? as? [NSNumber: [[String: Any]]]
        else { return false }

        // Cutout's Keep Awake never counts. Started from a terminal, it would otherwise pass
        // for the terminal's helper.
        let ownProcess = ProcessInfo.processInfo.processIdentifier

        return byProcess.contains { process, assertions in
            process.int32Value != ownProcess && assertions.contains { assertion in
                guard let type = assertion["AssertType"] as? String,
                      Self.displaySleepAssertions.contains(type),
                      (assertion["AssertLevel"] as? NSNumber)?.intValue != 0
                else { return false }

                // A system service may hold it for the app, and browsers play video in
                // helper processes.
                let onBehalfOf = (assertion["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value
                return [process.int32Value, onBehalfOf].compactMap { $0 }.contains { pid in
                    pid == app || ResponsibleProcess.of(pid) == app
                }
            }
        }
    }
}

/// The apps whose full screen can be a video. Anything else keeps the island, even if it
/// keeps the display awake, as a coding app may while it works.
private enum VideoApp {
    case browser
    case player

    private static let browsers: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview",
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "org.chromium.Chromium",
        "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
        "company.thebrowser.Browser", "company.thebrowser.dia", "com.openai.atlas", "ai.perplexity.comet",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "app.zen-browser.zen",
        "com.kagi.kagimacOS"
    ]
    private static let players: Set<String> = [
        "com.apple.QuickTimePlayerX", "com.apple.TV", "org.videolan.vlc", "com.colliderli.iina", "io.mpv",
        "com.firecore.infuse", "tv.plex.desktop", "tv.plex.plexmediaplayer", "com.movist.MovistPro"
    ]
    /// Other players are known by the category they give themselves.
    private static let playerCategories: Set<String> = [
        "public.app-category.video", "public.app-category.entertainment"
    ]

    init?(_ pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid), let id = app.bundleIdentifier else { return nil }

        // Sites saved from Safari as apps behave like Safari.
        if Self.browsers.contains(id) || id.hasPrefix("com.apple.Safari.WebApp.") {
            self = .browser
            return
        }
        if Self.players.contains(id) {
            self = .player
            return
        }
        let info = app.bundleURL.flatMap { Bundle(url: $0) }?.infoDictionary
        guard let category = info?["LSApplicationCategoryType"] as? String,
              Self.playerCategories.contains(category)
        else { return nil }
        self = .player
    }
}

/// Reads, through Accessibility, whether a web page has taken over a browser's window.
private enum BrowserWindow {
    /// Enough to get past the browser's own views. Web pages aren't searched.
    private static let maxElements = 500
    private static let maxDepth = 14

    /// True if no toolbar is in sight and the page, where the browser says how big it is,
    /// covers the display. Anything that can't be read counts as no.
    static func hasFullScreenPage(_ pid: pid_t, on screen: CGRect) -> Bool {
        guard AXIsProcessTrusted() else { return false }

        let app = AXUIElementCreateApplication(pid)
        // A browser too busy to answer mustn't hold up the island.
        AXUIElementSetMessagingTimeout(app, 0.25)

        // Only windows on the space being shown are listed. Some browsers keep the toolbar
        // in a window of its own, so every window on this display is searched.
        let windows = elements(app, kAXWindowsAttribute).filter { window in
            guard let frame = rect(of: window) else { return false }
            let visible = frame.intersection(screen)
            return !visible.isNull && visible.width >= screen.width / 2
        }
        let fillsScreen = windows.contains { window in
            guard let frame = rect(of: window) else { return false }
            return frame.width >= screen.width - 4 && frame.height >= screen.height * 0.85
        }
        guard fillsScreen else { return false }

        var queue = windows.map { (element: $0, depth: 0) }
        var pages: [CGRect] = []
        var next = 0

        while next < queue.count && next < maxElements {
            let (element, depth) = queue[next]
            next += 1

            switch string(element, kAXRoleAttribute) {
            case "AXToolbar":
                // One that is tucked off the screen, or flattened, is hidden.
                if let frame = rect(of: element) {
                    let visible = frame.intersection(screen)
                    if !visible.isNull && visible.height >= 10 && visible.width >= 10 { return false }
                }
            case "AXWebArea":
                if let frame = rect(of: element) { pages.append(frame) }
            default:
                guard depth < maxDepth else { continue }
                queue += elements(element, kAXChildrenAttribute).map { (element: $0, depth: depth + 1) }
            }
        }

        // Nothing inside the windows means the browser hasn't described itself yet.
        guard queue.count > windows.count else { return false }
        // A sidebar or the developer tools leave the page smaller than the display.
        return pages.isEmpty || pages.contains {
            $0.width >= screen.width - 4 && $0.height >= screen.height * 0.94
        }
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        value(element, attribute) as? [AXUIElement] ?? []
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    private static func rect(of element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = value(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }

        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size)
        else { return nil }
        return frame
    }
}

/// The app macOS holds responsible for a helper process, as Safari is for its web content.
/// There is no public API for this, so the function is looked up while the app runs.
private enum ResponsibleProcess {
    private typealias Lookup = @convention(c) (pid_t) -> pid_t

    private static let lookup: Lookup? = {
        // RTLD_DEFAULT, which Swift doesn't import.
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
            .map { unsafeBitCast($0, to: Lookup.self) }
    }()

    static func of(_ pid: pid_t) -> pid_t? {
        guard let responsible = lookup?(pid), responsible > 0 else { return nil }
        return responsible
    }
}

/// Which kind of space each display is showing. This comes from the private SkyLight framework,
/// like `PinnedSpace`. If a macOS update removes it, only windows stretched over the whole
/// display are noticed.
private struct ManagedSpaces {
    private typealias MainConnectionID = @convention(c) () -> Int32
    private typealias CopyDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let fullScreenType = 4

    private let connection: Int32
    private let copyDisplaySpaces: CopyDisplaySpaces

    init?() {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let mainConnectionID = dlsym(skyLight, "SLSMainConnectionID"),
              let copy = dlsym(skyLight, "SLSCopyManagedDisplaySpaces")
        else { return nil }

        connection = unsafeBitCast(mainConnectionID, to: MainConnectionID.self)()
        copyDisplaySpaces = unsafeBitCast(copy, to: CopyDisplaySpaces.self)
    }

    func current(on display: CGDirectDisplayID) -> (id: UInt64, isFullScreen: Bool)? {
        guard let displays = copyDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]] else {
            return nil
        }

        let identifier = CGDisplayCreateUUIDFromDisplayID(display)
            .flatMap { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String? }
        // With "Displays have separate Spaces" off, there is one entry for all of them.
        let entry = displays.first { $0["Display Identifier"] as? String == identifier }
            ?? (displays.count == 1 ? displays.first : nil)

        guard let current = entry?["Current Space"] as? [String: Any],
              let id = (current["id64"] as? NSNumber)?.uint64Value
        else { return nil }
        return (id, (current["type"] as? NSNumber)?.intValue == Self.fullScreenType)
    }
}
