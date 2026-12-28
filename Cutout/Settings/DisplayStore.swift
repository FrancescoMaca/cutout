//
//  DisplayStore.swift
//  Cutout
//
//  What is known about each connected display, and what the person chose for each. The choices are
//  kept by the display's own identifier, so they are still there after it is unplugged, plugged
//  in again, or the Mac restarts.
//

import AppKit
import Combine

/// How a display's island rests when nothing is going on.
enum DisplayIdle: String, Codable, CaseIterable, Identifiable {
    case hidden
    case dot
    case pill
    case clock
    case widget

    var id: String { rawValue }
    var title: String {
        switch self {
        case .hidden: return "Hidden"
        case .dot: return "Tiny Dot"
        case .pill: return "Minimal Pill"
        case .clock: return "Clock"
        case .widget: return "Widget"
        }
    }
}

/// Where live activities show when there are several displays.
enum ActivityRouting: String, CaseIterable, Identifiable {
    /// On the display the pointer is on.
    case follow
    /// On the Mac's main display, wherever the pointer is.
    case primary
    /// On every display at once.
    case all
    /// On the displays that each one allows.
    case perDisplay

    var id: String { rawValue }
    var title: String {
        switch self {
        case .follow: return "Follow the Pointer"
        case .primary: return "Main Display Only"
        case .all: return "All Displays"
        case .perDisplay: return "Each Display Decides"
        }
    }
    var detail: String {
        switch self {
        case .follow: return "Live activities move to the display you are using. The others go back to resting."
        case .primary: return "Live activities stay on the Mac's main display."
        case .all: return "Every display shows them. This overrides each display's own choices without changing them."
        case .perDisplay: return "A display shows live activities if its own settings allow them."
        }
    }
}

/// One display's choices. Sizes are in points.
struct DisplayPrefs: Codable, Equatable {
    // Resting
    var idle: DisplayIdle = .dot
    var idleWidget: String = IdleItem.clock.rawValue

    // Size and place
    var dotSize: Double = 10
    var pillHeight: Double = 28
    var maxPillWidth: Double = 220
    /// 0 rounds it all the way.
    var cornerRadius: Double = 0
    var padding: Double = 16
    var topOffset: Double = 6

    // Live activities
    var showsActivities = true
    /// Allowed activities, most important first.
    var activities: [String] = ["call", "timer", "music"]
    var hoverPreview = true

    // Interaction
    var expandOnHover = false
    var expandOnClick = true
    var hoverDelay: Double = 0.26
    var collapseDelay: Double = 0.2
    var animationSpeed: Double = 1

    static let activityNames: [(id: String, title: String)] = [
        ("call", "Calls"), ("timer", "Timers"), ("music", "Music")
    ]
}

struct DisplayInfo: Identifiable, Equatable {
    let id: CGDirectDisplayID
    /// Stays the same for a display across restarts and replugging.
    let uuid: String
    let name: String
    let isBuiltIn: Bool
    let hasNotch: Bool
    /// The Mac's main display, where the menu bar is.
    let isMain: Bool
    /// Where it sits on the desk, in the Mac's shared coordinates.
    let frame: CGRect
}

@MainActor
final class DisplayStore: ObservableObject {
    @Published private(set) var displays: [DisplayInfo] = []
    @Published private(set) var prefs: [String: DisplayPrefs] = [:]
    /// The display the notch-style island hangs from. The others get a pill.
    @Published var islandDisplay: CGDirectDisplayID?

    private static let key = "displayPrefs"
    private let defaults = UserDefaults.standard

    init() {
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([String: DisplayPrefs].self, from: data) {
            prefs = saved
        }
        refresh()
    }

    func refresh() {
        let found = NSScreen.screens.enumerated().compactMap { index, screen -> DisplayInfo? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = CGDirectDisplayID(number.uint32Value)
            return DisplayInfo(
                id: id, uuid: Self.uuid(of: id), name: screen.localizedName,
                isBuiltIn: CGDisplayIsBuiltin(id) != 0, hasNotch: screen.safeAreaInsets.top > 0,
                isMain: index == 0, frame: screen.frame)
        }
        if found != displays { displays = found }
    }

    nonisolated static func uuid(of id: CGDirectDisplayID) -> String {
        guard let unmanaged = CGDisplayCreateUUIDFromDisplayID(id) else { return "display-\(id)" }
        let uuid = unmanaged.takeRetainedValue()
        return CFUUIDCreateString(nil, uuid) as String
    }

    func prefs(for uuid: String) -> DisplayPrefs { prefs[uuid] ?? DisplayPrefs() }

    func prefs(forDisplay id: CGDirectDisplayID) -> DisplayPrefs {
        prefs(for: displays.first { $0.id == id }?.uuid ?? Self.uuid(of: id))
    }

    func update(_ uuid: String, _ change: (inout DisplayPrefs) -> Void) {
        var value = prefs(for: uuid)
        change(&value)
        set(value, for: uuid)
    }

    func reset(_ uuid: String) {
        prefs[uuid] = nil
        save()
    }

    func applyToAll(from uuid: String) {
        let source = prefs(for: uuid)
        for display in displays { prefs[display.uuid] = source }
        save()
    }

    private func set(_ value: DisplayPrefs, for uuid: String) {
        guard prefs[uuid] != value else { return }
        prefs[uuid] = value
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(prefs), forKey: Self.key)
    }
}
