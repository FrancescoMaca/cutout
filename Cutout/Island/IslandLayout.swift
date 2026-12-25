import SwiftUI

/// What the hover preview has to show, which decides how big it is.
enum PeekContent: Equatable {
    case call
    case music
    case timer
    case status
}

/// The rows of the Music page. Its height is added up from these, so it ends just under the last
/// row whatever is showing.
enum MusicPageMetrics {
    static let topPadding: CGFloat = 2
    static let rowSpacing: CGFloat = 13
    /// The artwork ring is 48 points, which leaves the highlight some room around it.
    static let titleHeight: CGFloat = 60
    static let titleInset: CGFloat = 10
    static let progressHeight: CGFloat = 28
    static let controlsHeight: CGFloat = 38
    static let volumeHeight: CGFloat = 24
    static let volumeSpacing: CGFloat = 6

    /// The player's own volume sits above the Mac's when there is a player to give one to.
    static func volumeRowHeight(showsAppVolume: Bool) -> CGFloat {
        showsAppVolume ? volumeHeight * 2 + volumeSpacing : volumeHeight
    }

    /// Buttons and the slider carry some empty room inside their own frames and text carries
    /// little, so each needs a different amount here to look evenly spaced from the edge.
    static func bottomPadding(showsVolume: Bool, showsLyrics: Bool) -> CGFloat {
        if showsLyrics { return 8 }
        return showsVolume ? 10 : 6
    }

    static func height(showsVolume: Bool, showsAppVolume: Bool, showsLyrics: Bool) -> CGFloat {
        var rows = [titleHeight, progressHeight, controlsHeight]
        if showsVolume { rows.append(volumeRowHeight(showsAppVolume: showsAppVolume)) }
        if showsLyrics { rows.append(NotchLyricsLines.height) }
        return topPadding + rows.reduce(0, +) + rowSpacing * CGFloat(rows.count - 1)
            + bottomPadding(showsVolume: showsVolume, showsLyrics: showsLyrics)
    }
}

/// The parts of the Timer page, which its height is added up from.
enum TimerPageMetrics {
    static let topPadding: CGFloat = 6
    static let bottomPadding: CGFloat = 14
    static let spacing: CGFloat = 12
    static let switchHeight: CGFloat = 30
    static let presetSize: CGFloat = 46
    static let customHeight: CGFloat = 34
    static let presetSpacing: CGFloat = 10
    static let addHeight = presetSize + presetSpacing + customHeight
    static let hintHeight: CGFloat = 26
}

/// How a floating pill is sized, from its display's choices.
struct PillStyle: Equatable {
    var idle: DisplayIdle
    var dotSize: CGFloat
    var maxWidth: CGFloat
    var padding: CGFloat
    /// Wide enough for the widget shown while resting.
    var widgetWidth: CGFloat
}

/// Sizes and corner radii. The closed, track popup and HUD values match Notchly.
struct IslandLayout {
    /// The menu bar keeps this width on every page, so its icons stay put while the island resizes.
    static let headerWidth: CGFloat = 470
    static let tabBarHeight: CGFloat = 32
    static let previewHeight: CGFloat = 68
    /// The timers in the hover preview. Beyond this many, the list scrolls.
    static let peekTimerMaxRows = 3
    static let peekTimerRowHeight: CGFloat = 48
    static let peekTimerRowSpacing: CGFloat = 4
    /// The room under the closed island for two lines of lyrics.
    static let lyricsStripHeight: CGFloat = 46
    private static let lyricsStripWidth: CGFloat = 370
    static let prompterReadingSize = CGSize(width: 580, height: 350)
    /// Big enough for the largest page plus its shadow. Clicks pass through the empty parts.
    static let windowSize = CGSize(width: 820, height: 460)

