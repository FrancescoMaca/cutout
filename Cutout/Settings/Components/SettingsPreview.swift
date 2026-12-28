//
//  SettingsPreview.swift
//  Cutout
//
//  The pieces the pages draw their previews from: a stand-in desktop, a small island to put on it,
//  tiles to choose between looks, and the icons of the apps Cutout works with.
//

import SwiftUI
import AppKit

/// A stand-in for the desktop, with room for an island at the top.
struct SettingsPreviewStage<Content: View>: View {
    var height: CGFloat = 110
    var label = "Preview"
    private let content: Content

    init(height: CGFloat = 110, label: String = "Preview", @ViewBuilder content: () -> Content) {
        self.height = height
        self.label = label
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.22, green: 0.30, blue: 0.60), Color(red: 0.55, green: 0.40, blue: 0.68),
                                    Color(red: 0.80, green: 0.55, blue: 0.55)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            content
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.cornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// The island's shape in a given size, in black, with whatever is on it.
struct MockIsland<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    var radius: CGFloat = 14
    private let content: Content

    init(width: CGFloat, height: CGFloat, radius: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.width = width
        self.height = height
        self.radius = radius
        self.content = content()
    }

    var body: some View {
        content
            .frame(width: width, height: height)
            .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius,
                                                           style: .continuous))
    }
}

/// A short line of what an island shows, in the type it uses.
struct MockLabel: View {
    let symbol: String?
    let text: String
    var tint: Color = .white

    init(_ symbol: String? = nil, _ text: String, tint: Color = .white) {
        self.symbol = symbol
        self.text = text
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
            }
            Text(text).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// One of several looks to choose between, drawn rather than described.
struct SettingsChoiceTile<Content: View>: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    private let content: Content

    init(_ title: String, isSelected: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.isSelected = isSelected
        self.action = action
        self.content = content()
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                SettingsPreviewStage(height: 64, label: title) { content.padding(.top, 8) }
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: SettingsMetrics.cornerRadius + 3, style: .continuous)
                            .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
                    }
                HStack(spacing: 4) {
                    if isSelected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                    Text(title).foregroundStyle(isSelected ? Color.primary : .secondary)
                }
                .font(.system(size: 12, weight: isSelected ? .medium : .regular))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The icon of an installed app, or a symbol if it isn't on this Mac.
struct AppIconView: View {
    let bundleIDs: [String]
    let fallback: String
    var color: Color = .gray
    var size: CGFloat = 28

    private var icon: NSImage? {
        for id in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        return nil
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: fallback)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Where something stands, as a colored dot and a word.
struct SettingsStatusLabel: View {
    enum Kind { case good, working, warning, failure, idle
        var color: Color {
            switch self {
            case .good: return .green
            case .working: return .blue
            case .warning: return .orange
            case .failure: return .red
            case .idle: return .secondary
            }
        }
    }
    let kind: Kind
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            if kind == .working {
                ProgressView().controlSize(.mini)
            } else {
                Circle().fill(kind.color).frame(width: 7, height: 7)
            }
            Text(text).font(SettingsMetrics.detailFont).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A "Reset to Defaults" row that only does something when a setting has been changed.
struct SettingsResetRow: View {
    let title: String
    let isDefault: Bool
    let action: () -> Void

    var body: some View {
        SettingsRow(title) {
            Button("Reset", action: action).disabled(isDefault)
        }
    }
}
