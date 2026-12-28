import SwiftUI

struct WeatherSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var weather: WeatherManager

    @State var isChoosingLocation = false

    init(settings: SettingsManager, weather: WeatherManager) {
        self.settings = settings
        self.weather = weather
    }

    var body: some View {
        SettingsPage(SettingsCategory.weather.title) {
            if let place = weather.place, settings.enableWeather {
                WeatherPreviewCard(weather: weather, place: place)
            }

            SettingsSection {
                SettingsRow(.location) {
                    locationButton
                }
                SettingsPicker(.units, selection: $settings.temperatureUnit) {
                    ForEach(TemperatureUnit.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    SettingsFooter(settings.enableWeather
                        ? (weather.place == nil ? "No city is chosen yet. Cutout never uses your Mac's location, only the city you pick."
                                                : "Chosen by you. Cutout never uses your Mac's location.")
                        : "Weather is turned off. Turn it on under Shelf & Screenshots > Island Tabs to load forecasts.")
                    credit
                }
            }
        }
        .onAppear { weather.refresh() }
    }

    /// Open-Meteo's data license asks for credit with a link.
    private var credit: some View {
        HStack(spacing: 4) {
            if let source = URL(string: "https://open-meteo.com/"),
               let license = URL(string: "https://creativecommons.org/licenses/by/4.0/") {
                Link("Weather data by Open-Meteo.com", destination: source)
                Text("·")
                    .foregroundStyle(.secondary)
                Link("CC BY 4.0", destination: license)
            }
        }
        .font(SettingsMetrics.detailFont)
        .padding(.horizontal, SettingsMetrics.rowPadding)
    }

    private var locationButton: some View {
        Button {
            isChoosingLocation = true
        } label: {
            HStack(spacing: 4) {
                Text(weather.place?.shortName ?? "Choose…")
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .help(weather.place?.fullName ?? "Search for a city")
        .accessibilityLabel(SettingID.location.title)
        .accessibilityValue(weather.place?.fullName ?? "Not set")
        .popover(isPresented: $isChoosingLocation, arrowEdge: .bottom) {
            LocationSearchView(weather: weather) { isChoosingLocation = false }
        }
    }
}

/// The weather at the chosen place, from the forecast the island already uses.
private struct WeatherPreviewCard: View {
    @ObservedObject var weather: WeatherManager
    let place: WeatherPlace

    var body: some View {
        SettingsCard {
            HStack(spacing: 12) {
                if let forecast = weather.forecast {
                    let current = forecast.current
                    let condition = WeatherCondition.describe(current.weather_code, isDay: current.is_day == 1)

                    Image(systemName: condition.symbol)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 34))
                        .frame(width: 44)
                        .shadow(color: .black.opacity(0.2), radius: 1)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name)
                            .font(SettingsMetrics.sectionTitleFont)
                        Text(condition.label)
                            .font(SettingsMetrics.detailFont)
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(degrees(current.temperature_2m))
                            .font(.system(size: 34, weight: .light))
                        if let range = todayRange(forecast) {
                            Text(range)
                                .font(SettingsMetrics.detailFont)
                                .foregroundStyle(.white.opacity(0.78))
                        }
                    }
                    .monospacedDigit()
                } else if weather.isLoading {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading weather…")
                        .foregroundStyle(.white.opacity(0.78))
                    Spacer()
                } else {
                    Image(systemName: "exclamationmark.icloud")
                        .foregroundStyle(.white.opacity(0.78))
                        .accessibilityHidden(true)
                    Text(weather.errorMessage ?? "No forecast yet.")
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(2)
                    Spacer()
                    Button("Try Again") { weather.refresh(force: true) }
                        .controlSize(.small)
                }
            }
            .font(SettingsMetrics.labelFont)
            .padding(.horizontal, SettingsMetrics.rowPadding)
            .padding(.vertical, 11)
            // The card lifts its first line out of sight, which this has none of.
            .padding(.top, 1)
            .frame(minHeight: 88)
            .foregroundStyle(.white)
            .background(LinearGradient(colors: [Color(red: 0.25, green: 0.50, blue: 0.85), Color(red: 0.38, green: 0.65, blue: 0.95)], startPoint: .top, endPoint: .bottom))
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .contain)
        }
    }

    private func degrees(_ value: Double) -> String {
        "\(Int(value.rounded()))°"
    }

    private func todayRange(_ forecast: WeatherForecast) -> String? {
        guard let high = forecast.daily.temperature_2m_max.first.flatMap({ $0 }),
              let low = forecast.daily.temperature_2m_min.first.flatMap({ $0 }) else { return nil }
        return "H \(degrees(high))  L \(degrees(low))"
    }
}

