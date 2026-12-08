import SwiftUI
import Accessibility

/// What stays on the closed island.
struct IdleSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var weather: WeatherManager
    @ObservedObject var calendar: CalendarManager
    let prepare: (IdleItem) -> Void

    /// The last choice that didn't fit, and why.
    @State var refusal: Refusal?
    @State var refusalCount = 0

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    struct Refusal: Equatable {
        let item: IdleItem
        let message: String
    }

    init(settings: SettingsManager, weather: WeatherManager, calendar: CalendarManager,
         prepare: @escaping (IdleItem) -> Void) {
        self.settings = settings
        self.weather = weather
        self.calendar = calendar
        self.prepare = prepare
    }

    var body: some View {
        SettingsPage(SettingsCategory.idle.title) {
            IdleIslandPreview(left: settings.idleItems(on: .left), right: settings.idleItems(on: .right))

            SettingsSection("Always Visible") {
                ForEach(IdleItem.allCases) { item in
                    row(item)
                    if let refusal, refusal.item == item {
                        SettingsNoticeRow(message: refusal.message)
                            .transition(.opacity)
                    }
                    if item == .weather {
                        weatherNote
                    }
                    if item == .event {
                        calendarNote
                    }
                }
            } footer: {
                SettingsFooter("Up to three items on each side, if they fit. Next Event and Download Speed take the most room.")
            }

            SettingsSection("Live Activities") {
                SettingsRow(.showAtOnce) {
                    SettingsSegmentedControl(
                        title: SettingID.showAtOnce.title,
                        options: Array(1...IdleArrangement.maxActivities),
                        label: { "\($0)" },
                        selection: $settings.maxLiveActivities
                    )
                }
                SettingsToggle(.keepIdleItems, isOn: $settings.keepIdleItemsDuringActivity)
            } footer: {
                SettingsFooter("Calls come first, then timers, then music.")
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: refusal)
        .task(id: refusalCount) {
            guard refusal != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            refusal = nil
        }
        .checkingPermissions {
            // Only while the next event is wanted and can't be read yet.
            if settings.idleSide(of: .event) != .off && calendar.access != .granted {
                calendar.refresh()
            }
        }
    }

    private func row(_ item: IdleItem) -> some View {
        SettingsRow(item.setting, symbol: item.symbolName) {
            SettingsSegmentedControl(
                title: item.setting.title,
                options: IdleSide.allCases,
                label: { $0.title },
                selection: Binding(
                    get: { settings.idleSide(of: item) },
                    set: { choose($0, for: item) }
                )
            )
            // Made again after a refusal, so it can't be left showing the side that didn't take.
            .id(refusal?.item == item ? refusalCount : 0)
        }
        .help("Items appear in the order you add them. A wider island covers more of the menu bar.")
    }

    private func choose(_ side: IdleSide, for item: IdleItem) {
        guard settings.canPlace(item, on: side) else {
            let sideName = side.title.lowercased()
            let others = settings.idleItems(on: side).filter { $0 != item }
            let message = others.count >= IdleItem.maxPerSide
                ? "The \(sideName) side already has three items. Turn one off to make room."
                : "There isn't enough space on the \(sideName) for \(item.setting.title). Turn off or move an item there first."
            refusal = Refusal(item: item, message: message)
            refusalCount += 1
            AccessibilityNotification.Announcement(message).post()
            return
        }
        refusal = nil
        settings.place(item, on: side)
        if side != .off { prepare(item) }
    }

    @ViewBuilder
    private var weatherNote: some View {
        if settings.idleSide(of: .weather) != .off {
            if !settings.enableWeather {
                SettingsNoticeRow(message: "Turn on Weather under Features to load the temperature.")
            } else if weather.place == nil {
                SettingsNoticeRow(message: "Choose a location on the Weather page to show the temperature.")
            }
        }
    }

    @ViewBuilder
    private var calendarNote: some View {
        if settings.idleSide(of: .event) != .off {
            switch calendar.access {
            case .granted:
                EmptyView()
            case .notAsked:
                SettingsPermissionRow(
                    name: "Calendar Access", status: .notGranted,
                    message: "Needed to show your next event.",
                    actionTitle: "Allow…", action: { calendar.requestAccess() }
                )
            case .denied:
                SettingsPermissionRow(
                    name: "Calendar Access", status: .notGranted,
                    message: "Needed to show your next event.",
                    action: { PrivacyPane.calendars.open() }
                )
            }
        }
    }
}

extension IdleItem {
    /// The item's entry in the settings catalog.
    var setting: SettingID {
        switch self {
        case .battery: return .idleBattery
        case .clock: return .idleTime
        case .date: return .idleDate
        case .weather: return .idleWeather
        case .event: return .idleEvent
        case .cpu: return .idleCPU
        case .memory: return .idleMemory
        case .download: return .idleDownload
        }
    }
}
