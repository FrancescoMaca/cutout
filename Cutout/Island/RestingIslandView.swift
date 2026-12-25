import SwiftUI

/// What a display shows while the island is on another one: a small pill, or on a display with
/// a notch of its own, nothing but the notch. The pointer reaching it brings the island here.
struct RestingIslandView: View {
    @ObservedObject var model: IslandModel
    let displayID: CGDirectDisplayID

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear.allowsHitTesting(false)
            if let geometry = model.displays[displayID] {
                shape(geometry)
                    .onHover { if $0 { model.pointerReached(displayID) } }
                    .onTapGesture {
                        if model.activate(displayID) { model.open() }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func shape(_ geometry: IslandModel.DisplayGeometry) -> some View {
        if geometry.isPill {
            Capsule(style: .continuous)
                .fill(.black)
                .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.05), lineWidth: 1))
                .frame(width: geometry.idleWidth, height: geometry.closedHeight)
                .padding(.top, IslandModel.pillGap)
        } else if geometry.hasHardwareNotch {
            // The real notch is already black. Only the area that notices the pointer is needed.
            Color.clear
                .frame(width: geometry.idleWidth, height: geometry.closedHeight)
                .contentShape(Rectangle())
        } else {
            UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12, style: .continuous)
                .fill(.black)
                .frame(width: geometry.idleWidth, height: geometry.closedHeight)
        }
    }
}