/// A search field over the cities that match.
private struct LocationSearchView: View {
    @ObservedObject var weather: WeatherManager
    let onDone: () -> Void

    @State var query = ""

    init(weather: WeatherManager, onDone: @escaping () -> Void) {
        self.weather = weather
        self.onDone = onDone
    }

    var body: some View {
        VStack(spacing: 8) {
            SettingsSearchField(prompt: "Search for a city", text: $query, takesFocus: true) {
                // Return picks the top match.
                if let first = weather.searchResults.first, !weather.isSearching { choose(first) }
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(10)
        .frame(width: 320, height: 260)
        .onChange(of: query) { _, value in weather.search(value) }
        .onDisappear { weather.search("") }
    }

    @ViewBuilder
    private var content: some View {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 {
            message("Type at least two letters of a city's name.")
        } else if weather.isSearching {
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                message("Searching…")
            }
        } else if let error = weather.searchError {
            VStack(spacing: 8) {
                message("The search didn't work. \(error)")
                Button("Try Again") { weather.search(query) }
                    .controlSize(.small)
            }
        } else if weather.searchResults.isEmpty {
            message("No cities found for “\(query)”.")
        } else {
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(weather.searchResults) { place in
                        LocationResultRow(place: place) { choose(place) }
                    }
                }
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(SettingsMetrics.detailFont)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
    }

    private func choose(_ place: WeatherPlace) {
        weather.choose(place)
        onDone()
    }
}

private struct LocationResultRow: View {
    let place: WeatherPlace
    let action: () -> Void

    @State var isHovered = false

    init(place: WeatherPlace, action: @escaping () -> Void) {
        self.place = place
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(place.name)
                    .font(.system(size: 13, weight: .medium))
                Text(place.detail)
                    .font(SettingsMetrics.detailFont)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(isHovered ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(place.fullName)
    }
}

extension WeatherPlace {
    var fullName: String {
        detail.isEmpty ? name : "\(name), \(detail)"
    }

    /// "Sarasota, FL" in the United States, and "Lyon, France" elsewhere.
    var shortName: String {
        if country == "United States", let admin1, let code = Self.usStates[admin1] {
            return "\(name), \(code)"
        }
        guard let region = country ?? admin1, region != name else { return name }
        return "\(name), \(region)"
    }

    private static let usStates = [
        "Alabama": "AL", "Alaska": "AK", "Arizona": "AZ", "Arkansas": "AR", "California": "CA",
        "Colorado": "CO", "Connecticut": "CT", "Delaware": "DE", "District of Columbia": "DC",
        "Florida": "FL", "Georgia": "GA", "Hawaii": "HI", "Idaho": "ID", "Illinois": "IL",
        "Indiana": "IN", "Iowa": "IA", "Kansas": "KS", "Kentucky": "KY", "Louisiana": "LA",
        "Maine": "ME", "Maryland": "MD", "Massachusetts": "MA", "Michigan": "MI", "Minnesota": "MN",
        "Mississippi": "MS", "Missouri": "MO", "Montana": "MT", "Nebraska": "NE", "Nevada": "NV",
        "New Hampshire": "NH", "New Jersey": "NJ", "New Mexico": "NM", "New York": "NY",
        "North Carolina": "NC", "North Dakota": "ND", "Ohio": "OH", "Oklahoma": "OK", "Oregon": "OR",
        "Pennsylvania": "PA", "Rhode Island": "RI", "South Carolina": "SC", "South Dakota": "SD",
        "Tennessee": "TN", "Texas": "TX", "Utah": "UT", "Vermont": "VT", "Virginia": "VA",
        "Washington": "WA", "West Virginia": "WV", "Wisconsin": "WI", "Wyoming": "WY"
    ]
}
