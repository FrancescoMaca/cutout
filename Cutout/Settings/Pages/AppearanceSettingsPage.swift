import SwiftUI

/// How the island looks, with an island beside the controls that shows it.
struct AppearanceSettingsPage: View {
    @ObservedObject var settings: SettingsManager

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @State private var state = PreviewState.expanded

    enum PreviewState: String, CaseIterable, Identifiable {
        case idle = "Idle", live = "Live Activity", hover = "Hover", expanded = "Expanded"
        var id: String { rawValue }
    }

    /// There's only glass to adjust when something is drawn with it.
    private var usesGlass: Bool {
        settings.islandTheme.isGlass || settings.songGlowOnMusic
    }

    private var isDefault: Bool {
        settings.islandTheme == .smoked && settings.edgeColor == .automatic && settings.edgeClearance == 3
            && settings.songGlowOnMusic && settings.glassClarity == 0.6
    }

    var body: some View {
        SettingsPage(SettingsCategory.customization.title) {
            VStack(spacing: 10) {
                AppearancePreview(settings: settings, state: state)
                Picker("Preview", selection: $state) {
                    ForEach(PreviewState.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented)
            }

            SettingsSection("Material") {
                SettingsRowContainer(anchor: .islandStyle) {
                    SettingsAppearancePicker(selection: $settings.islandTheme, clarity: settings.glassClarity)
                        .padding(.vertical, 7)
                }
                SettingsSlider(setting: .transparency, value: $settings.glassClarity, range: 0...1,
                               step: 0.01, text: "\(Int((settings.glassClarity * 100).rounded()))%")
                    .disabled(!usesGlass)
                SettingsToggle(.hoverPreview, isOn: $settings.glassOnPreview)
                    .disabled(!usesGlass)
                if reduceTransparency && usesGlass {
                    SettingsNoticeRow(message: "Reduce Transparency is on in macOS, so the island stays black.")
                }
            } footer: {
                SettingsFooter(usesGlass ? "Higher is more see-through. The closed island stays black."
                                         : "Transparency applies to Tinted and Frosted, and to the artwork tint. The closed island stays black.")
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

            SettingsSection("Content") {
                SettingsToggle(.artworkTint, isOn: $settings.songGlowOnMusic)
            }

            SettingsSection {
                SettingsResetRow(title: "Reset Appearance to Defaults", isDefault: isDefault) {
                    settings.islandTheme = .smoked
                    settings.edgeColor = .automatic
                    settings.edgeClearance = 3
                    settings.songGlowOnMusic = true
                    settings.glassClarity = 0.6
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: usesGlass)
    }
}

/// The island as it is set up, in the state chosen.
private struct AppearancePreview: View {
    @ObservedObject var settings: SettingsManager
    let state: AppearanceSettingsPage.PreviewState

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency

    private var size: CGSize {
        switch state {
        case .idle: return CGSize(width: 150, height: 26)
        case .live: return CGSize(width: 230, height: 30)
        case .hover: return CGSize(width: 280, height: 62)
        case .expanded: return CGSize(width: 340, height: 120)
        }
    }

    /// Only the open island is glass. The preview that shows on hover is when the setting says so.
    private var glass: Bool {
        guard !reduceTransparency else { return false }
        switch state {
        case .idle, .live: return false
        case .hover: return settings.glassOnPreview && settings.islandTheme.isGlass
        case .expanded: return settings.islandTheme.isGlass
        }
    }

    private var edge: Color? {
        switch settings.edgeColor {
        case .off: return nil
        case .automatic: return state == .idle ? nil : .pink
        case .white: return .white
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        case .green: return .green
        case .orange: return .orange
        }
    }

    var body: some View {
        let radius: CGFloat = min(state == .idle ? 10 : 18, size.height / 2.53)
        let shape = IslandShape(cornerRadius: radius)
        let shade = IslandGlassShade(theme: settings.islandTheme, clarity: settings.glassClarity, solidHeight: 20, tint: .pink)

        SettingsPreviewStage(height: 170, label: "Preview of the \(state.rawValue.lowercased()) island") {
            ZStack(alignment: .top) {
                if glass {
                    Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                    Color.black.mask(alignment: .top) { shade.fade }
                    shade.padding(.top, 20)
                } else {
                    Color.black
                }
                if state != .idle && settings.songGlowOnMusic {
                    LinearGradient(colors: [.clear, Color.pink.opacity(0.28)], startPoint: .top, endPoint: .bottom)
                }
                // The ears are part of the shape, so what it shows sits inside them.
                content.padding(.horizontal, radius)
            }
            .frame(width: size.width + 2 * radius, height: size.height)
            .clipShape(shape)
            .overlay {
                if let edge {
                    shape.stroke(edge, lineWidth: max(1, settings.edgeClearance / 2))
                        .blur(radius: 1.2).opacity(0.9)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.85), value: state)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .idle:
            EmptyView()
        case .live:
            HStack {
                RoundedRectangle(cornerRadius: 4).fill(Color.pink).frame(width: 18, height: 18)
                Spacer()
                HStack(spacing: 2) {
                    ForEach(0..<4, id: \.self) { Capsule().fill(Color.green).frame(width: 2, height: CGFloat(6 + ($0 % 3) * 4)) }
                }
            }.padding(.horizontal, 14)
        case .hover:
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 6).fill(Color.pink).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(.white.opacity(0.9)).frame(width: 90, height: 5)
                    Capsule().fill(.white.opacity(0.45)).frame(width: 60, height: 5)
                }
                Spacer()
            }.padding(.horizontal, 16).padding(.top, 8)
        case .expanded:
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.pink).frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(.white.opacity(0.9)).frame(width: 100, height: 5)
                        Capsule().fill(.white.opacity(0.45)).frame(width: 64, height: 5)
                    }
                    Spacer()
                }
                Capsule().fill(.white.opacity(0.3)).frame(height: 4)
                HStack(spacing: 22) {
                    Image(systemName: "backward.fill"); Image(systemName: "pause.fill"); Image(systemName: "forward.fill")
                }
                .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            }.padding(.horizontal, 18).padding(.top, 24)
        }
    }
}