    var mode: IslandMode
    let closedHeight: CGFloat
    let configuredWidth: CGFloat
    let idleWidth: CGFloat
    let idle: IdleArrangement
    let isHovered: Bool
    let showsVolumeSlider: Bool
    let showsAppVolume: Bool
    let tab: IslandTab
    let showsMirror: Bool
    let showsLyrics: Bool
    let showsLyricsStrip: Bool
    /// True when there are two lines to fit into the hover preview and the Music page.
    let hasLyricsLines: Bool
    /// False when the Music page has no song to show, only a message.
    let hasMusicPlayer: Bool
    let timerCount: Int
    /// Timers still counting or paused, which the hover preview lists.
    let activeTimerCount: Int
    /// The calls, timers and music going on. With more than one, the hover preview swaps between them.
    let peekActivities: [IdleArrangement.Activity]
    let peekContent: PeekContent
    /// Whether the call is a Discord channel with controls, which need more room.
    let discordCard: DiscordCardSize
    let isReadingPrompt: Bool
    /// The size an add-on's page asked for in place of its usual one.
    let addonPageSize: CGSize?
    let isTucked: Bool
    let hasHardwareNotch: Bool
    /// Set for a pill on a display without a notch, which is only as big as what it shows.
    let pill: PillStyle?
    let notchOverhang: CGFloat
    /// How many rows of files the Shelf page shows, from the settings.
    let shelfRowsSetting: Int
    /// A file tool at work, or done, which gets a bar of its own.
    let hasJobStrip: Bool
    /// A result being read on the Shelf page, which needs more room.
    let hasShelfReport: Bool

    private static let lyricsSize = CGSize(width: 520, height: 358)

    static let timerRowHeight: CGFloat = 46
    static let timerRowSpacing: CGFloat = 6

    /// Grows with each timer up to three rows. With more, part of the next one shows and the list
    /// scrolls.
    private static func timerHeight(rows: Int) -> CGFloat {
        // The space around the page, the Timer and Stopwatch switch and the controls for adding.
        let fixed = TimerPageMetrics.topPadding + TimerPageMetrics.switchHeight + TimerPageMetrics.spacing
            + TimerPageMetrics.addHeight + TimerPageMetrics.spacing + TimerPageMetrics.bottomPadding
        // The line that says what to do.
        guard rows > 0 else { return fixed + TimerPageMetrics.hintHeight }

        let shown = CGFloat(min(rows, 3))
        let height = fixed + shown * (timerRowHeight + timerRowSpacing) - timerRowSpacing
        return rows > 3 ? height + timerRowHeight / 2 : height
    }

    /// The same island, as it would be in another mode.
    func settled(as mode: IslandMode) -> IslandLayout {
        var copy = self
        copy.mode = mode
        return copy
    }

    var baseWidth: CGFloat {
        let width = min(max(configuredWidth, 280), 360)
        return pill == nil ? width : min(width, 300)
    }

    var usesIdleNotch: Bool {
        !isTucked && mode == .closed && idle.activities.isEmpty && !idle.hasItems && !idle.showsKeepAwake && !hasStrips
    }

    var hasLyricsStrip: Bool {
        showsLyricsStrip && mode == .closed && !isTucked
    }

    /// The bar of a file tool at work, under the closed island and the hover preview.
    var stripsHeight: CGFloat {
        hasJobStrip ? ShelfMetrics.jobHeight : 0
    }

    var hasStrips: Bool { stripsHeight > 0 }

    /// Only these two show the bar here. The open island puts it above its page.
    private var showsStrips: Bool { (mode == .closed || mode == .peek) && !isTucked && hasStrips }

    /// Width of the closed island's content. Chosen items, or activities sharing the island,
    /// widen it until they clear the notch. Lyrics need room to be read.
    var compactWidth: CGFloat {
        if let pill {
            // As wide as its content and no wider: the middle gap, and what each side needs.
            var width = idle.hasItems || !idle.activities.isEmpty || idle.showsKeepAwake
                ? min(idleWidth + 2 * (idle.sideWidth + pill.padding), pill.maxWidth)
                : pill.dotSize
            if hasStrips { width = max(width, ShelfMetrics.stripWidth) }
            return width
        }
        var width = baseWidth
        if idle.hasItems || idle.activities.count > 1 {
            // 12 points at the outer edge and 6 next to the notch, on both sides.
            width = max(baseWidth, idleWidth + 2 * (idle.sideWidth + 18))
        }
        if hasStrips { width = max(width, ShelfMetrics.stripWidth) }
        return showsLyricsStrip ? max(width, Self.lyricsStripWidth) : width
    }

