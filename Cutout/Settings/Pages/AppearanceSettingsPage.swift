import SwiftUI

/// How the open island looks.
struct AppearanceSettingsPage: View {
    @ObservedObject var settings: SettingsManager

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency

    /// There's only glass to adjust when something is drawn with it.
    private var usesGlass: Bool {
        settings.islandTheme.isGlass || settings.songGlowOnMusic
    }

    var body: some View {
        SettingsPage(SettingsCategory.customization.title) {
            SettingsSection(SettingID.islandStyle.title) {
                SettingsRowContainer(anchor: .islandStyle) {
                    SettingsAppearancePicker(selection: $settings.islandTheme, clarity: settings.glassClarity)
                        .padding(.vertical, 7)
                }
            } footer: {
                SettingsFooter("The closed island stays black.")
            }

            SettingsSection("Edge") {
                SettingsPicker(.edgeColor, selection: $settings.edgeColor) {
                    ForEach(IslandEdgeColor.allCases) { Text($0.title).tag($0) }
                }
                SettingsSlider(setting: .edgeClearance, value: $settings.edgeClearance, range: 1...8,
                               step: 1, text: "\(Int(settings.edgeClearance)) pt")
                    .disabled(settings.edgeColor == .off)
            } footer: {
                SettingsFooter("Automatic uses artwork color for music, green for calls and orange for timers.")
            }

            SettingsSection("Now Playing") {
                SettingsToggle(.artworkTint, isOn: $settings.songGlowOnMusic)
            }

            if usesGlass {
                SettingsSection("Transparency") {
                    SettingsSlider(setting: .transparency, value: $settings.glassClarity, range: 0...1,
                                   step: 0.01, text: "\(Int((settings.glassClarity * 100).rounded()))%")
                    SettingsToggle(.hoverPreview, isOn: $settings.glassOnPreview)
                    if reduceTransparency {
                        SettingsNoticeRow(message: "Reduce Transparency is on in macOS, so the island stays black.")
                    }
                }
                .transition(.opacity.combined(with: .offset(y: -8)))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: usesGlass)
    }
}
