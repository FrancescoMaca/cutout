//
//  IdleIslandPreview.swift
//  Cutout
//

import SwiftUI

/// The closed island as it's set up now. It shows where things go; apart from the time
/// and date, the values are examples.
struct IdleIslandPreview: View {
    let left: [IdleItem]
    let right: [IdleItem]

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    private static let notchWidth: CGFloat = 180
    private static let edgePadding: CGFloat = 12
    private static let height: CGFloat = 32

    /// Both sides get the wider one's width, which keeps the notch in the middle, as on screen.
    private var islandWidth: CGFloat {
        let side = IdleArrangement(left: left, right: right).sideWidth
        guard side > 0 else { return Self.notchWidth }
        return Self.notchWidth + 2 * (side + Self.edgePadding + IdleItem.spacing)
    }

    var body: some View {
        GeometryReader { proxy in
            let scale = min(1, (proxy.size.width - 20) / islandWidth)

            island
                .scaleEffect(scale, anchor: .top)
                .frame(maxWidth: .infinity)
                .frame(width: proxy.size.width)
        }
        .frame(height: 58)
        .background(
            LinearGradient(colors: [.blue.opacity(0.55), .indigo.opacity(0.55)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.cornerRadius, style: .continuous))
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.85), value: left)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.85), value: right)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the closed island")
        .accessibilityValue("Left: \(names(left)). Right: \(names(right)).")
    }

    private func names(_ items: [IdleItem]) -> String {
        items.isEmpty ? "nothing" : items.map(\.setting.title).joined(separator: ", ")
    }

    private var island: some View {
        HStack(spacing: 0) {
            HStack(spacing: IdleItem.spacing) {
                ForEach(left) { value($0) }
            }
            Spacer(minLength: 0)
            HStack(spacing: IdleItem.spacing) {
                ForEach(right) { value($0) }
            }
        }
        .padding(.horizontal, Self.edgePadding)
        .frame(width: islandWidth, height: Self.height)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12,
                                                       style: .continuous))
    }

    @ViewBuilder
    private func value(_ item: IdleItem) -> some View {
        Group {
            switch item {
            case .battery: label("battery.75", "82%")
            case .clock:
                TimelineView(.everyMinute) { context in
                    label(nil, context.date.formatted(.dateTime.hour().minute()))
                }
            case .date:
                TimelineView(.everyMinute) { context in
                    label(nil, context.date.formatted(.dateTime.weekday(.abbreviated).day()))
                }
            case .weather: label("cloud.sun.fill", "72°")
            case .event: label("calendar", "2:30")
            case .cpu: label("cpu", "18%")
            case .memory: label("memorychip", "61%")
            case .download: label("arrow.down", "1.2 MB/s")
            }
        }
        .transition(.opacity)
    }

    private func label(_ symbol: String?, _ text: String) -> some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
            }
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
        .lineLimit(1)
        .fixedSize()
    }
}