    var closedSize: CGSize {
        if let pill, usesIdleNotch {
            let grow: CGFloat = isHovered ? 1.35 : 1
            let dot = pill.dotSize
            switch pill.idle {
            case .hidden: return .zero
            case .dot: return CGSize(width: dot * grow, height: dot * grow)
            case .pill: return CGSize(width: dot * 5 * grow, height: dot * 1.4 * grow)
            case .clock: return CGSize(width: 58 * grow, height: closedHeight * 0.8 * grow)
            case .widget: return CGSize(width: (pill.widgetWidth + 2 * pill.padding) * grow, height: closedHeight * 0.8 * grow)
            }
        }
        if usesIdleNotch {
            return CGSize(width: idleWidth + (isHovered ? 8 : 0), height: closedHeight)
        }
        return CGSize(width: compactWidth,
                      height: closedHeight + (hasLyricsStrip ? Self.lyricsStripHeight : 0) + (showsStrips ? stripsHeight : 0))
    }

    var previewSize: CGSize {
        CGSize(width: baseWidth, height: max(Self.previewHeight, closedHeight + 30))
    }

    /// Each page asks for the room it needs. The height excludes the notch row and the menu bar.
    var expandedContentSize: CGSize {
        switch tab {
        case .home: return showsMirror ? CGSize(width: 500, height: 312) : CGSize(width: 540, height: 214)
        case .music:
            if showsLyrics { return Self.lyricsSize }
            let height = hasMusicPlayer
                ? MusicPageMetrics.height(showsVolume: showsVolumeSlider, showsAppVolume: showsAppVolume,
                                          showsLyrics: hasLyricsLines)
                : 190
            return CGSize(width: 480, height: height)
        case .timer: return CGSize(width: 480, height: Self.timerHeight(rows: timerCount))
        case .shelf:
            let files = 52 + ShelfMetrics.pageFilesHeight(rows: shelfRowsSetting)
            return CGSize(width: 520, height: hasShelfReport ? 330 : max(188, files))
        case .prompter: return isReadingPrompt ? Self.prompterReadingSize : CGSize(width: 540, height: 270)
        case .settings: return CGSize(width: 500, height: 252)
        case .screenshots: return CGSize(width: 580, height: 188)
        case .weather: return CGSize(width: 500, height: 184)
        case .system: return CGSize(width: 480, height: 284)
        case .devices: return CGSize(width: 480, height: 258)
        case .actions: return CGSize(width: 540, height: 304)
        case .launch: return CGSize(width: 540, height: 250)
        case .customize: return CGSize(width: 480, height: 320)
        default: return addonPageSize ?? tab.addon?.size ?? CGSize(width: 480, height: 260)
        }
    }

    /// The height of the hover preview's timer list. Part of another row shows when there are
    /// more, as a sign that it scrolls.
    static func peekTimerListHeight(count: Int) -> CGFloat {
        let rows = CGFloat(min(max(count, 1), peekTimerMaxRows))
        let height = rows * peekTimerRowHeight + (rows - 1) * peekTimerRowSpacing
        return count > peekTimerMaxRows ? height + peekTimerRowHeight / 2 : height
    }

    /// The width the preview needs for whatever sits beside the notch, or 0 with nothing there.
    private var peekCornersWidth: CGFloat {
        guard peekActivities.count > 1 else { return 0 }
        let others = peekActivities.filter { $0 != .music }.map { $0.pairWidth }
        // With music, everything else can be on the left at once. A call and a timer alone
        // take a side each.
        let widest = peekActivities.contains(.music)
            ? others.reduce(0, +) + 8 * CGFloat(others.count - 1)
            : others.max() ?? 0
        return idleWidth + 2 * (widest + 18)
    }

