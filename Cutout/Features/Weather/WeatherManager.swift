import Foundation
import Combine

struct WeatherPlace: Codable, Equatable, Identifiable {
    let id: Int
    let name: String
    let latitude: Double
    let longitude: Double
    let country: String?
    let admin1: String?

    var detail: String {
        [admin1, country].compactMap { $0 }.joined(separator: ", ")
    }
}

struct WeatherForecast: Decodable {
    struct Current: Decodable {
        let temperature_2m: Double
        let relative_humidity_2m: Double
        let apparent_temperature: Double
        let is_day: Int
        let weather_code: Int
        let wind_speed_10m: Double
    }

    struct Hourly: Decodable {
        let time: [Double]
        let temperature_2m: [Double?]
        let weather_code: [Int?]
        let precipitation_probability: [Int?]
        let is_day: [Int?]
    }

    struct Daily: Decodable {
        let time: [Double]
        let weather_code: [Int?]
        let temperature_2m_max: [Double?]
        let temperature_2m_min: [Double?]
    }

    let utc_offset_seconds: Int
    let current: Current
    let hourly: Hourly
    let daily: Daily
}

enum WeatherCondition {
    /// Maps WMO weather codes, which Open-Meteo returns, to a label and an SF Symbol.
    static func describe(_ code: Int, isDay: Bool = true) -> (label: String, symbol: String) {
        switch code {
        case 0: return ("Clear", isDay ? "sun.max.fill" : "moon.stars.fill")
        case 1, 2: return ("Partly cloudy", isDay ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: return ("Overcast", "cloud.fill")
        case 45, 48: return ("Fog", "cloud.fog.fill")
        case 51...57: return ("Drizzle", "cloud.drizzle.fill")
        case 61...67: return ("Rain", "cloud.rain.fill")
        case 71...77: return ("Snow", "cloud.snow.fill")
        case 80...82: return ("Showers", "cloud.heavyrain.fill")
        case 85, 86: return ("Snow showers", "cloud.snow.fill")
        case 95...99: return ("Thunderstorm", "cloud.bolt.rain.fill")
        default: return ("Unknown", "questionmark.circle")
        }
    }
}

/// Weather from Open-Meteo. No API key and no location permission: the user picks a city.
@MainActor
final class WeatherManager: ObservableObject {
    @Published private(set) var place: WeatherPlace?
    @Published private(set) var forecast: WeatherForecast?
    @Published private(set) var searchResults: [WeatherPlace] = []
    @Published private(set) var isSearching = false
    /// Why the last search failed. `errorMessage` covers forecasts too, so it can't say that.
    @Published private(set) var searchError: String?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    /// True while the Testing page's weather is standing in for the real forecast.
    private(set) var isShowingTest = false
    private var realPlace: WeatherPlace?
    private var realForecast: WeatherForecast?

    private let settings: SettingsManager
    private var lastFetch = Date.distantPast
    private var fetchTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private let placeKey = "weatherPlace"

    init(settings: SettingsManager) {
        self.settings = settings

        if let data = UserDefaults.standard.data(forKey: placeKey) {
            place = try? JSONDecoder().decode(WeatherPlace.self, from: data)
        }

        settings.$temperatureUnit
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh(force: true) }
            .store(in: &cancellables)
    }

    /// Called when the tab appears. Data older than 15 minutes is fetched again.
    func refresh(force: Bool = false) {
        guard !isShowingTest, settings.enableWeather, let place else { return }
        guard force || Date().timeIntervalSince(lastFetch) > 15 * 60 else { return }

        fetchTask?.cancel()
        isLoading = true
        let isImperial = settings.temperatureUnit == .fahrenheit

        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            .init(name: "latitude", value: String(place.latitude)),
            .init(name: "longitude", value: String(place.longitude)),
            .init(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            .init(name: "temperature_unit", value: isImperial ? "fahrenheit" : "celsius"),
            .init(name: "wind_speed_unit", value: isImperial ? "mph" : "kmh"),
            .init(name: "timeformat", value: "unixtime"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "4"),
            .init(name: "forecast_hours", value: "7")
        ]
        let url = components.url!

        fetchTask = Task { [weak self] in
            do {
                let result: WeatherForecast = try await Self.get(url)
                guard !Task.isCancelled else { return }
                self?.forecast = result
                self?.lastFetch = Date()
                self?.errorMessage = nil
            } catch {
                guard !Task.isCancelled else { return }
                self?.errorMessage = error.localizedDescription
            }
            self?.isLoading = false
        }
    }

    func search(_ query: String) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchError = nil
        guard trimmed.count >= 2 else {
            searchResults = []
            isSearching = false
            return
        }
        isSearching = true

        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [.init(name: "name", value: trimmed), .init(name: "count", value: "5")]
        let url = components.url!

        searchTask = Task { [weak self] in
            struct Response: Decodable { let results: [WeatherPlace]? }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            do {
                let response: Response = try await Self.get(url)
                guard !Task.isCancelled else { return }
                self?.searchResults = response.results ?? []
                self?.errorMessage = nil
                self?.isSearching = false
            } catch {
                guard !Task.isCancelled else { return }
                self?.errorMessage = error.localizedDescription
                self?.searchError = error.localizedDescription
                self?.isSearching = false
            }
        }
    }

    /// Shows a made-up forecast. Neither it nor its place is saved.
    func showTest(_ testForecast: WeatherForecast, place testPlace: WeatherPlace) {
        if !isShowingTest {
            realPlace = place
            realForecast = forecast
            isShowingTest = true
        }
        fetchTask?.cancel()
        isLoading = false
        errorMessage = nil
        place = testPlace
        forecast = testForecast
    }

    func endTest() {
        guard isShowingTest else { return }
        isShowingTest = false
        place = realPlace
        forecast = realForecast
        refresh(force: true)
    }

    func choose(_ newPlace: WeatherPlace) {
        // Picking a real city ends a test.
        isShowingTest = false
        searchTask?.cancel()
        isSearching = false
        place = newPlace
        forecast = nil
        searchResults = []
        if let data = try? JSONEncoder().encode(newPlace) {
            UserDefaults.standard.set(data, forKey: placeKey)
        }
        refresh(force: true)
    }

    private static func get<T: Decodable>(_ url: URL) async throws -> T {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
