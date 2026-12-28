//
//  TestingSettingsPage.swift
//  Cutout
//

import SwiftUI

/// Buttons that make things happen on the island, for checking how it copes.
struct TestingSettingsPage: View {
    @ObservedObject var testing: TestingCenter
    @ObservedObject var addons: AddonManager

    private static let temperatures = [-40, 0, 32, 72, 100, 118]

    var body: some View {
        SettingsPage(SettingsCategory.testing.title) {
            if testing.hasTestValues {
                SettingsSection {
                    SettingsNoticeRow(message: "Simulated values are showing in the island in place of real ones.")
                    SettingsRow("Stop Simulating") {
                        Button("Reset All") { testing.reset() }.mainSettingsButton()
                    }
                }
            }
            general
            popups
            indicators
            activities
            weather
            battery
        }
        .controlSize(.small)
    }

    private var general: some View {
        SettingsSection {
            SettingsRow("Delay", detail: testing.isWaiting
                        ? "Waiting…"
                        : "Time to move the pointer or switch apps before something happens.") {
                SettingsSegmentedControl(title: "Delay", options: [0, 3, 8],
                                         label: { $0 == 0 ? "None" : "\($0) s" },
                                         selection: $testing.delay)
            }
            SettingsRow("Island") {
                HStack {
                    Button("Open") { testing.openIsland() }
                    Button("Hide for 5 s") { testing.hideIsland() }
                }
            }
            SettingsRow("Reset", detail: testing.hasTestValues
                        ? "Test values are showing in place of real ones."
                        : "Everything is showing real values.") {
                Button("Reset All") { testing.reset() }
            }
        } footer: {
            SettingsFooter("Nothing on this page is saved. Quitting Cutout also clears it.")
        }
    }

    private var popups: some View {
        SettingsSection("Popups") {
            SettingsRow("Notification") {
                Menu("Show") {
                    Button("Short") { testing.showNotification(.short) }
                    Button("Very Long Text") { testing.showNotification(.long) }
                    Button("From iPhone") { testing.showNotification(.phone) }
                    Button("Three in a Row") { testing.showNotification(.burst) }
                    Button("Alert With a Button") { testing.showNotification(.update) }
                    Button("Alert With Three Buttons") { testing.showNotification(.choices) }
                }
                .fixedSize()
            }
            SettingsRow("Bluetooth Device") {
                Menu("Show") {
                    Button("Earbuds (Left, Right, Case)") { testing.showDevice(.earbuds) }
                    Button("Earbuds, Low Battery") { testing.showDevice(.lowBattery) }
                    Button("Long Name") { testing.showDevice(.longName) }
                    Button("Headphones (One Battery)") { testing.showDevice(.headphones) }
                    Button("No Battery Level") { testing.showDevice(.noBattery) }
                }
                .fixedSize()
            }
            if addons.isInstalled(AddonIDs.spotlight) {
                SettingsRow("Search", detail: "Works whatever the Spotlight setting is.") {
                    Button("Show") { testing.showSpotlight() }
                }
            }
            SettingsRow("Screenshot") {
                Button("Show") { testing.showScreenshot() }
            }
            if addons.isInstalled(AddonIDs.clipboard) {
                SettingsRow("Clipboard Warning", detail: "Unsaved sensitive text.") {
                    Button("Show") { testing.showClipboardWarning() }
                }
            }
            SettingsRow("Charging", detail: "Uses the current level.") {
                Button("Show") { testing.showCharging() }
            }
            SettingsRow("Claude Code Alert", detail: "Plays your enabled sounds.") {
                HStack {
                    Menu("Show") {
                        Button("Needs Approval") { testing.showAgentAlert(.accessRequest) }
                        Button("Completed") { testing.showAgentAlert(.completed) }
                        Button("Failed") { testing.showAgentAlert(.failed) }
                    }
                    .fixedSize()
                    Button("Dismiss") { testing.dismissAgentAlert() }
                }
            }
        }
    }

    private var indicators: some View {
        SettingsSection("System Indicators") {
            SettingsRow("Volume and Brightness", detail: "Shows current levels.") {
                HStack {
                    Button("Volume") { testing.showIndicator(.volume) }
                    Button("Brightness") { testing.showIndicator(.brightness) }
                }
            }
            SettingsRow("Focus") {
                HStack {
                    Button("On") { testing.showIndicator(.focus(isActive: true)) }
                    Button("Off") { testing.showIndicator(.focus(isActive: false)) }
                }
            }
            SettingsRow("Network") {
                Menu("Show") {
                    Button("Wi-Fi Connected") { testing.showNetwork(.wifiConnected) }
                    Button("Wi-Fi, Long Name") { testing.showNetwork(.wifiConnected, hasLongName: true) }
                    Button("Personal Hotspot") { testing.showNetwork(.personalHotspot) }
                    Button("Internet Restored") { testing.showNetwork(.internetRestored) }
                    Button("No Internet") { testing.showNetwork(.noInternet) }
                    Button("Disconnected") { testing.showNetwork(.disconnected) }
                    Button("Wi-Fi Off") { testing.showNetwork(.wifiOff) }
                }
                .fixedSize()
            }
        }
    }

