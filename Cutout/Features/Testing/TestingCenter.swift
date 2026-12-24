//
//  TestingCenter.swift
//  Cutout
//
//  Makes things happen on demand, to see how the island handles them. It backs the Testing page.
//  Nothing made up here is saved, and quitting Cutout clears all of it.
//

import AppKit
import Combine

@MainActor
final class TestingCenter: ObservableObject {
    /// Things only the island itself can do.
    enum IslandRequest {
        case charging
        case hud(StatusHUDKind)
        case network
        case hide(seconds: Double)
        case open
    }

    enum NotificationSample {
        case short, long, phone, burst, update, choices
    }

    enum SongSample {
        case normal, long, noArtwork
    }

    enum Sky: String, CaseIterable, Identifiable {
        case clear, partlyCloudy, cloudy, fog, rain, snow, storm

        var id: String { rawValue }

        var title: String {
            switch self {
            case .clear: return "Clear"
            case .partlyCloudy: return "Partly Cloudy"
            case .cloudy: return "Overcast"
            case .fog: return "Fog"
            case .rain: return "Rain"
            case .snow: return "Snow"
            case .storm: return "Thunderstorm"
            }
        }

        /// The WMO code that Open-Meteo would send for it.
        var code: Int {
            switch self {
            case .clear: return 0
            case .partlyCloudy: return 2
            case .cloudy: return 3
            case .fog: return 45
            case .rain: return 63
            case .snow: return 73
            case .storm: return 95
            }
        }
    }

    /// Seconds to wait after a click, to get the pointer or another app into place first.
    @Published var delay = 0
    @Published private(set) var isWaiting = false

    @Published var sky = Sky.rain
    @Published var isNight = false
    /// In whichever unit is chosen. The ends of the range check that wide numbers still fit.
    @Published var temperature = 72
    @Published var usesLongPlaceName = false

    @Published var batteryLevel: Double = 15
    @Published var batteryIsCharging = false

    @Published private(set) var isTestingCall = false
    @Published private(set) var isTestingSong = false
    @Published private(set) var isTestingWeather = false
    @Published private(set) var isTestingBattery = false
    @Published private(set) var timerIDs: [TimerItem.ID] = []

    let islandRequests = PassthroughSubject<IslandRequest, Never>()

    private unowned let environment: AppEnvironment
    private var pending: Task<Void, Never>?
    private var burst: Task<Void, Never>?
    private var count = 0

    private static let agentTitlePrefix = "Test: "

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    var hasTestValues: Bool {
        isTestingCall || isTestingSong || isTestingWeather || isTestingBattery || !timerIDs.isEmpty
    }

