import SwiftUI

/// Small building blocks shared by the tabs, styled like the rest of the island.
struct PanelEmptyState: View {
    let symbolName: String
    let title: String
    var detail: String = ""

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: symbolName)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.35))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PanelIconButton: View {
    let symbolName: String
    let label: String
    var isActive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isActive ? Color.orange : .white.opacity(0.65))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(IslandControlButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

struct PanelChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(isSelected ? 1 : 0.6))
                .padding(.horizontal, 12)
                .frame(height: 24)
                .background(.white.opacity(isSelected ? 0.18 : 0.06), in: Capsule())
        }
        .buttonStyle(IslandControlButtonStyle(hoverScale: 1.04, hoverBackgroundOpacity: 0.04))
    }
}

extension View {
    /// For scrolling lists: rows are cut off along rounded corners that match the cards.
    func panelScrollClip() -> some View {
        clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    func panelCard(cornerRadius: CGFloat = 12) -> some View {
        background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
