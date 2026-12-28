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

    @State private var configuringProvider = false

    var body: some View {
        SettingsPage(SettingsCategory.music.title) {
            SettingsSection("Now Playing") {
                SettingsToggle(.nowPlaying, isOn: $settings.showMusic)
                SettingsSlider(setting: .trackPreview, value: $settings.musicPreviewDuration,
                               range: 1...5, step: 0.5,
                               text: String(format: "%.1f s", settings.musicPreviewDuration))
                    .disabled(!settings.showMusic)
            } footer: {
                SettingsFooter("The island shows what is playing, and a short preview when the track changes.")
            }

            SettingsSection("Visualizer") {
                SettingsToggle(.audioVisualizer, isOn: $settings.reactiveBars)
                    .disabled(!settings.showMusic)
                if settings.showMusic && settings.reactiveBars {
                    audioAccess
                }
            }

            SettingsSection("Spotify") {
                SettingsToggle(.spotifyShuffle, isOn: $settings.enableSpotifyAppleScriptControl)
            }

            if LyricsTranslation.isAvailable || settings.lyricsEngine == "gemini" {
                lyrics
            }
        }
        .sheet(isPresented: $configuringProvider) { GeminiProviderSheet(settings: settings) }
        .onReceive(AudioLevelMonitor.shared.$failedToStart.removeDuplicates()) { tapFailed = $0 }
    }

    @ViewBuilder
    private var lyrics: some View {
        let on = !settings.lyricsTranslation.isEmpty
        SettingsSection("Lyrics Translation") {
            SettingsPicker(.lyricsTranslation, selection: $settings.lyricsTranslation) {
                Text("Off").tag("")
                Divider()
                ForEach(LyricsTranslation.languages, id: \.code) { language in
                    Text(language.name).tag(language.code)
                }
            }
            if on {
                SettingsRow("Translate With", detail: settings.lyricsEngine == "gemini"
                            ? nil : "Runs on your Mac. Nothing is sent anywhere.") {
                    Picker("Translate With", selection: $settings.lyricsEngine) {
                        if LyricsTranslation.isAvailable { Text("This Mac").tag("apple") }
                        Text("Online Service").tag("gemini")
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if settings.lyricsEngine == "gemini" {
                    SettingsRow("Provider", detail: providerSummary) {
                        Button("Configure…") { configuringProvider = true }
                    }
                    SettingsNoticeRow(message: "The lyrics of what you play are sent to \(providerHost) to be translated.")
                }
            }
        }
    }

    private var providerHost: String {
        URL(string: settings.geminiEndpoint)?.host ?? "the endpoint you set"
    }

    private var providerSummary: String {
        let model = settings.geminiModel.isEmpty ? "No model chosen" : settings.geminiModel
        return "\(providerHost) · \(model)"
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

/// The endpoint, model and key for translating lyrics with an online service. The key is kept in the Keychain.
private struct GeminiProviderSheet: View {
    @ObservedObject var settings: SettingsManager
    @Environment(\.dismiss) private var dismiss
    @State private var key = GeminiKeyStore.load()
    @State private var reveal = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Translation Provider").font(.system(size: 17, weight: .semibold))
            Text("Any OpenAI-compatible service, such as a local CLIProxyAPI. Lyrics are sent to the endpoint below, so only use one you trust.")
                .font(SettingsMetrics.detailFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Endpoint").gridColumnAlignment(.trailing)
                    TextField("Endpoint", text: $settings.geminiEndpoint).labelsHidden().autocorrectionDisabled()
                }
                GridRow {
                    Text("Model").gridColumnAlignment(.trailing)
                    TextField("Model", text: $settings.geminiModel).labelsHidden().autocorrectionDisabled()
                }
                GridRow {
                    Text("API Key").gridColumnAlignment(.trailing)
                    HStack(spacing: 6) {
                        Group {
                            if reveal { TextField("API Key", text: $key) } else { SecureField("API Key", text: $key) }
                        }
                        .labelsHidden()
                        Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye") }
                            .buttonStyle(.borderless).help(reveal ? "Hide the key" : "Show the key")
                        Button("Clear") { key = "" }.disabled(key.isEmpty)
                    }
                }
            }
            .textFieldStyle(.roundedBorder)

            Text(validation.text).font(SettingsMetrics.detailFont)
                .foregroundStyle(validation.isOK ? Color.secondary : Color.orange)

            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 460)
        // Half a second after the last keystroke, so typing or pasting the key
        // sends one request and not one per character.
        .task(id: key) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, key.trimmingCharacters(in: .whitespacesAndNewlines) != GeminiKeyStore.load() else { return }
            GeminiKeyStore.save(key)
            settings.geminiKeyVersion += 1
        }
    }

    private var validation: (text: String, isOK: Bool) {
        guard let url = URL(string: settings.geminiEndpoint), url.scheme?.hasPrefix("http") == true, url.host != nil
        else { return ("The endpoint needs to be a web address, starting with http:// or https://.", false) }
        if settings.geminiModel.trimmingCharacters(in: .whitespaces).isEmpty { return ("Enter the name of the model to use.", false) }
        if key.isEmpty { return ("No key is stored. Some services don't need one.", true) }
        return ("The key is kept in your Keychain, not in Cutout's settings.", true)
    }
}
