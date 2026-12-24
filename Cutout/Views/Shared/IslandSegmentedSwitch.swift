//
//  IslandSegmentedSwitch.swift
//  Cutout
//

import SwiftUI

/// A row of choices in a capsule, with a highlight that slides to the chosen one.
struct IslandSegmentedSwitch<Option: Hashable>: View {
    private let options: [Option]
    private let selection: Option
    private let segmentWidth: CGFloat
    private let title: (Option) -> String
    private let onSelect: (Option) -> Void
    @Namespace private var highlight

    init(options: [Option], selection: Option, segmentWidth: CGFloat,
         title: @escaping (Option) -> String, onSelect: @escaping (Option) -> Void) {
        self.options = options
        self.selection = selection
        self.segmentWidth = segmentWidth
        self.title = title
        self.onSelect = onSelect
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let isSelected = selection == option

                Button {
                    onSelect(option)
                } label: {
                    Text(title(option))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(isSelected ? 1 : 0.55))
                        .frame(width: segmentWidth, height: 24)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(.white.opacity(0.17))
                                    .matchedGeometryEffect(id: "highlight", in: highlight)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandControlButtonStyle(pressedScale: 0.95, hoverScale: 1, hoverBackgroundOpacity: 0))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.white.opacity(0.07), in: Capsule())
        .animation(Animation.interactiveSpring(duration: 0.28, extraBounce: 0.02), value: selection)
    }
}
