//
//  SettingsSidebar.swift
//  Cutout
//

import SwiftUI
import AppKit

/// Search on top of the list of categories, over the standard sidebar material.
struct SettingsSidebar: View {
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject var addons: AddonManager

    private var isSearching: Bool {
        !navigation.query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(spacing: 6) {
            SettingsSearchField(prompt: "Search", text: $navigation.query) {
                if let first = SettingsSearchResult.matching(navigation.query, addons: addons.installed).first {
                    navigation.open(first)
                }
            }
            .padding(.horizontal, 10)
            // Clears the window buttons, which sit inside the glass.
            .padding(.top, 40)

            if isSearching {
                results
            } else {
                categories
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SidebarGlass() }
        // The glass floats inside the window, the way System Settings draws its sidebar.
        .padding(.leading, 8)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .padding(.trailing, 2)
        .ignoresSafeArea()
    }

    private var selection: Binding<SettingsDestination?> {
        Binding(
            get: { navigation.destination },
            // There is always a page showing, so clicking empty space changes nothing.
            set: { destination in
                if let destination { navigation.show(destination) }
            }
        )
    }

    private var categories: some View {
        List(selection: selection) {
            ForEach(SettingsCategory.groups) { group in
                Section(group.title) {
                    rows(group.categories)
                }
            }
            if !addons.installed.isEmpty {
                Section("Add-ons") {
                    ForEach(addons.installed) { addon in
                        row(title: addon.name, symbol: addon.symbol, color: addon.color)
                            .tag(SettingsDestination.addon(addon.id))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 34)
    }

    private func rows(_ group: [SettingsCategory]) -> some View {
        ForEach(group) { category in
            row(title: category.title, symbol: category.symbolName, color: category.color)
                .tag(SettingsDestination.category(category))
        }
    }

    private func row(title: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 8) {
            SettingsIcon(symbol: symbol, color: color, size: SettingsMetrics.sidebarIconSize)
            Text(title)
                .font(SettingsMetrics.labelFont)
                .lineLimit(1)
        }
        .frame(height: 28)
    }

    // MARK: - Search results

    private var results: some View {
        let found = SettingsSearchResult.matching(navigation.query, addons: addons.installed)
        let selection = Binding<String?>(
            get: { navigation.selectedResult },
            set: { id in
                if let result = found.first(where: { $0.id == id }) { navigation.open(result) }
            }
        )

        return Group {
            if found.isEmpty {
                Text("No Results")
                    .font(SettingsMetrics.labelFont)
                    .foregroundStyle(.secondary)
                    .padding(.top, 20)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                List(selection: selection) {
                    ForEach(found) { result in
                        resultRow(result)
                            .tag(result.id)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func icon(of result: SettingsSearchResult) -> (symbol: String, color: Color) {
        switch result.destination {
        case .category(let category): return (category.symbolName, category.color)
        case .addon(let id):
            let addon = addons.installed.first { $0.id == id }
            return (addon?.symbol ?? "puzzlepiece.extension.fill", addon?.color ?? .gray)
        }
    }

    private func resultRow(_ result: SettingsSearchResult) -> some View {
        let look = icon(of: result)
        return HStack(spacing: 8) {
            SettingsIcon(symbol: look.symbol, color: look.color, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                switch result {
                case .category(let category):
                    Text(category.title)
                        .font(SettingsMetrics.labelFont)
                case .setting(let setting):
                    Text(setting.title)
                        .font(SettingsMetrics.labelFont)
                    Text(setting.category.title)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                case .addon(let id):
                    Text(addons.installed.first { $0.id == id }?.name ?? "Add-on")
                        .font(SettingsMetrics.labelFont)
                case .addonSetting(let id, let title):
                    Text(title)
                        .font(SettingsMetrics.labelFont)
                    Text(addons.installed.first { $0.id == id }?.name ?? "Add-on")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
        }
        .frame(minHeight: 30)
        .accessibilityElement(children: .combine)
    }
}

/// A white symbol on a rounded square of the category's color.
private struct SettingsIcon: View {
    let symbol: String
    let color: Color
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient,
                        in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A rounded pane of glass with a soft tint that fades from blue at the top to teal below.
private struct SidebarGlass: View {
    /// The window's own corner less the 8 points the glass sits inside it, so that the two curves
    /// run side by side. macOS 26 windows are much rounder (about 26), as in System Settings.
    static let radius: CGFloat = {
        if #available(macOS 26.0, *) { return 20 }
        return 9
    }()

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        let tint = LinearGradient(
            colors: [Color(red: 0.25, green: 0.42, blue: 0.80), Color(red: 0.10, green: 0.55, blue: 0.55)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )

        ZStack {
            if reduceTransparency {
                shape.fill(Color(nsColor: .controlBackgroundColor))
            } else {
                glass(shape)
            }
            shape.fill(tint).opacity(scheme == .dark ? 0.30 : 0.16)
            shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(scheme == .dark ? 0.22 : 0.5), Color.white.opacity(0.05)],
                    startPoint: .top, endPoint: .bottom
                ),
                lineWidth: 1
            )
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
    }

    @ViewBuilder
    private func glass(_ shape: RoundedRectangle) -> some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape.fill(.ultraThinMaterial)
        }
    }
}
