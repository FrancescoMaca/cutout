import SwiftUI
import AppKit
import Combine

struct WeatherTabView: View {
    @ObservedObject var manager: WeatherManager
    @ObservedObject var model: IslandModel
    @State private var isChoosingCity = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    init(manager: WeatherManager, model: IslandModel) {
        self.manager = manager
        self.model = model
    }

    var body: some View {
        Group {
            if isChoosingCity || manager.place == nil {
                citySearch
            } else if let forecast = manager.forecast, let place = manager.place {
                report(forecast, place: place)
            } else if let error = manager.errorMessage {
                VStack(spacing: 4) {
                    PanelEmptyState(symbolName: "wifi.exclamationmark", title: "Weather unavailable", detail: error)
                    Button("Try again") { manager.refresh(force: true) }
                        .padding(.bottom, 14)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { manager.refresh() }
        .onChange(of: searchFocused) { _, isFocused in
            if isFocused { model.holdOpen = true }
        }
    }

    private var citySearch: some View {
        VStack(spacing: 6) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.45))
                TextField("Search for your city", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onChange(of: query) { _, value in manager.search(value) }
                if manager.place != nil {
                    PanelIconButton(symbolName: "xmark", label: "Cancel") { finishSearch() }
                }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .panelCard(cornerRadius: 10)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(manager.searchResults) { place in
                        Button {
                            manager.choose(place)
                            finishSearch()
                        } label: {
                            HStack {
                                Text(place.name).font(.system(size: 12, weight: .semibold))
                                Text(place.detail)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.45))
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                        }
                        .buttonStyle(SubtleHoverButtonStyle())
                    }
                }
            }
            .panelScrollClip()

            if let error = manager.errorMessage {
                Text(error).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func finishSearch() {
        isChoosingCity = false
        query = ""
        searchFocused = false
        model.holdOpen = false
    }

    private func report(_ forecast: WeatherForecast, place: WeatherPlace) -> some View {
        let current = forecast.current
        let condition = WeatherCondition.describe(current.weather_code, isDay: current.is_day == 1)
        let zone = TimeZone(secondsFromGMT: forecast.utc_offset_seconds) ?? .current

        return VStack(spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: condition.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 28))
                    .frame(width: 38)
                Text(degrees(current.temperature_2m))
                    .font(.system(size: 30, weight: .bold, design: .rounded))

                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        isChoosingCity = true
                    } label: {
                        Text(place.name)
                            .font(.system(size: 13, weight: .bold))
                            .lineLimit(1)
                    }
                    .buttonStyle(SubtleHoverButtonStyle(cornerRadius: 6))
                    .help("Change city")

                    Text("\(condition.label), feels like \(degrees(current.apparent_temperature))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                }

                Spacer(minLength: 0)

                // A grid keeps both icons in one column, however wide the numbers are.
                Grid(horizontalSpacing: 6, verticalSpacing: 3) {
                    reading("humidity.fill", "\(Int(current.relative_humidity_2m))%", name: "Humidity")
                    reading("wind", "\(Int(current.wind_speed_10m.rounded()))", name: "Wind speed")
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
            }

            hourly(forecast.hourly, zone: zone)
            daily(forecast.daily, zone: zone)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }

    private func reading(_ symbol: String, _ value: String, name: String) -> some View {
        GridRow {
            Image(systemName: symbol)
                .gridColumnAlignment(.center)
                .help(name)
                .accessibilityLabel(name)
            Text(value)
                .monospacedDigit()
                .gridColumnAlignment(.trailing)
                .help(name)
        }
    }

    private func hourly(_ hours: WeatherForecast.Hourly, zone: TimeZone) -> some View {
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = zone

        return HStack(spacing: 0) {
            ForEach(Array(hours.time.prefix(7).enumerated()), id: \.offset) { index, time in
                VStack(spacing: 3) {
                    Text(Date(timeIntervalSince1970: time).formatted(style))
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.65))
                    Image(systemName: WeatherCondition.describe(
                        element(hours.weather_code, index) ?? -1,
                        isDay: element(hours.is_day, index) == 1
                    ).symbol)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 13))
                        .frame(height: 16)
                    Text(element(hours.temperature_2m, index).map(degrees) ?? "–")
                        .font(.system(size: 11, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .help("Chance of rain: \(element(hours.precipitation_probability, index) ?? 0)%")
            }
        }
        .padding(.vertical, 6)
        .frame(maxHeight: .infinity)
        .panelCard()
    }

    private func daily(_ days: WeatherForecast.Daily, zone: TimeZone) -> some View {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.timeZone = zone

        return HStack(spacing: 0) {
            ForEach(Array(days.time.prefix(4).enumerated()), id: \.offset) { index, time in
                HStack(spacing: 4) {
                    Text(index == 0 ? "Today" : Date(timeIntervalSince1970: time).formatted(style))
                        .foregroundStyle(.white.opacity(0.7))
                    Text(element(days.temperature_2m_max, index).map(degrees) ?? "–")
                    Text(element(days.temperature_2m_min, index).map(degrees) ?? "–")
                        .foregroundStyle(.white.opacity(0.55))
                }
                .font(.system(size: 10, weight: .semibold))
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func element<T>(_ array: [T?], _ index: Int) -> T? {
        array.indices.contains(index) ? array[index] : nil
    }

    private func degrees(_ value: Double) -> String {
        "\(Int(value.rounded()))°"
    }
}
