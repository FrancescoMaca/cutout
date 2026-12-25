import SwiftUI
import AppKit
import Combine

/// The closed island with things on either side of the notch: live activities, your chosen
/// items, or both. Activities sit at the outer edges with the items inside them.
struct IdleItemsView: View {
    let model: IslandModel
    let arrangement: IdleArrangement
    let size: CGSize
    let hoverOffsetY: CGFloat
    let trackProgress: CGFloat?
    /// Space between the content and the island's edge. Pills set their own.
    var edgeInset: CGFloat? = nil

    @ObservedObject private var settings: SettingsManager
    @ObservedObject private var music: MusicManager
    @ObservedObject private var timer: TimerManager
    @ObservedObject private var calls: CallMonitor

    init(model: IslandModel, arrangement: IdleArrangement, size: CGSize,
         hoverOffsetY: CGFloat, trackProgress: CGFloat?, edgeInset: CGFloat? = nil) {
        self.edgeInset = edgeInset
        self.model = model
        self.arrangement = arrangement
        self.size = size
        self.hoverOffsetY = hoverOffsetY
        self.trackProgress = trackProgress
        self.settings = model.environment.settings
        self.music = model.environment.music
        self.timer = model.environment.timer
        self.calls = model.environment.calls
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: IdleItem.spacing) {
                ForEach(arrangement.slots(on: .left), id: \.self) { slot($0, on: .left) }
                if arrangement.showsKeepAwake {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                }
                ForEach(arrangement.left) { IdleItemView(item: $0, model: model) }
            }

            Spacer(minLength: 0)

