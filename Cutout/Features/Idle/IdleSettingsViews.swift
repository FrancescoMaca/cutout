import SwiftUI
import AppKit
import Combine

/// The idle display page inside the island's settings.
struct IdlePanelView: View {
    let model: IslandModel
    @ObservedObject var settings: SettingsManager
    let onBack: () -> Void

    private static let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        VStack(spacing: 6) {
            LazyVGrid(columns: Self.columns, spacing: 6) {
                ForEach(IdleItem.allCases) { item in
                    cell(item)
                }
            }

            HStack {
                Text("Keep these during calls, music and timers")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                PanelChip(title: settings.keepIdleItemsDuringActivity ? "On" : "Off",
                          isSelected: settings.keepIdleItemsDuringActivity) {
                    model.performHaptic()
                    settings.keepIdleItemsDuringActivity.toggle()
                }
            }
            .padding(.horizontal, 4)

            HStack(spacing: 6) {
                Text("Live activities at once")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                ForEach(1...IdleArrangement.maxActivities, id: \.self) { count in
                    PanelChip(title: "\(count)", isSelected: settings.maxLiveActivities == count) {
                        model.performHaptic()
                        settings.maxLiveActivities = count
                    }
                }
            }
            .padding(.horizontal, 4)

            Spacer(minLength: 0)

            HStack {
                PanelChip(title: "Back", isSelected: true, action: onBack)
                Spacer()
                Text("L and R pick a side of the notch. Up to 3 per side.")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    private func cell(_ item: IdleItem) -> some View {
        let side = settings.idleSide(of: item)

        return HStack(spacing: 6) {
            Image(systemName: item.symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(side == .off ? Color.white.opacity(0.4) : .green)
                .frame(width: 16)
            Text(item.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 2)
            sideButton("L", .left, item: item, current: side)
            sideButton("R", .right, item: item, current: side)
        }
        .padding(.horizontal, 8)
        .frame(height: 29)
        .panelCard(cornerRadius: 10)
    }

    /// Pressing the lit side switches the item off.
    private func sideButton(_ title: String, _ side: IdleSide, item: IdleItem, current: IdleSide) -> some View {
        let isOn = current == side
        let fits = isOn || settings.canPlace(item, on: side)

        return Button {
            model.performHaptic()
            settings.place(item, on: isOn ? .off : side)
            if !isOn { model.environment.prepareIdleItem(item) }
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(isOn ? 1 : 0.55))
                .frame(width: 22, height: 20)
                .background(.white.opacity(isOn ? 0.22 : 0.07), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(IslandControlButtonStyle())
        .disabled(!fits)
        .opacity(fits ? 1 : 0.3)
        .help(fits ? "\(item.title) on the \(side.title.lowercased())" : "That side is full")
        .accessibilityLabel("\(item.title), \(side.title.lowercased()) side")
        .accessibilityValue(isOn ? "On" : "Off")
    }
}
