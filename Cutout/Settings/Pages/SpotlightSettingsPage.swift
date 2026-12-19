import SwiftUI

struct SpotlightSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    /// Whether macOS still has ⌘Space for itself. It takes a moment to let go.
    @State private var nativeIsOn = SpotlightShortcut.isNativeEnabled

    var body: some View {
        SettingsPage(SettingsCategory.spotlight.title) {
            SettingsSection {
                SettingsRow(.spotlightMode) {
                    SettingsSegmentedControl(
                        title: SettingID.spotlightMode.title, options: SpotlightMode.allCases,
                        label: \.title, selection: $settings.spotlightMode
                    )
                }
                if settings.spotlightMode != .native && nativeIsOn {
                    SettingsNoticeRow(message: "macOS still has ⌘Space for its own Spotlight. Turn off “Show Spotlight search” in System Settings > Keyboard > Keyboard Shortcuts > Spotlight.")
                    SettingsRow("Keyboard Shortcuts") {
                        Button("Open Settings…") { SpotlightShortcut.openKeyboardSettings() }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    SettingsFooter("On opens Cutout's search with ⌘Space. Native leaves it to macOS. Disabled leaves ⌘Space unused.")
                    SettingsFooter("While it is on, Cutout turns off the shortcut of macOS's Spotlight, and turns it back on when you choose Native or quit Cutout. Disabled keeps it off.")
                }
            }

            SettingsSection("Appearance") {
                SettingsRow(.spotlightLook) {
                    SettingsSegmentedControl(
                        title: SettingID.spotlightLook.title, options: SpotlightLook.allCases.filter { $0 != .liquid || SpotlightLook.liquidAvailable },
                        label: \.title,
                        selection: Binding(
                            get: { SpotlightLook(rawValue: settings.spotlightLook) ?? .island },
                            set: { settings.spotlightLook = $0.rawValue })
                    )
                }
                if let look = SpotlightLook(rawValue: settings.spotlightLook), look == .tinted || look == .frosted {
                    SettingsSlider(setting: .spotlightClarity, value: $settings.spotlightClarity, range: 0...1,
                                   step: 0.01, text: "\(Int((settings.spotlightClarity * 100).rounded()))%")
                }
            } footer: {
                SettingsFooter("Liquid is Apple's clear glass, which bends what is behind it (macOS 26 or later). Glass and Frosted let what is behind show through. Opaque is solid black. Like Island uses the island's background and transparency.")
            }

            SettingsSection {
                SettingsToggle(.spotlightPhoneApps, isOn: $settings.spotlightPhoneApps)
                    .disabled(settings.spotlightMode != .on)
                SettingsRow(.spotlightWebEngine) {
                    SettingsSegmentedControl(
                        title: SettingID.spotlightWebEngine.title, options: WebSearchEngine.allCases,
                        label: \.title,
                        selection: Binding(
                            get: { WebSearchEngine(rawValue: settings.spotlightWebEngine) ?? .google },
                            set: { settings.spotlightWebEngine = $0.rawValue })
                    )
                }
                .disabled(settings.spotlightMode != .on)
                SettingsRow(.spotlightRecents) {
                    Button("Clear") { RecentItems.clear() }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    SettingsFooter("Apps on this Mac come first, then files, then iPhone apps. Mac apps and files are searched on this Mac only. iPhone apps are looked up in the App Store, which sends what you type to Apple.")
                    SettingsFooter("Start with a word and a colon to search one thing: app: file: folder: video: audio: image: doc: pdf: ios: web: calc:")
                    SettingsFooter("Maths works without a prefix: sqrt(10)+4^5. Equations too: 5x+32=49x^2, x= gives x, and Tab writes it in. calc: allows anything, such as x+y=10, x-y=2.")
                }
            }
        }
        .onAppear { refresh() }
        .onChange(of: settings.spotlightMode) { _ in
            // macOS needs a moment to apply the change.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { refresh() }
        }
    }

    private func refresh() { nativeIsOn = SpotlightShortcut.isNativeEnabled }
}