            HStack(spacing: IdleItem.spacing) {
                ForEach(arrangement.right) { IdleItemView(item: $0, model: model) }
                ForEach(arrangement.slots(on: .right), id: \.self) { slot($0, on: .right) }
            }
        }
        .padding(.horizontal, edgeInset ?? (arrangement.soloActivity == .music && !arrangement.hasItems ? 10 : 12))
        .frame(width: size.width, height: size.height)
        .animation(model.resizeAnimation, value: arrangement.activities)
        .offset(y: hoverOffsetY)
        // Weather and events change slowly. Both managers skip work that isn't needed.
        .task(id: arrangement.left + arrangement.right) {
            let items = arrangement.left + arrangement.right
            while !Task.isCancelled {
                if items.contains(.weather) { model.environment.weather.refresh() }
                if items.contains(.event) { model.environment.calendar.refresh() }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// A lone activity puts its icon on the left and its detail on the right. Sharing the
    /// island, both stay together on one side, always with the icon first.
    @ViewBuilder
    private func slot(_ activity: IdleArrangement.Activity, on side: IdleSide) -> some View {
        let isAlone = arrangement.soloActivity != nil
        let showsIcon = !isAlone || side == .left
        let showsDetail = !isAlone || side == .right
        // Right of the notch, a shared detail takes only the room it needs, so it ends at the
        // island's edge and any spare space is left beside the notch.
        let hugsEdge = !isAlone && side == .right

        HStack(spacing: IdleArrangement.Activity.pairSpacing) {
            if showsIcon {
                icon(activity)
                    .frame(width: activity.iconWidth)
            }
            if showsDetail {
                detail(activity)
                    .frame(width: hugsEdge ? nil : activity.detailWidth,
                           alignment: isAlone ? .trailing : .leading)
            }
        }
        // Anything leaving goes at once. Fading out, it would still take up room and shove the rest.
        .transition(.asymmetric(insertion: .opacity, removal: .identity))
    }

    @ViewBuilder
    private func icon(_ activity: IdleArrangement.Activity) -> some View {
        switch activity {
        case .music:
            ArtworkRing(artwork: music.artworkImage, appIcon: music.sourceIcon, progress: trackProgress, color: music.waveformColor,
                        diameter: min(26, size.height - 4))
        case .call:
            CallIcon(icon: calls.icon, person: calls.call?.person, size: 20)
        case .timer:
            TimerGlyph(timer: timer)
        }
    }

    @ViewBuilder
    private func detail(_ activity: IdleArrangement.Activity) -> some View {
        switch activity {
        case .music:
            MusicWaveformView(isPlaying: music.isPlaying, color: music.waveformColor,
                              skipIndicator: model.skipIndicator)
                .frame(width: 36, height: 18)
        case .call:
            if let call = calls.call {
                CallDuration(started: call.started, isShort: true)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
            }
        case .timer:
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                Text(timer.featured?.clock(at: context.date) ?? "")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(arrangement.hasItems || arrangement.activities.count > 1 ? Color.orange : .white)
                    .opacity(timer.featured?.isRunning == true ? 1 : 0.55)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

/// One item. Each watches only the data it shows.
struct IdleItemView: View {
    let item: IdleItem
    let model: IslandModel

    var body: some View {
        switch item {
        case .battery:
            IdleBatteryItem(battery: model.environment.battery, settings: model.environment.settings)
        case .clock:
            TimelineView(.everyMinute) { context in
                IdleLabel(symbolName: nil, text: context.date.formatted(.dateTime.hour().minute()))
            }
        case .date:
            TimelineView(.everyMinute) { context in
                IdleLabel(symbolName: nil, text: context.date.formatted(.dateTime.weekday(.abbreviated).day()))
            }
        case .weather:
            IdleWeatherItem(weather: model.environment.weather)
        case .event:
            IdleEventItem(calendar: model.environment.calendar)
        case .cpu, .memory, .download:
            IdleSystemItem(item: item, monitor: model.environment.monitor)
        }
    }
}

private struct IdleLabel: View {
    let symbolName: String?
    let text: String
    var tint = Color.white.opacity(0.65)
    var textColor = Color.white

    var body: some View {
        HStack(spacing: 4) {
            if let symbolName {
                Image(systemName: symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(textColor)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

private struct IdleBatteryItem: View {
    @ObservedObject var battery: BatteryManager
    @ObservedObject var settings: SettingsManager

    var body: some View {
        let isLow = !battery.isCharging && battery.batteryLevel <= settings.lowBatteryThreshold
        IdleLabel(
            symbolName: battery.isCharging ? "battery.100.bolt" : BatterySymbol.name(for: battery.batteryLevel),
            text: "\(battery.batteryLevel)%",
            tint: battery.isCharging ? .green : (isLow ? .red : .white),
            textColor: isLow ? Color(red: 1.0, green: 0.83, blue: 0.83) : .white
        )
    }
}

private struct IdleWeatherItem: View {
    @ObservedObject var weather: WeatherManager

    var body: some View {
        if let current = weather.forecast?.current, weather.place != nil {
            IdleLabel(
                symbolName: WeatherCondition.describe(current.weather_code, isDay: current.is_day == 1).symbol,
                text: "\(Int(current.temperature_2m.rounded()))°"
            )
        } else {
            IdleLabel(symbolName: "cloud.sun.fill", text: "—")
        }
    }
}

private struct IdleEventItem: View {
    @ObservedObject var calendar: CalendarManager

    var body: some View {
        TimelineView(.everyMinute) { context in
            IdleLabel(symbolName: "calendar", text: text(at: context.date))
        }
    }

    /// The start time of the next timed event, with the weekday when it isn't today.
    private func text(at now: Date) -> String {
        guard let event = calendar.events.first(where: { !$0.isAllDay && $0.start > now }) else { return "—" }
        if Calendar.current.isDate(event.start, inSameDayAs: now) {
            return event.start.formatted(.dateTime.hour().minute())
        }
        return event.start.formatted(.dateTime.weekday(.abbreviated).hour())
    }
}

private struct IdleSystemItem: View {
    let item: IdleItem
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        IdleLabel(symbolName: item == .download ? "arrow.down" : item.symbolName, text: value)
    }

    private var value: String {
        switch item {
        case .cpu:
            return "\(Int((monitor.cpuUsage * 100).rounded()))%"
        case .memory:
            let fraction = Double(monitor.memoryUsed) / Double(max(monitor.memoryTotal, 1))
            return "\(Int((fraction * 100).rounded()))%"
        default:
            let rate = monitor.downloadRate
            return rate < 1_000_000
                ? "\(Int(rate / 1000)) KB/s"
                : String(format: "%.1f MB/s", rate / 1_000_000)
        }
    }
}
