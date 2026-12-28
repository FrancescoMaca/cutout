import SwiftUI
import Accessibility

/// What stays on the closed island: two sides to fill with widgets, and a gallery to take them from.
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

            VStack(alignment: .leading, spacing: SettingsMetrics.captionSpacing) {
                HStack(alignment: .top, spacing: 12) {
                    sidePanel(.left)
                    sidePanel(.right)
                }
                if let refusal {
                    SettingsCard { SettingsNoticeRow(message: refusal.message) }
                        .transition(.opacity)
                }
                SettingsFooter("Drag a widget to either side, or use the menus. Each side holds three, up to \(Int(IdleItem.maxSideWidth)) pt wide. Next Event and Download Speed take the most room.")
            }

            gallery

            if hasNotes {
                SettingsSection {
                    weatherNote
                    calendarNote
                }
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

    // MARK: Sides

    private func title(of side: IdleSide) -> String { side == .left ? "Left Side" : "Right Side" }
    private func other(_ side: IdleSide) -> IdleSide { side == .left ? .right : .left }

    private func sidePanel(_ side: IdleSide) -> some View {
        let items = settings.idleItems(on: side)
        let used = IdleItem.width(of: items)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title(of: side)).font(SettingsMetrics.sectionTitleFont)
                Spacer()
                Text("\(items.count) of \(IdleItem.maxPerSide)")
                    .font(SettingsMetrics.detailFont).monospacedDigit().foregroundStyle(.secondary)
            }
            CapacityBar(fraction: used / IdleItem.maxSideWidth)
                .accessibilityLabel("Room used")
                .accessibilityValue("\(Int(used)) of \(Int(IdleItem.maxSideWidth)) points")

            if items.isEmpty {
                Text("Drop a widget here")
                    .font(SettingsMetrics.detailFont).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                itemRow(item, side: side, index: index, count: items.count)
            }
            addMenu(side)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(SettingsMetrics.groupFill, in: RoundedRectangle(cornerRadius: SettingsMetrics.cornerRadius, style: .continuous))
        .dropDestination(for: String.self) { dropped, _ in
            guard let item = dropped.first.flatMap(IdleItem.init(rawValue:)) else { return false }
            return move(item, to: side, at: items.count)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title(of: side))
    }

    private func itemRow(_ item: IdleItem, side: IdleSide, index: Int, count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(.tertiary).accessibilityHidden(true)
            Image(systemName: item.symbolName).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 18)
                .accessibilityHidden(true)
            Text(item.setting.title).font(SettingsMetrics.labelFont).lineLimit(1)
            Spacer(minLength: 4)
            Button { move(item, to: .off, at: 0) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain)
                .help("Remove \(item.setting.title)")
                .accessibilityLabel("Remove \(item.setting.title)")
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .draggable(item.rawValue)
        .dropDestination(for: String.self) { dropped, _ in
            guard let moved = dropped.first.flatMap(IdleItem.init(rawValue:)) else { return false }
            // Dropped on a row: it goes in front of it. If it was above, taking it out shifts the row up.
            let current = settings.idleItems(on: side)
            let from = current.firstIndex(of: moved)
            return move(moved, to: side, at: from.map { $0 < index ? index - 1 : index } ?? index)
        }
        // The same moves without dragging.
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Move Up") { move(item, to: side, at: index - 1) }
        .accessibilityAction(named: "Move Down") { move(item, to: side, at: index + 1) }
        .accessibilityAction(named: "Move to \(title(of: other(side)))") { move(item, to: other(side), at: .max) }
        .accessibilityAction(named: "Remove") { move(item, to: .off, at: 0) }
        .contextMenu {
            Button("Move Up") { move(item, to: side, at: index - 1) }.disabled(index == 0)
            Button("Move Down") { move(item, to: side, at: index + 1) }.disabled(index == count - 1)
            Button("Move to \(title(of: other(side)))") { move(item, to: other(side), at: .max) }
            Divider()
            Button("Remove", role: .destructive) { move(item, to: .off, at: 0) }
        }
    }

    private func addMenu(_ side: IdleSide) -> some View {
        let free = IdleItem.allCases.filter { settings.idleSide(of: $0) == .off }
        return Menu {
            ForEach(free) { item in
                let reason = reason(item, for: side)
                Button(reason == nil ? item.setting.title : "\(item.setting.title) (\(reason!))") {
                    move(item, to: side, at: .max)
                }
                .disabled(reason != nil)
            }
        } label: {
            Label("Add Widget", systemImage: "plus").frame(maxWidth: .infinity)
        }
        .menuStyle(.button)
        .disabled(free.isEmpty)
        .help(free.isEmpty ? "Every widget is in use" : "Add a widget to the \(title(of: side).lowercased())")
    }

    // MARK: Gallery

    private var gallery: some View {
        SettingsSection("Widgets") {
            SettingsRowContainer {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(IdleItem.allCases) { tile($0) }
                }
            }
        }
    }

    private func tile(_ item: IdleItem) -> some View {
        let side = settings.idleSide(of: item)
        return Menu {
            if side != .left { sideButton(item, .left) }
            if side != .right { sideButton(item, .right) }
            if side != .off {
                Divider()
                Button("Remove", role: .destructive) { move(item, to: .off, at: 0) }
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: item.symbolName).font(.system(size: 18)).foregroundStyle(side == .off ? .primary : .secondary)
                Text(item.setting.title).font(SettingsMetrics.labelFont).lineLimit(1)
                Text(side == .off ? item.sample : "On the \(side.title.lowercased())")
                    .font(SettingsMetrics.detailFont).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 74)
            .background(Color.primary.opacity(side == .off ? 0.07 : 0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if side != .off {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).padding(6)
                }
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .draggable(item.rawValue)
    }

    private func sideButton(_ item: IdleItem, _ side: IdleSide) -> some View {
        let reason = reason(item, for: side)
        let name = settings.idleSide(of: item) == .off ? "Add to the \(side.title)" : "Move to the \(side.title)"
        return Button(reason == nil ? name : "\(name) (\(reason!))") { move(item, to: side, at: .max) }
            .disabled(reason != nil)
    }

    // MARK: Moving

    /// Why an item can't go on a side, or nil if it can.
    private func reason(_ item: IdleItem, for side: IdleSide) -> String? {
        guard !settings.canPlace(item, on: side) else { return nil }
        let others = settings.idleItems(on: side).filter { $0 != item }
        return others.count >= IdleItem.maxPerSide ? "side is full" : "not enough room"
    }

    @discardableResult
    private func move(_ item: IdleItem, to side: IdleSide, at index: Int) -> Bool {
        let current = settings.idleItems(on: side)
        guard settings.place(item, on: side, at: index) else {
            let sideName = side.title.lowercased()
            let others = current.filter { $0 != item }
            let message = others.count >= IdleItem.maxPerSide
                ? "The \(sideName) side already has three items. Remove one to make room."
                : "There isn't enough space on the \(sideName) for \(item.setting.title). Remove or move a widget there first."
            refusal = Refusal(item: item, message: message)
            refusalCount += 1
            AccessibilityNotification.Announcement(message).post()
            return false
        }
        refusal = nil
        if side != .off { prepare(item) }
        return true
    }

    // MARK: Notes

    private var hasNotes: Bool {
        (settings.idleSide(of: .weather) != .off && (!settings.enableWeather || weather.place == nil))
            || (settings.idleSide(of: .event) != .off && calendar.access != .granted)
    }

    @ViewBuilder
    private var weatherNote: some View {
        if settings.idleSide(of: .weather) != .off {
            if !settings.enableWeather {
                SettingsNoticeRow(message: "Turn on Weather under Shelf & Screenshots to load the temperature.")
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

/// How much of a side's room is spoken for.
private struct CapacityBar: View {
    let fraction: CGFloat

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(fraction > 0.9 ? Color.orange : Color.accentColor)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 4)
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

    /// An example of what it shows.
    var sample: String {
        switch self {
        case .battery: return "82%"
        case .clock: return "9:41"
        case .date: return "Sat 27"
        case .weather: return "72°"
        case .event: return "2:30"
        case .cpu: return "18%"
        case .memory: return "61%"
        case .download: return "1.2 MB/s"
        }
    }
}
