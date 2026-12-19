import SwiftUI
import Combine

struct MusicSettingsPage: View {
    @ObservedObject var settings: SettingsManager

    /// The monitor also publishes the bar levels many times a second, so the page
    /// listens to this one value instead of watching the whole monitor.
    @State var tapFailed = false

    init(settings: SettingsManager) {
        self.settings = settings
    }

    var body: some View {
        SettingsPage(SettingsCategory.music.title) {
            SettingsSection("Music") {
                SettingsToggle(.nowPlaying, isOn: $settings.showMusic)
                SettingsToggle(.audioVisualizer, isOn: $settings.reactiveBars)
                    .disabled(!settings.showMusic)
                if settings.showMusic && settings.reactiveBars {
                    audioAccess
                }
                SettingsSlider(setting: .trackPreview, value: $settings.musicPreviewDuration,
                               range: 1...5, step: 0.5,
                               text: String(format: "%.1f s", settings.musicPreviewDuration))
                SettingsToggle(.spotifyShuffle, isOn: $settings.enableSpotifyAppleScriptControl)
                if LyricsTranslation.isAvailable {
                    SettingsPicker(.lyricsTranslation, selection: $settings.lyricsTranslation) {
                        Text("Off").tag("")
                        Divider()
                        ForEach(LyricsTranslation.languages, id: \.code) { language in
                            Text(language.name).tag(language.code)
                        }
                    }
                }
            }

            SettingsSection("Battery") {
                SettingsToggle(.batteryStatus, isOn: $settings.showBattery)
                SettingsStepper(setting: .lowBattery, value: $settings.lowBatteryThreshold,
                                range: 5...50, step: 5, text: "\(settings.lowBatteryThreshold)%")
            } footer: {
                SettingsFooter("For the closed island, use Idle Display.")
            }
        }
        .onReceive(AudioLevelMonitor.shared.$failedToStart.removeDuplicates()) { tapFailed = $0 }
    }

    /// macOS has no way to ask whether an app may record system audio, so this never says
    /// it's granted. It reports a tap that wouldn't start, and otherwise just offers help.
    @ViewBuilder
    private var audioAccess: some View {
        if tapFailed {
            SettingsPermissionRow(
                name: "System Audio", status: .unavailable,
                message: "Audio capture couldn't start, so the visualizer uses its standard animation. Check that Cutout is allowed under Screen & System Audio Recording.",
                actionTitle: "Open Privacy Settings",
                action: { PrivacyPane.audioRecording.open() }
            )
        } else {
            SettingsRowContainer {
                HStack {
                    Text("If the bars stay flat, allow Cutout under Screen & System Audio Recording.")
                        .font(SettingsMetrics.detailFont)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Button("Open Privacy Settings") { PrivacyPane.audioRecording.open() }
                        .buttonStyle(.link)
                        .font(SettingsMetrics.detailFont)
                        .fixedSize()
                }
            }
        }
    }
}
