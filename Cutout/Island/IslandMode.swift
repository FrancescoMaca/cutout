import Foundation

enum StatusHUDKind: Equatable {
    case volume
    case brightness
    case focus(isActive: Bool)
}

/// Everything the island can be showing. Exactly one is active at a time.
enum IslandMode: Equatable {
    case closed
    case expanded
    /// The small preview shown while the pointer rests on the closed island.
    case peek
    case musicPreview
    case charging
    /// The half-width "pinch" that bridges the compact island and a status HUD.
    case pinch
    case hud(StatusHUDKind)
    case networkClosed
    case networkOpen
    case agent
    case device(BluetoothDeviceInfo)
    case screenshot(ScreenshotItem)
    case timerDone
    case notification(IslandNotification)
    /// A notice from an add-on, by the key of its toast contribution.
    case addonToast(String)

    var isToast: Bool {
        switch self {
        case .device, .screenshot, .timerDone, .notification, .addonToast: return true
        default: return false
        }
    }
}

/// The room each add-on's toast needs below the notch row. Kept up to date by the add-on manager.
enum AddonToastSizes {
    static var sizes: [String: CGSize] = [:]
}

/// A page that an installed add-on adds to the island.
struct AddonTab: Equatable {
    let id: String
    let title: String
    let symbolName: String
    /// The room the page needs below the notch row and the menu bar.
    let size: CGSize
}

/// Every page the expanded island can show: the ones built in, and those that installed add-ons
/// bring. Which ones sit in the menu bar is up to the user.
struct IslandTab: Hashable, Identifiable {
    let rawValue: String

    var id: String { rawValue }

    private init(_ rawValue: String) { self.rawValue = rawValue }

    static let home = IslandTab("home")
    static let music = IslandTab("music")
    static let timer = IslandTab("timer")
    static let shelf = IslandTab("shelf")
    /// Brought by the Clipboard add-on, which keeps this name for it.
    static let clipboard = IslandTab("clipboard")
    static let passwords = IslandTab("passwords")
    static let prompter = IslandTab("prompter")
    static let settings = IslandTab("settings")
    static let screenshots = IslandTab("screenshots")
    static let weather = IslandTab("weather")
    static let system = IslandTab("system")
    static let devices = IslandTab("devices")
    static let actions = IslandTab("actions")
    static let launch = IslandTab("launch")
    /// Always last in the menu, so every other page stays reachable.
    static let customize = IslandTab("customize")

    private static let builtIn: [IslandTab] = [
        .home, .music, .timer, .shelf, .passwords, .prompter, .settings, .screenshots,
        .weather, .system, .devices, .actions, .launch, .customize
    ]

    /// What the installed add-ons add. Kept up to date by the add-on manager.
    static var addonTabs: [AddonTab] = []

    static let defaultMenu: [IslandTab] = [.home, .music, .shelf, .clipboard, .settings]
    static let menuLimit = 8

    /// Nil for a page that doesn't exist, such as one whose add-on isn't installed.
    init?(rawValue: String) {
        guard Self.builtIn.contains(where: { $0.rawValue == rawValue })
                || Self.addonTabs.contains(where: { $0.id == rawValue }) else { return nil }
        self.rawValue = rawValue
    }

    /// Every page, the built-in ones first.
    static var allCases: [IslandTab] {
        builtIn + addonTabs.map { IslandTab($0.id) }
    }

    /// The page's description if an add-on brought it.
    var addon: AddonTab? { Self.addonTabs.first { $0.id == rawValue } }

    var title: String {
        switch self {
        case .home: return "Home"
        case .music: return "Music"
        case .timer: return "Timer"
        case .shelf: return "Shelf"
        case .passwords: return "Passwords"
        case .prompter: return "Prompter"
        case .settings: return "Settings"
        case .screenshots: return "Screenshots"
        case .weather: return "Weather"
        case .system: return "System"
        case .devices: return "Bluetooth"
        case .actions: return "Quick actions"
        case .launch: return "Quick launch"
        case .customize: return "Customize menu"
        default: return addon?.title ?? rawValue
        }
    }

    var symbolName: String {
        switch self {
        case .home: return "house.fill"
        case .music: return "music.note"
        case .timer: return "timer"
        case .shelf: return "tray.full.fill"
        case .passwords: return "key.fill"
        case .prompter: return "text.alignleft"
        case .settings: return "gearshape.fill"
        case .screenshots: return "camera.viewfinder"
        case .weather: return "cloud.sun.fill"
        case .system: return "gauge.with.dots.needle.67percent"
        case .devices: return "headphones"
        case .actions: return "bolt.fill"
        case .launch: return "square.grid.3x3.fill"
        case .customize: return "square.grid.2x2.fill"
        default: return addon?.symbolName ?? "puzzlepiece.extension.fill"
        }
    }
}
