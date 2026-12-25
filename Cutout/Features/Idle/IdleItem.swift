import Foundation
import CoreGraphics

/// Something that can stay on the closed island all the time.
enum IdleItem: String, CaseIterable, Identifiable {
    case battery
    case clock
    case date
    case weather
    case event
    case cpu
    case memory
    case download

    /// Limits for one side of the notch, so the island never outgrows its window.
    static let maxPerSide = 3
    static let maxSideWidth: CGFloat = 200
    static let spacing: CGFloat = 10

    var id: String { rawValue }

    var title: String {
        switch self {
        case .battery: return "Battery"
        case .clock: return "Time"
        case .date: return "Date"
        case .weather: return "Weather"
        case .event: return "Next event"
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .download: return "Download speed"
        }
    }

    var symbolName: String {
        switch self {
        case .battery: return "battery.75"
        case .clock: return "clock.fill"
        case .date: return "calendar.circle.fill"
        case .weather: return "cloud.sun.fill"
        case .event: return "calendar"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .download: return "arrow.down.circle.fill"
        }
    }

    /// Room set aside on the island. Generous enough for the longest value.
    var width: CGFloat {
        switch self {
        case .battery: return 54
        case .clock: return 62
        case .date: return 50
        case .weather: return 52
        case .event: return 82
        case .cpu: return 54
        case .memory: return 54
        case .download: return 76
        }
    }

    var needsSystemSampling: Bool {
        self == .cpu || self == .memory || self == .download
    }

    static func width(of items: [IdleItem]) -> CGFloat {
        items.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(items.count - 1, 0))
    }
}

enum IdleSide: String, CaseIterable, Identifiable {
    case off
    case left
    case right

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .left: return "Left"
        case .right: return "Right"
        }
    }
}

/// What the closed island has to fit, which decides how wide it is.
struct IdleArrangement: Equatable {
    /// Something going on right now. They're listed from the most important down.
    enum Activity: Equatable {
        case call
        case timer
        case music

        static let pairSpacing: CGFloat = 6

        /// How a display's settings name it.
        var key: String {
            switch self {
            case .call: return "call"
            case .timer: return "timer"
            case .music: return "music"
            }
        }

        var iconWidth: CGFloat {
            switch self {
            case .call: return 20
            // Room for the symbol and, with several timers going, their count.
            case .timer: return 28
            case .music: return 26
            }
        }

        /// Room for the call length, the clock or the music bars.
        var detailWidth: CGFloat {
            switch self {
            // Shortened to something like "59m".
            case .call: return 30
            case .timer: return 52
            case .music: return 36
            }
        }

        /// The icon and its detail kept together, for when the island is shared.
        var pairWidth: CGFloat { iconWidth + Self.pairSpacing + detailWidth }
    }

    static let maxActivities = 3
    /// The widest one side can get before the island outgrows its window.
    static let maxTotalSideWidth: CGFloat = 262

    var left: [IdleItem] = []
    var right: [IdleItem] = []
    var activities: [Activity] = []
    var showsKeepAwake = false

    var hasItems: Bool { !left.isEmpty || !right.isEmpty }

    /// A lone activity spans the island: its icon on the left, its detail on the right.
    var soloActivity: Activity? { activities.count == 1 ? activities.first : nil }

    /// The activities with something to draw on this side. A lone one has a part on both.
    func slots(on side: IdleSide) -> [Activity] {
        guard side != .off else { return [] }
        if let soloActivity { return [soloActivity] }
        return pairs(on: side)
    }

    /// With several activities, each stays in one piece. The first goes left of the notch and the
    /// second right. A third joins the narrower of those two, next to the notch.
    func pairs(on side: IdleSide) -> [Activity] {
        guard activities.count > 1, side != .off else { return [] }
        var leading = [activities[0]]
        var trailing = [activities[1]]
        if activities.count > 2 {
            if activities[0].pairWidth <= activities[1].pairWidth {
                leading.append(activities[2])
            } else {
                trailing.insert(activities[2], at: 0)
            }
        }
        return side == .left ? leading : trailing
    }

    /// Width one side needs. Both sides get the wider one's, so the notch stays centered.
    var sideWidth: CGFloat {
        max(width(of: .left), width(of: .right))
    }

    private func width(of side: IdleSide) -> CGFloat {
        var widths = pairs(on: side).map { $0.pairWidth }
        if let solo = soloActivity {
            widths.append(side == .left ? solo.iconWidth : solo.detailWidth)
        }
        if side == .left && showsKeepAwake { widths.append(18) }
        let items = side == .left ? left : right
        if !items.isEmpty { widths.append(IdleItem.width(of: items)) }
        return widths.reduce(0, +) + IdleItem.spacing * CGFloat(max(widths.count - 1, 0))
    }

    /// Several activities leave less room, so items nearest the notch are left out until it all fits.
    func fitted() -> IdleArrangement {
        var result = self
        while !result.left.isEmpty && result.width(of: .left) > Self.maxTotalSideWidth {
            result.left.removeLast()
        }
        while !result.right.isEmpty && result.width(of: .right) > Self.maxTotalSideWidth {
            result.right.removeFirst()
        }
        return result
    }
}
