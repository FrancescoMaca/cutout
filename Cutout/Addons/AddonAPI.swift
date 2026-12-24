//
//  AddonAPI.swift
//  Cutout
//
//  What an add-on and Cutout say to each other. This one file is compiled into the app and into
//  every add-on, so the two sides agree. Only Objective-C types cross over (protocols, strings,
//  numbers, arrays, dictionaries, AppKit): Swift types from one side aren't the same as the other
//  side's copy of them.
//
//  An add-on is a bundle named *.cutoutaddon with a principal class that conforms to `CutoutAddon`.
//  The settings it shows are described as data (see `AddonSettingsSchema`), and Cutout draws them, so
//  they look like the rest of Settings and disappear with the add-on.
//

import AppKit

enum AddonAPI {
    /// Raised when the two sides can no longer talk to each other. An add-on built for another
    /// number is not loaded.
    static let version = 1
    static let bundleExtension = "cutoutaddon"
}

/// What Cutout offers an add-on.
@objc(CutoutAddonHost)
protocol CutoutAddonHost: NSObjectProtocol {
    /// The screen the island is on.
    func islandScreen() -> NSScreen?
    /// Lets a window sit above the island, in the island's own space.
    func pinToIslandSpace(_ window: NSWindow)
    func log(_ message: String)
}

/// The class an add-on's bundle names as its principal class.
@objc(CutoutAddon)
protocol CutoutAddon: NSObjectProtocol {
    /// Cutout is running with the add-on installed. Start doing whatever it does.
    func start(host: CutoutAddonHost)
    /// The add-on is being removed or Cutout is quitting. Give back anything taken, such as shortcuts.
    func stop()
    /// The page for this add-on in Settings, as `AddonSettingsSchema` describes. Called once.
    func settingsPage() -> [[String: Any]]
    /// Values that rows' conditions may look at, besides the saved settings. Asked for whenever the
    /// page is showing and a setting changes.
    func settingsState() -> [String: Any]
    /// A button of the settings page, or a command from elsewhere in Cutout, such as "toggle".
    func perform(action: String)
    /// The add-on is being removed for good, not just stopped: undo anything left changed.
    @objc optional func uninstall()
}

/// How an add-on describes its settings page. A page is an array of sections:
///
///     ["title": "Appearance", "footer": ["…"], "items": [item, …]]
///
/// Items have a "type", and the saved setting they edit is named by "key" (in the standard defaults):
///
///     toggle   key, title, detail?, default (Bool)
///     choice   key, title, options: [["value": String, "title": String]], default (String)
///     slider   key, title, min, max, step, default (Double), format? ("percent")
///     button   title, detail?, label, action
///     notice   text
///
/// Any item may carry "visibleWhen" and "enabledWhen": an array of conditions that all have to hold.
/// A condition is ["key": String] plus "equals", "notEquals" (a value) or "in" (an array). Keys are
/// looked up in `settingsState()` first, then in the saved settings.
enum AddonSettingsSchema {
    static func holds(_ conditions: Any?, in values: (String) -> Any?) -> Bool {
        guard let list = conditions as? [[String: Any]] else { return true }
        return list.allSatisfy { condition in
            guard let key = condition["key"] as? String else { return true }
            let value = values(key)
            if let expected = condition["equals"] { return same(value, expected) }
            if let rejected = condition["notEquals"] { return !same(value, rejected) }
            if let choices = condition["in"] as? [Any] { return choices.contains { same(value, $0) } }
            return true
        }
    }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        if let a = a as? Bool, let b = b as? Bool { return a == b }
        return "\(a)" == "\(b)"
    }
}
