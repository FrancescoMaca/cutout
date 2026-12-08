//
//  IslandContainerView.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//

import SwiftUI

struct IslandContainerView<Content: View>: View {
    let size: CGSize
    let cornerRadius: CGFloat
    let shadowOpacity: Double
    let glass: IslandGlass?
    let content: Content

    init(
        size: CGSize,
        cornerRadius: CGFloat,
        shadowOpacity: Double = 0,
        glass: IslandGlass? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.size = size
        self.cornerRadius = cornerRadius
        self.shadowOpacity = shadowOpacity
        self.glass = glass
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .top) {
            IslandBackgroundView(
                size: size,
                cornerRadius: cornerRadius,
                shadowOpacity: shadowOpacity,
                glass: glass
            )

            content
        }
    }
}