    /// The hover preview, including the notch row above its content.
    var peekSize: CGSize {
        let musicWidth: CGFloat = hasLyricsLines ? Self.lyricsStripWidth : (pill == nil ? 330 : 300)
        // Whatever isn't in the middle sits beside the notch, so the preview has to clear it.
        // That room stays the same when they swap, so the edges don't move out from under
        // the pointer.
        let cornersWidth = peekCornersWidth

        var size: CGSize
        switch peekContent {
        case .music:
            let height = closedHeight + 102 + (hasLyricsLines ? Self.lyricsStripHeight : 0)
            size = CGSize(width: max(musicWidth, cornersWidth), height: height)
        case .timer:
            let height = closedHeight + 12 + Self.peekTimerListHeight(count: activeTimerCount)
            size = CGSize(width: max(340, cornersWidth), height: height)
        case .call:
            if discordCard != .none {
                size = CGSize(width: max(DiscordCardMetrics.width, cornersWidth),
                              height: closedHeight + DiscordCardMetrics.height(discordCard))
            } else {
                size = CGSize(width: max(340, cornersWidth), height: closedHeight + 70)
            }
        case .status: size = CGSize(width: 340, height: closedHeight + 62)
        }
        // A job's bar stays under whatever the preview shows.
        if showsStrips {
            size.height += stripsHeight
            size.width = max(size.width, ShelfMetrics.stripWidth)
        }
        return size
    }

    /// The hover preview without the files and job bar under it.
    var peekContentSize: CGSize {
        CGSize(width: size.width, height: size.height - (showsStrips ? stripsHeight : 0))
    }

    /// Inside the real notch, ears included, where nothing drawn can be seen.
    /// A screen without one has nowhere to hide it, so it flattens into the top edge.
    private var tuckedSize: CGSize {
        guard hasHardwareNotch else { return CGSize(width: idleWidth * 0.5, height: 0) }
        return CGSize(width: idleWidth - 2 * (notchOverhang + cornerRadius),
                      height: closedHeight - notchOverhang - 2)
    }

    var size: CGSize {
        if isTucked { return tuckedSize }
        var size = naturalSize
        // Opening from a wide closed island must not pull the edges out from under the pointer.
        if mode == .expanded || mode == .peek {
            size.width = max(size.width, compactWidth)
        }
        return size
    }

    private var naturalSize: CGSize {
        switch mode {
        case .closed:
            return closedSize
        case .expanded:
            return CGSize(
                width: expandedContentSize.width,
                height: closedHeight + Self.tabBarHeight + expandedContentSize.height
                    + (hasJobStrip && !isTucked ? ShelfMetrics.jobHeight : 0)
            )
        case .peek:
            return peekSize
        case .notification(let notification):
            // Room for a row of buttons when it has any.
            let hasButtons = notification.actions.contains { !$0.isDismissal }
            return CGSize(width: 400, height: closedHeight + 70 + (hasButtons ? 38 : 0))
        case .device(let device):
            // Earbuds have three batteries, which get a row of their own.
            return CGSize(width: 400, height: closedHeight + (device.levels.count > 1 ? 112 : 70))
        case .addonToast(let key):
            let size = AddonToastSizes.sizes[key] ?? CGSize(width: 420, height: 82)
            return CGSize(width: size.width, height: closedHeight + size.height)
        case .charging:
            return CGSize(width: max(280, baseWidth - 38), height: closedHeight)
        case .pinch:
            // Never narrower than the real notch, or its edges show during the squeeze.
            return CGSize(width: max(baseWidth * 0.5, idleWidth + 16), height: closedHeight)
        case .hud, .networkClosed:
            return CGSize(width: baseWidth, height: closedHeight)
        case .musicPreview, .networkOpen, .agent, .screenshot, .timerDone:
            return previewSize
        }
    }

    var cornerRadius: CGFloat {
        if isTucked { return 8 }
        if hasLyricsStrip || (mode == .closed && showsStrips) { return 20 }
        // The empty island over a real notch keeps to the notch's own tight corners. Anything
        // that can be seen gets a rounder curve.
        if usesIdleNotch && hasHardwareNotch { return 8 }
        switch mode {
        case .closed, .pinch, .hud, .networkClosed, .charging: return 12
        case .musicPreview, .networkOpen, .agent, .screenshot, .timerDone: return 24
        case .peek: return 24
        case .notification, .device, .addonToast: return 28
        case .expanded: return 32
        }
    }

    var hoverScale: CGFloat {
        guard isHovered, !isTucked, !usesIdleNotch else { return 1.0 }

        switch mode {
        case .closed, .charging: return 1.02
        case .expanded, .peek: return 1.008
        case .pinch, .networkClosed: return 1.0
        case .hud, .musicPreview, .networkOpen, .agent, .device, .screenshot, .timerDone, .notification, .addonToast: return 1.01
        }
    }
}
