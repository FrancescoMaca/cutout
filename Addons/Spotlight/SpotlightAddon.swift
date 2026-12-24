//
//  SpotlightAddon.swift
//  Cutout
//
//  The Spotlight add-on's way in: what Cutout loads, the settings it keeps, and the page it adds to
//  Settings. Without this add-on installed, Cutout leaves ⌘Space to macOS and shows none of this.
//

import AppKit
import Combine
import Carbon.HIToolbox

/// What handles ⌘Space.
enum SpotlightMode: String, CaseIterable, Identifiable {
    /// Cutout's own search.
    case on
    /// The Mac's Spotlight, left alone.
    case native
    /// Nothing is bound to ⌘Space.
    case disabled

    var id: String { rawValue }
    var title: String {
        switch self {
        case .on: return "On"
        case .native: return "Native"
        case .disabled: return "Disabled"
        }
    }
}

/// The settings, kept under the keys they always had so that an upgrade keeps the choices made.
enum SpotlightPrefs {
    private static var defaults: UserDefaults { .standard }

    static var mode: SpotlightMode { SpotlightMode(rawValue: defaults.string(forKey: "spotlightMode") ?? "") ?? .native }
    static var look: SpotlightLook { SpotlightLook(rawValue: defaults.string(forKey: "spotlightLook") ?? "") ?? .island }
    static var clarity: Double { defaults.object(forKey: "spotlightClarity") as? Double ?? 0.6 }
    static var phoneApps: Bool { defaults.object(forKey: "spotlightPhoneApps") as? Bool ?? true }
    static var webEngine: WebSearchEngine { WebSearchEngine(rawValue: defaults.string(forKey: "spotlightWebEngine") ?? "") ?? .google }
    /// The island's own look, which the search follows in its default look.
    static var islandTheme: IslandTheme { .background(named: defaults.string(forKey: "islandTheme") ?? "") }
    static var glassClarity: Double { defaults.object(forKey: "glassClarity") as? Double ?? 0.6 }

    /// The mode now, and again whenever it changes.
    static var modes: AnyPublisher<SpotlightMode, Never> {
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in mode }
            .prepend(mode)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
}

/// The search's window. Borderless, and it takes the keyboard without bringing Cutout forward.
final class SpotlightPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Cutout has no Edit menu, so the usual editing shortcuts are passed to the text field here.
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
            if let action, firstResponder?.tryToPerform(action, with: nil) == true { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// AppKit normally pushes windows below the menu bar. This one belongs on top of it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@objc(CutoutSpotlightAddon)
final class SpotlightAddon: NSObject, CutoutAddon {
    private var controller: SpotlightController?

    func start(host: CutoutAddonHost) {
        let controller = SpotlightController(host: host)
        self.controller = controller
        controller.start()
    }

    func stop() {
        controller?.stop()
        controller = nil
    }

    func uninstall() {
        // Even if Disabled was chosen: with the add-on gone nothing could turn the shortcut back on.
        SpotlightShortcut.restoreNative()
        RecentItems.clear()
    }

    func perform(action: String) {
        switch action {
        case "toggle": controller?.toggle()
        case "clearRecents": RecentItems.clear()
        case "openKeyboardSettings": SpotlightShortcut.openKeyboardSettings()
        default: break
        }
    }

    func settingsState() -> [String: Any] {
        ["nativeShortcutOn": SpotlightShortcut.isNativeEnabled]
    }

    func settingsPage() -> [[String: Any]] {
        let modeIsOn: [[String: Any]] = [["key": "spotlightMode", "equals": "on"]]
        let looks = SpotlightLook.allCases.filter { $0 != .liquid || SpotlightLook.liquidAvailable }

        return [
            [
                "items": [
                    ["type": "choice", "key": "spotlightMode", "title": "Spotlight", "default": "native",
                     "options": SpotlightMode.allCases.map { ["value": $0.rawValue, "title": $0.title] }],
                    ["type": "notice",
                     "text": "macOS still has ⌘Space for its own Spotlight. Turn off “Show Spotlight search” in System Settings > Keyboard > Keyboard Shortcuts > Spotlight.",
                     "visibleWhen": [["key": "spotlightMode", "notEquals": "native"],
                                     ["key": "nativeShortcutOn", "equals": true]]],
                    ["type": "button", "title": "Keyboard Shortcuts", "label": "Open Settings…",
                     "action": "openKeyboardSettings",
                     "visibleWhen": [["key": "spotlightMode", "notEquals": "native"],
                                     ["key": "nativeShortcutOn", "equals": true]]]
                ],
                "footer": [
                    "On opens Cutout's search with ⌘Space. Native leaves it to macOS. Disabled leaves ⌘Space unused.",
                    "While it is on, Cutout turns off the shortcut of macOS's Spotlight, and turns it back on when you choose Native, remove this add-on or quit Cutout. Disabled keeps it off."
                ]
            ],
            [
                "title": "Appearance",
                "items": [
                    ["type": "choice", "key": "spotlightLook", "title": "Background", "default": "island",
                     "options": looks.map { ["value": $0.rawValue, "title": $0.title] }],
                    ["type": "slider", "key": "spotlightClarity", "title": "Transparency",
                     "min": 0.0, "max": 1.0, "step": 0.01, "default": 0.6, "format": "percent",
                     "visibleWhen": [["key": "spotlightLook", "in": ["tinted", "frosted"]]]]
                ],
                "footer": [
                    "Liquid is Apple's clear glass, which bends what is behind it (macOS 26 or later). Glass and Frosted let what is behind show through. Opaque is solid black. Like Island uses the island's background and transparency."
                ]
            ],
            [
                "items": [
                    ["type": "toggle", "key": "spotlightPhoneApps", "title": "Include iPhone Apps", "default": true,
                     "enabledWhen": modeIsOn],
                    ["type": "choice", "key": "spotlightWebEngine", "title": "Web Search",
                     "default": WebSearchEngine.google.rawValue,
                     "options": WebSearchEngine.allCases.map { ["value": $0.rawValue, "title": $0.title] },
                     "enabledWhen": modeIsOn],
                    ["type": "button", "title": "Recent Items", "label": "Clear", "action": "clearRecents"]
                ],
                "footer": [
                    "Apps on this Mac come first, then files, then iPhone apps. Mac apps and files are searched on this Mac only. iPhone apps are looked up in the App Store, which sends what you type to Apple.",
                    "Start with a word and a colon to search one thing: app: file: folder: video: audio: image: doc: pdf: ios: web: calc:",
                    "Maths works without a prefix: sqrt(10)+4^5. Equations too: 5x+32=49x^2, x= gives x, and Tab writes it in. calc: allows anything, such as x+y=10, x-y=2."
                ]
            ]
        ]
    }
}
