//
//  SettingsLayout.swift
//  Cutout
//
//  The page, the grouped section and the row that every settings page is built from.
//

import SwiftUI

extension EnvironmentValues {
    /// The setting a search has just led to.
    @Entry var settingsFocus: SettingID? = nil
}

/// A page: its title, at the top of the window, over a scrolling column of groups.
/// The column stops widening on a large window.
struct SettingsPage<Content: View>: View {
    private let title: String
    private let content: Content

    @Environment(\.settingsFocus) var focus
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    @State private var scrolled = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                    content
                }
                .frame(maxWidth: SettingsMetrics.contentMaxWidth, alignment: .leading)
                .padding(.horizontal, SettingsMetrics.pageMargin)
                .padding(.top, 6)
                .padding(.bottom, SettingsMetrics.pageMargin)
                .frame(maxWidth: .infinity)
            }
            .trackingScroll($scrolled)
            // The title stays put, over a blur of whatever scrolls under it.
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .task(id: focus) {
                guard let focus else { return }
                // The page may only just have appeared.
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                    proxy.scrollTo(focus, anchor: .center)
                }
            }
        }
        // The title takes the title bar's place.
        .ignoresSafeArea(.container, edges: .top)
    }

    /// A progressive blur: strongest at the top, almost none at the bottom, with a soft shadow at
    /// the very top edge. Stacked thin materials each fade out sooner than the one below, so the
    /// blur builds toward the top. Nothing is painted over the content except blur.
    private var fade: some View {
        let total = SettingsMetrics.headerHeight + 28
        return ZStack(alignment: .top) {
            ForEach(0..<4, id: \.self) { layer in
                let height = total * (1 - CGFloat(layer) * 0.22)
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .frame(height: height)
                    .mask(LinearGradient(colors: [.black, .black.opacity(0.0)],
                                         startPoint: UnitPoint(x: 0.5, y: layer == 0 ? 0.35 : 0.15), endPoint: .bottom))
            }
            LinearGradient(colors: [.black.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 14)
        }
        .frame(height: total, alignment: .top)
        .opacity(scrolled ? 1 : 0)
        .allowsHitTesting(false)
    }

    private var header: some View {
        Text(title)
            .font(SettingsMetrics.pageTitleFont)
            .lineLimit(1)
            .frame(maxWidth: SettingsMetrics.contentMaxWidth, alignment: .leading)
            .padding(.horizontal, SettingsMetrics.pageMargin + 4)
            .frame(maxWidth: .infinity)
            .frame(height: SettingsMetrics.headerHeight)
            .background(alignment: .top) { fade }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: scrolled)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Reports whether a scroll view has moved off its top.
    @ViewBuilder
    fileprivate func trackingScroll(_ scrolled: Binding<Bool>) -> some View {
        if #available(macOS 15.0, *) {
            onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, value in scrolled.wrappedValue = value }
        } else {
            self
        }
    }
}

/// The rounded container around a group of rows.
struct SettingsCard<Content: View>: View {
    private let content: Content

    @Environment(\.colorSchemeContrast) var contrast

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SettingsMetrics.cornerRadius, style: .continuous)

        VStack(spacing: 0) {
            content
        }
        // Every row draws a line above itself. This lifts the first one's out of sight.
        .padding(.top, -1)
        .frame(maxWidth: .infinity)
        .background(SettingsMetrics.groupFill)
        .clipShape(shape)
        .overlay {
            if contrast == .increased {
                shape.strokeBorder(SettingsMetrics.separator)
            }
        }
    }
}

/// A group of rows, with an optional title above and an explanation below.
struct SettingsSection<Content: View, Footer: View>: View {
    private let title: String?
    private let content: Content
    private let footer: Footer

    init(_ title: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.captionSpacing) {
            if let title {
                Text(title)
                    .font(SettingsMetrics.sectionTitleFont)
                    .padding(.horizontal, SettingsMetrics.rowPadding)
                    .accessibilityAddTraits(.isHeader)
            }
            SettingsCard { content }
            footer
        }
    }
}

extension SettingsSection where Footer == EmptyView {
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, content: content, footer: { EmptyView() })
    }
}

/// An explanation that applies to the whole group above it.
struct SettingsFooter: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(SettingsMetrics.detailFont)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SettingsMetrics.rowPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The inset line between rows.
struct SettingsSeparator: View {
    var body: some View {
        SettingsMetrics.separator
            .frame(height: 1)
            .opacity(0.6)
            .padding(.leading, SettingsMetrics.rowPadding)
            .padding(.trailing, SettingsMetrics.rowPadding)
            .accessibilityHidden(true)
    }
}

/// The frame around any row: the line above it, and the light when a search leads to it.
struct SettingsRowContainer<Content: View>: View {
    private let anchor: SettingID?
    private let content: Content

    @Environment(\.settingsFocus) var focus
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    init(anchor: SettingID? = nil, @ViewBuilder content: () -> Content) {
        self.anchor = anchor
        self.content = content()
    }

    var body: some View {
        let isFocused = anchor != nil && focus == anchor

        VStack(spacing: 0) {
            SettingsSeparator()
            content
                .padding(.horizontal, SettingsMetrics.rowPadding)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: SettingsMetrics.rowHeight - 1, alignment: .leading)
        }
        .background(Color.accentColor.opacity(isFocused ? 0.16 : 0))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: isFocused)
        .modifier(SettingsAnchor(anchor: anchor))
    }
}

/// Gives a row the name a search scrolls to. Rows without a setting keep their own identity.
private struct SettingsAnchor: ViewModifier {
    let anchor: SettingID?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let anchor {
            content.id(anchor)
        } else {
            content
        }
    }
}

/// A name, perhaps a symbol and a line of explanation, and a control on the trailing edge.
struct SettingsRow<Control: View>: View {
    private let title: String
    private let detail: String?
    private let symbol: String?
    private let anchor: SettingID?
    private let control: Control

    @Environment(\.isEnabled) var isEnabled

    init(_ title: String, detail: String? = nil, symbol: String? = nil, anchor: SettingID? = nil,
         @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.anchor = anchor
        self.control = control()
    }

    /// A row for a setting in the catalog, with its name and description.
    init(_ setting: SettingID, symbol: String? = nil, @ViewBuilder control: () -> Control) {
        self.init(setting.title, detail: setting.detail, symbol: symbol, anchor: setting, control: control)
    }

    var body: some View {
        SettingsRowContainer(anchor: anchor) {
            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(SettingsMetrics.labelFont)
                        if let badge = anchor?.badge {
                            Text(badge.uppercased())
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(.quaternary, in: Capsule())
                        }
                    }
                    if let detail {
                        Text(detail)
                            .font(SettingsMetrics.detailFont)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .opacity(isEnabled ? 1 : 0.45)

                Spacer(minLength: 12)

                control
            }
        }
    }
}
