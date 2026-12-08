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
    /// Something that looked private was copied, and the settings say not to keep it.
    case clipboardNotSaved

    var isToast: Bool {
        switch self {
        case .device, .screenshot, .timerDone, .notification, .clipboardNotSaved: return true
        default: return false
        }
    }
}

/// Every page the expanded island can show. Which ones sit in the menu bar is up to the user.
enum IslandTab: String, CaseIterable, Identifiable {
    case home
    case music
    case timer
    case shelf
    case clipboard
    case passwords
    case prompter
    case settings
    case screenshots
    case weather
    case system
    case devices
    case actions
    case launch
    /// Always last in the menu, so every other page stays reachable.
    case customize

    static let defaultMenu: [IslandTab] = [.home, .music, .shelf, .clipboard, .settings]
    static let menuLimit = 8

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .music: return "Music"
        case .timer: return "Timer"
        case .shelf: return "Shelf"
        case .clipboard: return "Clipboard"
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
        }
    }

    var symbolName: String {
        switch self {
        case .home: return "house.fill"
        case .music: return "music.note"
        case .timer: return "timer"
        case .shelf: return "tray.full.fill"
        case .clipboard: return "doc.on.clipboard.fill"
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
        }
    }
}