    private var activities: some View {
        SettingsSection("Calls, Music and Timers") {
            SettingsRow("Call", detail: "Choose its length.") {
                HStack {
                    Menu("Start") {
                        Button("Just Started") { testing.startCall(elapsed: 0) }
                        Button("50 Seconds, Turns to Minutes") { testing.startCall(elapsed: 50) }
                        Button("12 Minutes") { testing.startCall(elapsed: 12 * 60) }
                        Button("59:50, Turns to Hours") { testing.startCall(elapsed: 3590) }
                        Button("11 Hours") { testing.startCall(elapsed: 11 * 3600 + 59 * 60) }
                        Button("Long App Name") { testing.startCall(elapsed: 754, hasLongName: true) }
                    }
                    .fixedSize()
                    Button("End") { testing.endCall() }
                        .disabled(!testing.isTestingCall)
                }
            }
            SettingsRow("Song", detail: "Needs Now Playing on.") {
                HStack {
                    Menu("Play") {
                        Button("Normal") { testing.playSong(.normal) }
                        Button("Very Long Names") { testing.playSong(.long) }
                        Button("No Artwork") { testing.playSong(.noArtwork) }
                    }
                    .fixedSize()
                    Button("Stop") { testing.stopSong() }
                        .disabled(!testing.isTestingSong)
                }
            }
            SettingsRow("Timers", detail: "Removes only test timers.") {
                HStack {
                    Menu("Start") {
                        Button("Ends in 5 Seconds") { testing.startTimer(.countdown, length: 5) }
                        Button("90 Minutes") { testing.startTimer(.countdown, length: 90 * 60) }
                        Button("Stopwatch at 59:50") { testing.startTimer(.stopwatch, elapsed: 3590) }
                        Button("Stopwatch at 10 Hours") { testing.startTimer(.stopwatch, elapsed: 36_000) }
                    }
                    .fixedSize()
                    Button("Remove") { testing.removeTimers() }
                        .disabled(testing.timerIDs.isEmpty)
                }
            }
        }
    }

    private var weather: some View {
        SettingsSection("Weather") {
            SettingsRow("Sky") {
                Picker("Sky", selection: $testing.sky) {
                    ForEach(TestingCenter.Sky.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow("Temperature", detail: "In your chosen unit.") {
                Picker("Temperature", selection: $testing.temperature) {
                    ForEach(Self.temperatures, id: \.self) { Text("\($0)°").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow("Night") {
                Toggle("Night", isOn: $testing.isNight)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            SettingsRow("Long City Name") {
                Toggle("Long City Name", isOn: $testing.usesLongPlaceName)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            SettingsRow("Test Weather") {
                HStack {
                    Button("Show") { testing.showWeather() }
                    Button("Use Real Weather") { testing.showRealWeather() }
                        .disabled(!testing.isTestingWeather)
                }
            }
        } footer: {
            SettingsFooter("Needs the Weather tab switched on.")
        }
        // @Published values are stored by the time the view sees the change.
        .onChange(of: testing.sky) { testing.updateWeather() }
        .onChange(of: testing.temperature) { testing.updateWeather() }
        .onChange(of: testing.isNight) { testing.updateWeather() }
        .onChange(of: testing.usesLongPlaceName) { testing.updateWeather() }
        .onAppear { testing.updateWeather() }
    }

    private var battery: some View {
        SettingsSection("Battery") {
            SettingsRow("Level") {
                HStack(spacing: 8) {
                    Slider(value: $testing.batteryLevel, in: 0...100)
                        .frame(width: SettingsMetrics.sliderWidth)
                        .accessibilityLabel("Test battery level")
                    Text("\(Int(testing.batteryLevel))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: SettingsMetrics.sliderValueWidth, alignment: .trailing)
                }
            }
            SettingsRow("Charging") {
                Toggle("Charging", isOn: $testing.batteryIsCharging)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            SettingsRow("Test Battery") {
                HStack {
                    Button("Apply") { testing.showBattery() }
                    Button("Use Real Battery") { testing.showRealBattery() }
                        .disabled(!testing.isTestingBattery)
                }
            }
        }
    }
}
