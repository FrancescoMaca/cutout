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
    /// Keeps the island from closing, for as long as a drag or a text entry goes on.
    func holdIslandOpen()
    /// Lets the island close again.
    func releaseIslandHold()
    /// Shows one of the add-on's "toast" views under the notch for a few seconds.
    func showToast(_ id: String)
    /// Opens this add-on's page in Settings.
    func openSettings()
    /// Opens the island on this add-on's page (its first "tab" contribution).
    func openIslandPage()
    /// Makes the island's page bigger or smaller than the add-on named for it, with the island's own animation.
    /// It goes back to the named size by itself when the island closes or moves to another page.
    func setIslandPageSize(width: Double, height: Double)
    func resetIslandPageSize()
    /// Whether another add-on is installed and running, by its bundle identifier.
    func isInstalled(addon id: String) -> Bool
    /// Asks another add-on to do something it offers through `perform(action:)`, such as "toggle".
    func perform(_ action: String, inAddon id: String)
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
    /// Asked before removing: if the add-on keeps something of the person's that would be left
    /// behind (saved passwords), a sentence saying so. Nil when there is nothing to ask about.
    @objc optional func removalPrompt() -> String?
    /// The person chose to delete what `removalPrompt` described, along with the add-on.
    @objc optional func eraseData()
    /// The island closed or left this add-on's page, so a size it asked for no longer applies.
    @objc optional func islandPageDidReset()
    /// What the add-on adds to the island, as `AddonContribution` describes. Called once.
    @objc optional func contributions() -> [[String: Any]]
    /// The SwiftUI view (an `AnyView`) for one of its contributions, by id. It is asked for again
    /// whenever the place that shows it redraws, so it should be cheap to make: keep state in
    /// objects the add-on owns, not in the view.
    @objc optional func view(for id: String) -> Any?
    /// The same for a slot that is placed in a particular context, such as the player on screen.
    /// What the context holds is described with the slot.
    @objc optional func view(for id: String, context: [String: Any]) -> Any?
}

/// What an add-on can put in the island. A contribution is a dictionary with a "slot", an "id" that
/// the add-on will be asked for a view by, and what that slot needs:
///
///     tab              title, symbol, width, height   a page of its own, which the user can put in the menu
///     system.page      title                          another page beside Monitor on the System page
///     system.controls  page                           what sits at the top right of that page
///     system.status    -                              a note at the top right while Monitor shows
///     system.cooling   -                              beside the temperatures in the cooling card
///     toast            width, height                  a notice under the notch, shown with `showToast`. Clicking it opens the add-on's settings.
///     menu.item        title                          a line in Cutout's menu bar menu. Ask `settingsState()` for "menu.<id>.checked" and "menu.<id>.hidden"; a click calls `perform(action: "menu.<id>")`.
///     quick.toggle     title, symbol                  a switch on the island's Settings page. State and action work as for menu items, with "quick.<id>.on" and "quick.<id>.hidden".
///
/// Without the add-on none of these exist, and the places that would show them don't either.
enum AddonContribution {
    static let tab = "tab"
    static let systemPage = "system.page"
    static let systemControls = "system.controls"
    static let systemStatus = "system.status"
    static let systemCooling = "system.cooling"
    static let toast = "toast"
    static let menuItem = "menu.item"
    static let quickToggle = "quick.toggle"
    /// A row under the music page's volume slider for the player on screen.
    /// Context: "player" (String), "playerName" (String), "icon" (NSImage?), "tint" (Color).
    static let musicVolume = "music.volume"
    /// Menu items in the music page's output menu for the player on screen.
    /// Context: "player", "playerName", and "devices" ([[String: String]] with uid, name).
    static let musicOutput = "music.output"
}

/// How an add-on describes its settings page. A page is an array of sections:
///
///     ["title": "Appearance", "footer": ["…"], "items": [item, …]]
///
/// Items have a "type", and the saved setting they edit is named by "key" (in the standard defaults):
///
///     toggle   key, title, detail?, default (Bool)
///     info     title, detail, symbol?, buttons?       a row about something that changes. Text may hold {name}, which is replaced by that value of `settingsState()`.
///     choice   key, title, options: [["value": String, "title": String]], default (String), style? ("menu")
///     slider   key, title, min, max, step, default (Double), format? ("percent")
///     stepper  key, title, min, max, step, default (Int), unit? ("Items")
///     button   title, detail?, label, action, confirmLabel?   a button that asks to be pressed twice when it has a confirmLabel
///     (an "info" row's buttons: [["label", "action", "confirmLabel"?, "destructive"?, "visibleWhen"?]])
///     notice   text
///
/// Sections may carry "enabledWhen" too. Any item may carry "visibleWhen" and "enabledWhen": an array of conditions that all have to hold.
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
