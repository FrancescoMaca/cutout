//
//  GesturesAddon.swift
//  Cutout
//
//  Hot corners that Cutout owns. macOS only lets a corner start one of its own actions, so this
//  watches the pointer itself, and can open Cutout Spotlight (or any other add-on's action) too.
//  It needs no permission: where the pointer is can be read without one.
//

import AppKit

/// What a corner can do.
enum CornerAction: String, CaseIterable {
    case none, spotlight, missionControl, apps, screenSaver, displaySleep

    var title: String {
        switch self {
        case .none: return "–"
        case .spotlight: return "Cutout Spotlight"
        case .missionControl: return "Mission Control"
        case .apps: return "Apps"
        case .screenSaver: return "Start Screen Saver"
        case .displaySleep: return "Put Display to Sleep"
        }
    }
}

enum Corner: String, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    var title: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }
    var key: String { "gestures.\(rawValue)" }

    /// The corner's point on a screen.
    func point(on frame: NSRect) -> NSPoint {
        switch self {
        case .topLeft: return NSPoint(x: frame.minX, y: frame.maxY)
        case .topRight: return NSPoint(x: frame.maxX, y: frame.maxY)
        case .bottomLeft: return NSPoint(x: frame.minX, y: frame.minY)
        case .bottomRight: return NSPoint(x: frame.maxX, y: frame.minY)
        }
    }
    /// Which way is off the screen, horizontally and vertically.
    var outward: (dx: CGFloat, dy: CGFloat) {
        switch self {
        case .topLeft: return (-1, 1)
        case .topRight: return (1, 1)
        case .bottomLeft: return (-1, -1)
        case .bottomRight: return (1, -1)
        }
    }
}

enum GesturesPrefs {
    static let modifierKey = "gestures.modifier"
    static let delayKey = "gestures.delay"
    static let spotlightID = "com.swondi.cutout.addon.spotlight"

    static func action(for corner: Corner) -> CornerAction {
        CornerAction(rawValue: UserDefaults.standard.string(forKey: corner.key) ?? "") ?? .none
    }
    /// Seconds the pointer has to stay in the corner.
    static var delay: TimeInterval {
        switch UserDefaults.standard.string(forKey: delayKey) ?? "short" {
        case "instant": return 0
        case "medium": return 0.4
        case "long": return 0.7
        default: return 0.2
        }
    }
    static var modifier: NSEvent.ModifierFlags? {
        switch UserDefaults.standard.string(forKey: modifierKey) ?? "none" {
        case "command": return .command
        case "option": return .option
        case "control": return .control
        case "shift": return .shift
        default: return nil
        }
    }
}

@objc(CutoutGesturesAddon)
final class GesturesAddon: NSObject, CutoutAddon {
    private var host: CutoutAddonHost?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var poll: Timer?
    /// The corner the pointer is in, since when, and whether it has already fired for this visit.
    private var current: (corner: Corner, since: Date, fired: Bool)?

    /// How close to the corner counts as in it, in points.
    private let reach: CGFloat = 3

    func start(host: CutoutAddonHost) {
        self.host = host
        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: handler)
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
            handler(event)
            return event
        }
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        endVisit()
        host = nil
    }

    // MARK: Watching the pointer

    private func pointerMoved() {
        guard current == nil else { return }
        guard let corner = cornerUnderPointer(), GesturesPrefs.action(for: corner) != .none else { return }
        current = (corner, Date(), false)
        poll = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Runs while the pointer is in a corner: fires once after the pause, and lets go when it leaves.
    private func tick() {
        guard let visit = current else { return endVisit() }
        guard cornerUnderPointer() == visit.corner else { return endVisit() }
        guard !visit.fired, Date().timeIntervalSince(visit.since) >= GesturesPrefs.delay else { return }
        if let needed = GesturesPrefs.modifier, !NSEvent.modifierFlags.contains(needed) { return }
        current?.fired = true
        run(GesturesPrefs.action(for: visit.corner))
    }

    private func endVisit() {
        poll?.invalidate()
        poll = nil
        current = nil
    }

    /// The corner the pointer is in, if it is in one that nothing else continues past. Where two
    /// displays meet, the pointer can pass through, so that is not a corner.
    private func cornerUnderPointer() -> Corner? {
        let pointer = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let frame = screen.frame
            for corner in Corner.allCases {
                let spot = corner.point(on: frame)
                guard abs(pointer.x - spot.x) <= reach, abs(pointer.y - spot.y) <= reach else { continue }
                let out = corner.outward
                let beside = NSPoint(x: spot.x + out.dx * 6, y: spot.y)
                let above = NSPoint(x: spot.x, y: spot.y + out.dy * 6)
                let blocked = NSScreen.screens.contains { $0 != screen && ($0.frame.contains(beside) || $0.frame.contains(above)) }
                if !blocked { return corner }
            }
        }
        return nil
    }

    // MARK: Doing it

    private func run(_ action: CornerAction) {
        switch action {
        case .none:
            break
        case .spotlight:
            guard host?.isInstalled(addon: GesturesPrefs.spotlightID) == true else { return }
            host?.perform("toggle", inAddon: GesturesPrefs.spotlightID)
        case .missionControl:
            open(path: "/System/Applications/Mission Control.app")
        case .apps:
            // Launchpad up to macOS 15, Apps from macOS 26.
            if !open(bundleID: "com.apple.apps.launcher") { open(bundleID: "com.apple.launchpad.launcher") }
        case .screenSaver:
            open(path: "/System/Library/CoreServices/ScreenSaverEngine.app")
        case .displaySleep:
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            task.arguments = ["displaysleepnow"]
            try? task.run()
        }
    }

    @discardableResult
    private func open(bundleID: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    private func open(path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Settings

    func perform(action: String) {}

    func settingsState() -> [String: Any] {
        ["spotlightInstalled": host?.isInstalled(addon: GesturesPrefs.spotlightID) ?? false]
    }

    func settingsPage() -> [[String: Any]] {
        let actions = CornerAction.allCases.map { ["value": $0.rawValue, "title": $0.title] }
        return [
            [
                "title": "Hot Corners",
                "items": Corner.allCases.map { corner in
                    ["type": "choice", "key": corner.key, "title": corner.title, "default": "none", "options": actions] as [String: Any]
                } + [
                    ["type": "notice",
                     "text": "Cutout Spotlight isn't installed, so a corner set to it does nothing. Install it from Settings > Add-ons.",
                     "visibleWhen": [["key": "spotlightInstalled", "equals": false]]] as [String: Any]
                ],
                "footer": [
                    "Move the pointer into a corner of the screen and hold it there. Where two displays meet, the corner isn't used. If the same corner is also set in System Settings > Desktop & Dock > Hot Corners, both will happen."
                ]
            ],
            [
                "title": "Trigger",
                "items": [
                    ["type": "choice", "key": GesturesPrefs.delayKey, "title": "Hold For", "default": "short",
                     "options": [["value": "instant", "title": "No Delay"], ["value": "short", "title": "Short"],
                                 ["value": "medium", "title": "Medium"], ["value": "long", "title": "Long"]]],
                    ["type": "choice", "key": GesturesPrefs.modifierKey, "title": "Hold a Key", "default": "none",
                     "options": [["value": "none", "title": "None"], ["value": "command", "title": "⌘ Command"],
                                 ["value": "option", "title": "⌥ Option"], ["value": "control", "title": "⌃ Control"],
                                 ["value": "shift", "title": "⇧ Shift"]]]
                ],
                "footer": ["With a key chosen, the corner only works while that key is held, so it can't fire by accident."]
            ]
        ]
    }
}
