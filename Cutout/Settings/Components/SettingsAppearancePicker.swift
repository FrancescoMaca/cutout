//
//  SettingsAppearancePicker.swift
//  Cutout
//

import SwiftUI

/// The island's styles side by side, as System Settings shows appearances.
struct SettingsAppearancePicker: View {
    @Binding var selection: IslandTheme
    let clarity: Double

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(IslandTheme.backgrounds) { theme in
                AppearanceTile(theme: theme, clarity: clarity, isSelected: selection == theme) {
                    selection = theme
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// One style, shown as a small open island over a stand-in for the desktop.
private struct AppearanceTile: View {
    let theme: IslandTheme
    let clarity: Double
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview
                    .frame(height: 96)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    // The chosen one gets an outline that stands a little off the picture.
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
                    }

                HStack(spacing: 4) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(theme.title)
                        .foregroundStyle(isSelected ? Color.primary : .secondary)
                }
                .font(.system(size: 12, weight: isSelected ? .medium : .regular))
            }
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isSelected)
        }
        .buttonStyle(.plain)
        .help(theme.detail)
        .accessibilityLabel(theme.title)
        .accessibilityHint(theme.detail)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var preview: some View {
        ZStack(alignment: .top) {
            wallpaper

            notch
                .padding(.horizontal, 14)
                .frame(height: 78)
        }
    }

    /// Bright shapes, so that it's plain how much each theme lets through.
    private var wallpaper: some View {
        ZStack {
            LinearGradient(colors: [.blue, .purple, .orange],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(.yellow)
                .frame(width: 54, height: 54)
                .offset(x: -48, y: 14)
            Capsule()
                .fill(.white.opacity(0.85))
                .frame(width: 120, height: 14)
                .rotationEffect(.degrees(-14))
                .offset(x: 38, y: 24)
        }
    }

    private var notch: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18)
        let shade = IslandGlassShade(theme: theme, clarity: clarity, solidHeight: 20, tint: .pink)

        return ZStack(alignment: .top) {
            if theme.isGlass {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                Color.black
                    .mask(alignment: .top) { shade.fade }
                shade
                    .padding(.top, 20)
            } else {
                Color.black
            }

            miniature
        }
        .clipShape(shape)
    }

    /// A suggestion of what is on the music page.
    private var miniature: some View {
        VStack(spacing: 9) {
            HStack(spacing: 7) {
                Circle()
                    .fill(.white.opacity(0.75))
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(.white.opacity(0.9)).frame(width: 70, height: 4)
                    Capsule().fill(.white.opacity(0.45)).frame(width: 46, height: 4)
                }
                Spacer(minLength: 0)
            }
            Capsule().fill(.white.opacity(0.35)).frame(height: 4)
            HStack(spacing: 16) {
                Image(systemName: "backward.fill")
                Image(systemName: "pause.fill")
                Image(systemName: "forward.fill")
            }
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.top, 22)
    }
}
