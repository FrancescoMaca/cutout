import SwiftUI
import AppKit
import Combine

struct ExpandedIslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var settings: SettingsManager
    @ObservedObject var fileJobs: FileJobCenter
    @ObservedObject var addons: AddonManager
    let layout: IslandLayout

    @Namespace private var tabSelection
    /// The menu button under the pointer, which shows its name.
    @State private var hoveredTab: IslandTab?

    init(model: IslandModel, layout: IslandLayout) {
        self.model = model
        self.settings = model.environment.settings
        self.fileJobs = model.environment.fileJobs
        self.addons = model.environment.addons
        self.layout = layout
    }

    private var menu: [IslandTab] {
        settings.visibleMenu + [.customize]
    }

    private var activeTab: IslandTab {
        settings.isAvailable(model.selectedTab) ? model.selectedTab : .home
    }

    /// A page opened from Customize may not be in the menu. The Customize icon stays lit for it.
    private var highlightedTab: IslandTab {
        menu.contains(activeTab) ? activeTab : .customize
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .frame(width: IslandLayout.headerWidth, height: IslandLayout.tabBarHeight)
                // Where the header is empty, it can be pulled up to close the island.
                .background {
                    ScrollSwipeCatcher { model.handleScroll($0) }
                }

            // A file tool at work, as a bar on whichever page is open.
            if layout.hasJobStrip, let job = fileJobs.visible {
                JobRow(job: job, jobs: fileJobs, onOpenShelf: { model.select(.shelf) })
                    .frame(width: layout.expandedContentSize.width, height: ShelfMetrics.jobHeight)
                    .transition(.opacity)
            }

            tabContent
                .frame(width: layout.expandedContentSize.width, height: layout.expandedContentSize.height, alignment: .top)
                .id(activeTab)
                .transition(.opacity.combined(with: .offset(y: 6)))
        }
        .frame(width: layout.expandedContentSize.width, alignment: .top)
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(menu) { tab in
                    menuButton(tab)
                }
            }
            .contentShape(Rectangle())
            // The name only goes away on leaving the whole row. Clearing it per button would move the
            // other icons while the pointer is still on its way to one of them.
            .onHover { inside in
                if !inside { showName(of: nil) }
            }

            Spacer(minLength: 6)

            // A full menu needs the battery number's room while a name is showing.
            HeaderStatusView(model: model, isCompact: hoveredTab != nil && menu.count > 7)
        }
        .padding(.horizontal, 6)
    }

    private func menuButton(_ tab: IslandTab) -> some View {
        let isHighlighted = highlightedTab == tab
        let isNamed = hoveredTab == tab

        return Button {
            model.select(tab)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 12, weight: .semibold))

                if isNamed {
                    // "Customize menu" is too long to fit beside a full menu.
                    Text(tab == .customize ? "Customize" : tab.title)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .foregroundStyle(.white.opacity(isHighlighted || isNamed ? 1 : 0.5))
            .padding(.horizontal, isNamed ? 8 : 0)
            .frame(minWidth: 30)
            .frame(height: 24)
            // The name is revealed as the button widens.
            .clipShape(Capsule())
            .background {
                if isHighlighted {
                    Capsule()
                        .fill(.white.opacity(0.13))
                        .matchedGeometryEffect(id: "tab", in: tabSelection)
                } else if isNamed {
                    Capsule()
                        .fill(.white.opacity(0.09))
                }
            }
        }
        // The button draws its own hover look. Scaling a widening button would make it wobble.
        .buttonStyle(IslandControlButtonStyle(hoverScale: 1, hoverBackgroundOpacity: 0))
        .onHover { inside in
            if inside { showName(of: tab) }
        }
        .accessibilityLabel(tab.title)
    }

    private func showName(of tab: IslandTab?) {
        guard hoveredTab != tab else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) { hoveredTab = tab }
    }

    @ViewBuilder
    private var tabContent: some View {
        let environment = model.environment

        switch activeTab {
        case .home:
            HomeTabView(model: model)
        case .music:
            MusicTabView(model: model, music: environment.music, settings: settings,
                         lyrics: environment.notchLyrics, size: layout.expandedContentSize)
        case .timer:
            TimerTabView(model: model, timer: environment.timer, settings: settings)
        case .shelf:
            ShelfTabView(shelf: environment.shelf, model: model)
        case .clipboard:
            ClipboardTabView(manager: environment.clipboard, model: model)
        case .passwords:
            PasswordsTabView(manager: environment.vault, model: model)
        case .prompter:
            PrompterTabView(model: model, prompter: environment.prompter)
        case .settings:
            SettingsTabView(model: model)
        case .screenshots:
            ScreenshotsTabView(manager: environment.screenshots)
        case .weather:
            WeatherTabView(manager: environment.weather, model: model)
        case .system:
            SystemTabView(monitor: environment.monitor, addons: environment.addons)
        case .devices:
            DevicesTabView(manager: environment.bluetooth)
        case .actions:
            ActionsTabView(keepAwake: environment.keepAwake, launcher: environment.launcher,
                           shortcuts: environment.shortcuts, model: model)
        case .launch:
            QuickLaunchTabView(model: model)
        case .customize:
            CustomizeTabView(model: model)
        default:
            // A page an add-on brought.
            if let page = addons.contributions(to: AddonContribution.tab).first(where: { $0.key == activeTab.rawValue }) {
                addons.view(for: page)
            }
        }
    }
}

/// The right side of the header: keep awake, pin and battery.
private struct HeaderStatusView: View {
    @ObservedObject private var model: IslandModel
    @ObservedObject private var settings: SettingsManager
    @ObservedObject private var battery: BatteryManager
    @ObservedObject private var keepAwake: KeepAwakeManager

    private let isCompact: Bool

    init(model: IslandModel, isCompact: Bool) {
        self.isCompact = isCompact
        self.model = model
        self.settings = model.environment.settings
        self.battery = model.environment.battery
        self.keepAwake = model.environment.keepAwake
    }

    var body: some View {
        HStack(spacing: 2) {
            if settings.enableQuickActions {
                PanelIconButton(
                    symbolName: "cup.and.saucer.fill",
                    label: keepAwake.isActive ? "Let the Mac sleep again" : "Keep the Mac awake",
                    isActive: keepAwake.isActive
                ) {
                    if keepAwake.isActive { keepAwake.deactivate() } else { keepAwake.activate(minutes: nil) }
                }
            }

            PanelIconButton(
                symbolName: model.isPinned ? "pin.fill" : "pin",
                label: model.isPinned ? "Unpin" : "Keep the island open",
                isActive: model.isPinned
            ) { model.togglePin() }

            if settings.showBattery && battery.isBatteryAvailable {
                HStack(spacing: 3) {
                    if !isCompact {
                        Text("\(battery.batteryLevel)%")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                    }
                    Image(systemName: battery.isCharging ? "battery.100.bolt" : BatterySymbol.name(for: battery.batteryLevel))
                        .font(.system(size: 13))
                        .foregroundStyle(battery.isCharging ? Color.green : .white)
                }
                .padding(.leading, 4)
                .fixedSize()
            }
        }
    }
}
