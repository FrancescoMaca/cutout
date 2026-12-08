//
//  SettingsStyle.swift
//  Cutout
//

import SwiftUI

/// The sizes, type and colors every part of the settings window shares.
/// Colors are built from semantic ones, so they follow light and dark appearance.
enum SettingsMetrics {
    static let pageTitleFont = Font.system(size: 21, weight: .semibold)
    static let sectionTitleFont = Font.system(size: 13, weight: .semibold)
    static let labelFont = Font.system(size: 13)
    static let detailFont = Font.system(size: 11)

    /// The room a page's title gets at the top of the window. It is more than the title bar's
    /// height, which would leave the title cramped.
    static let headerHeight: CGFloat = 48
    static let pageMargin: CGFloat = 22
    static let contentMaxWidth: CGFloat = 600
    static let sectionSpacing: CGFloat = 22
    /// Between a group and its title or footer.
    static let captionSpacing: CGFloat = 7
    static let rowHeight: CGFloat = 43
    static let rowPadding: CGFloat = 14
    static let cornerRadius: CGFloat = 11

    static let sidebarWidth: CGFloat = 228
    static let sidebarIconSize: CGFloat = 24

    static let sliderWidth: CGFloat = 150
    /// Wide enough for the longest value beside a slider, so every slider lines up.
    static let sliderValueWidth: CGFloat = 46

    /// The switch size used on every page.
    static let switchSize = ControlSize.small

    static let groupFill = Color.primary.opacity(0.04)
    static let separator = Color(nsColor: .separatorColor)
}

extension View {
    /// The button that matters most in its row, filled with color.
    @ViewBuilder
    func mainSettingsButton() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}