    /// Does something now, or after the chosen delay. A newer click replaces one still waiting.
    private func perform(_ action: @escaping @MainActor () -> Void) {
        pending?.cancel()
        pending = nil
        isWaiting = false
        guard delay > 0 else {
            action()
            return
        }

        isWaiting = true
        let seconds = delay
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.isWaiting = false
            action()
        }
    }

    private func ask(_ request: IslandRequest) {
        perform { [weak self] in self?.islandRequests.send(request) }
    }

    // MARK: - Popups

    func showNotification(_ sample: NotificationSample) {
        perform { [weak self] in
            guard let self else { return }
            guard sample == .burst else {
                self.send(sample)
                return
            }
            self.burst?.cancel()
            self.burst = Task { [weak self] in
                for sample in [NotificationSample.short, .long, .phone] {
                    guard !Task.isCancelled else { return }
                    self?.send(sample)
                    try? await Task.sleep(for: .milliseconds(900))
                }
            }
        }
    }

    private func send(_ sample: NotificationSample) {
        count += 1
        let id = "cutout-test-\(count)"
        let notification: IslandNotification

        switch sample {
        case .long:
            notification = IslandNotification(
                id: id, appName: "A Mail App With A Very Long Name",
                title: "Alexandria Montgomery-Featherstonehaugh and 14 others replied to your message",
                subtitle: "Re: Re: Fwd: Quarterly planning, moved to Thursday afternoon",
                body: "This one is long on purpose, to see where the text gets cut off. It keeps going "
                    + "for a few lines, with a link https://example.com/a/very/long/address/that/never/ends 🎉🎉🎉",
                isFromPhone: false)
        case .phone:
            notification = IslandNotification(
                id: id, appName: "WhatsApp", title: "Sam", subtitle: "",
                body: "Are you still coming tonight?", isFromPhone: true)
        case .update:
            // Looks like the macOS alert, but nothing is behind it: the button just closes the popup.
            notification = IslandNotification(
                actions: [NotificationAction(name: "AXShowMenu", title: "Show Details")],
                id: id, appName: "Software Update", title: "Software Update Available", subtitle: "",
                body: "To install this update, you'll need to free up more storage space.", isFromPhone: false)
        case .choices:
            notification = IslandNotification(
                actions: [NotificationAction(name: "later", title: "Later"),
                          NotificationAction(name: "tonight", title: "Restart Tonight"),
                          NotificationAction(name: "now", title: "Install Now")],
                id: id, appName: "Software Update", title: "Update ready to install", subtitle: "",
                body: "macOS needs to restart to finish installing.", isFromPhone: false)
        case .short, .burst:
            notification = IslandNotification(
                id: id, appName: "Messages", title: "Test notification", subtitle: "",
                body: "Hello from the Testing page.", isFromPhone: false)
        }
        environment.notifications.received.send(notification)
    }

    enum DeviceSample { case earbuds, longName, lowBattery, headphones, noBattery }

    func showDevice(_ sample: DeviceSample) {
        perform { [weak self] in
            typealias Level = BluetoothDeviceInfo.Level
            let name: String
            let symbol: String
            var levels: [Level]
            switch sample {
            case .earbuds:
                (name, symbol) = ("AirPods Pro", "airpodspro")
                levels = [Level(label: "L", percent: 82), Level(label: "R", percent: 78), Level(label: "Case", percent: 64)]
            case .longName:
                (name, symbol) = ("Francesco's Extraordinarily Long Named AirPods Pro", "airpodspro")
                levels = [Level(label: "L", percent: 82), Level(label: "R", percent: 78), Level(label: "Case", percent: 9)]
            case .lowBattery:
                (name, symbol) = ("AirPods Pro", "airpodspro")
                levels = [Level(label: "L", percent: 12), Level(label: "R", percent: 7), Level(label: "Case", percent: 100)]
            case .headphones:
                (name, symbol) = ("AirPods Max", "airpodsmax")
                levels = [Level(label: "", percent: 56)]
            case .noBattery:
                (name, symbol) = ("Magic Keyboard", "keyboard")
                levels = []
            }
            self?.environment.bluetooth.connected.send(BluetoothDeviceInfo(
                id: "cutout-test-device", name: name, isConnected: true, symbolName: symbol, levels: levels))
        }
    }

    func showSpotlight() {
        perform { [weak self] in self?.environment.addons.perform("toggle", on: AddonIDs.spotlight) }
    }

    func showScreenshot() {
        perform { [weak self] in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Cutout Test Screenshot.png")
            let image = Self.picture(size: NSSize(width: 640, height: 400), from: .systemIndigo, to: .systemTeal)
            guard let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
                  (try? png.write(to: url)) != nil else { return }
            self?.environment.screenshots.announceTest(ScreenshotItem(url: url, date: Date()))
        }
    }

    func showCharging() {
        ask(.charging)
    }

    /// The warning for text that looked private and wasn't kept.
    func showClipboardWarning() {
        perform { [weak self] in self?.environment.addons.perform("testWarning", on: AddonIDs.clipboard) }
    }

    /// Goes through the same door as the coding agents' hooks, sounds included.
    func showAgentAlert(_ kind: AgentEventKind) {
        perform { [weak self] in
            guard let self else { return }
            self.count += 1
            let title: String
            switch kind {
            case .accessRequest: title = "needs approval"
            case .failed: title = "task failed"
            default: title = "task completed"
            }
            // The number keeps repeats from being thrown away as duplicates.
            self.environment.agents.publish(source: "claude", kind: kind,
                                            title: Self.agentTitlePrefix + title,
                                            message: "From the Testing page (\(self.count))")
        }
    }

    /// Only clears an alert that came from here.
    func dismissAgentAlert() {
        guard let event = environment.agents.currentEvent,
              event.title.hasPrefix(Self.agentTitlePrefix) else { return }
        environment.agents.publish(source: event.source, kind: .clear)
    }

    // MARK: - System indicators

    func showIndicator(_ kind: StatusHUDKind) {
        ask(.hud(kind))
    }

    func showNetwork(_ kind: NetworkStatusKind, hasLongName: Bool = false) {
        perform { [weak self] in
            let name = hasLongName ? "The Really Long Coffee Shop Guest Network 5G" : "Home Wi-Fi"
            self?.environment.network.setTestEvent(NetworkStatusEvent(kind: kind, networkName: name))
            self?.islandRequests.send(.network)
        }
    }

    // MARK: - Calls, music and timers

    func startCall(elapsed: TimeInterval, hasLongName: Bool = false) {
        perform { [weak self] in
            let name = hasLongName ? "Video Meetings For Very Large Organisations" : "Test Call"
            self?.environment.calls.showTest(appName: name, elapsed: elapsed)
            self?.isTestingCall = true
        }
    }

    func endCall() {
        environment.calls.endTest()
        isTestingCall = false
    }

    func playSong(_ sample: SongSample) {
        perform { [weak self] in
            guard let self else { return }
            let isLong = sample == .long
            let artwork = sample == .noArtwork
                ? nil
                : Self.picture(size: NSSize(width: 600, height: 600),
                               from: isLong ? .systemOrange : .systemPink, to: .systemPurple)
            self.environment.music.showTest(
                title: isLong ? "An Unreasonably Long Song Title That Goes On And On (Remastered 2026 Deluxe Version)"
                    : "Test Song",
                artist: isLong ? "The Band With The Longest Name In The World feat. Several Other Artists"
                    : "Test Artist",
                album: "Test Album", artwork: artwork)
            self.isTestingSong = true
        }
    }

    func stopSong() {
        environment.music.endTest()
        isTestingSong = false
    }

    func startTimer(_ kind: TimerKind, length: TimeInterval = 0, elapsed: TimeInterval = 0) {
        perform { [weak self] in
            guard let self,
                  let id = self.environment.timer.addTest(kind, length: length, elapsed: elapsed) else { return }
            self.timerIDs.append(id)
        }
    }

    /// Leaves your own timers alone.
    func removeTimers() {
        timerIDs.forEach { environment.timer.remove($0) }
        timerIDs = []
    }

    // MARK: - Weather and battery

    func showWeather() {
        environment.weather.showTest(forecast(), place: WeatherPlace(
            id: -1,
            name: usesLongPlaceName ? "Llanfairpwllgwyngyllgogerychwyrndrobwll" : "Test City",
            latitude: 0, longitude: 0, country: "Testing", admin1: nil))
        isTestingWeather = true
    }

    func showRealWeather() {
        environment.weather.endTest()
        isTestingWeather = false
    }

    /// Called as the weather choices change, so a test already showing follows them.
    func updateWeather() {
        // Choosing a real city in the Weather settings ends a test without telling this.
        isTestingWeather = environment.weather.isShowingTest
        if isTestingWeather { showWeather() }
    }

    private func forecast() -> WeatherForecast {
        let now = Date().timeIntervalSince1970
        let degrees = Double(temperature)
        let code: Int = sky.code
        let day: Int = isNight ? 0 : 1

        let current = WeatherForecast.Current(
            temperature_2m: degrees, relative_humidity_2m: 100, apparent_temperature: degrees + 3,
            is_day: day, weather_code: code, wind_speed_10m: 128)

        var hourTimes: [Double] = []
        var hourDegrees: [Double?] = []
        var hourRain: [Int?] = []
        for hour in 0..<7 {
            hourTimes.append(now + Double(hour) * 3600)
            hourDegrees.append(degrees - Double(hour))
            hourRain.append(100 - hour * 15)
        }
        let hourly = WeatherForecast.Hourly(
            time: hourTimes, temperature_2m: hourDegrees,
            weather_code: Array(repeating: code, count: 7), precipitation_probability: hourRain,
            is_day: Array(repeating: day, count: 7))

        var dayTimes: [Double] = []
        var highs: [Double?] = []
        var lows: [Double?] = []
        for index in 0..<4 {
            dayTimes.append(now + Double(index) * 86_400)
            highs.append(degrees + Double(index))
            lows.append(degrees - 12 - Double(index))
        }
        let daily = WeatherForecast.Daily(
            time: dayTimes, weather_code: Array(repeating: code, count: 4),
            temperature_2m_max: highs, temperature_2m_min: lows)

        return WeatherForecast(utc_offset_seconds: TimeZone.current.secondsFromGMT(),
                               current: current, hourly: hourly, daily: daily)
    }

    /// Plugging in this way also brings up the charging popup, as a real charger would.
    func showBattery() {
        environment.battery.showTest(level: Int(batteryLevel), isCharging: batteryIsCharging)
        isTestingBattery = true
    }

    func showRealBattery() {
        environment.battery.endTest()
        isTestingBattery = false
    }

    // MARK: - The island

    func hideIsland() {
        ask(.hide(seconds: 5))
    }

    func openIsland() {
        ask(.open)
    }

    /// Puts everything made up here back to the real thing.
    func reset() {
        pending?.cancel()
        pending = nil
        isWaiting = false
        burst?.cancel()
        dismissAgentAlert()
        endCall()
        stopSong()
        removeTimers()
        showRealWeather()
        showRealBattery()
    }

    private static func picture(size: NSSize, from start: NSColor, to end: NSColor) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        NSGradient(starting: start, ending: end)?.draw(in: NSRect(origin: .zero, size: size), angle: -45)
        image.unlockFocus()
        return image
    }
}
