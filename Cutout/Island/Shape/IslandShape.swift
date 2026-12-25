//
//  IslandShape.swift
//  Cutout
//
//  The outline follows Notchly's island (MIT License). See NOTICE.md.
//

import SwiftUI

/// The island outline: two curved "ears" meeting the top of the screen and rounded bottom corners.
/// The view it fills is `cornerRadius` wider than the island body on each side.
///
/// It is drawn as one outline, in one pass around. Joining separate shapes with `union` would leave
/// the system to work out where the thin tips of the ears end, and they have to run all the way
/// into the top of the screen.
nonisolated struct IslandShape: Shape {
    var cornerRadius: CGFloat
    /// Set when the island floats clear of the top of the screen as a rounded pill, rather than
    /// hanging from it: the radius of its corners, or 0 to round it all the way.
    var floating: CGFloat?

    var animatableData: CGFloat {
        get { cornerRadius }
        set { cornerRadius = newValue }
    }

    init(cornerRadius: CGFloat, floating: CGFloat? = nil) {
        self.cornerRadius = cornerRadius
        self.floating = floating
    }

    func path(in rect: CGRect) -> Path {
        if let floating { return pill(in: rect, radius: floating) }
        // Clamped so the outline stays valid partway through a size animation, and so that on a
        // short island the top curve has ended before the bottom one starts. A continuous
        // corner reaches about 1.53 radii along each edge, and the ear takes one more.
        let radius = max(0, min(cornerRadius, rect.height / 2.53, rect.width / 5.06))
        let left = rect.minX + radius
        let right = rect.maxX - radius

        /// A point near a bottom corner, in radii: `along` the bottom edge and `up` the side.
        func bottomLeft(_ along: CGFloat, _ up: CGFloat) -> CGPoint {
            CGPoint(x: left + along * radius, y: rect.maxY - up * radius)
        }
        func bottomRight(_ along: CGFloat, _ up: CGFloat) -> CGPoint {
            CGPoint(x: right - along * radius, y: rect.maxY - up * radius)
        }

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // The left ear leaves the top edge flat and turns down into the side.
        path.addArc(
            tangent1End: CGPoint(x: left, y: rect.minY),
            tangent2End: CGPoint(x: left, y: rect.maxY),
            radius: radius
        )

        // The bottom corners follow the curve of Apple's continuous corner.
        path.addLine(to: bottomLeft(0, 1.528665))
        path.addCurve(to: bottomLeft(0.074911, 0.631494),
                      control1: bottomLeft(0, 1.088493), control2: bottomLeft(0, 0.868407))
        path.addCurve(to: bottomLeft(0.631494, 0.074911),
                      control1: bottomLeft(0.169060, 0.372824), control2: bottomLeft(0.372824, 0.169060))
        path.addCurve(to: bottomLeft(1.528665, 0),
                      control1: bottomLeft(0.868407, 0), control2: bottomLeft(1.088493, 0))

        path.addLine(to: bottomRight(1.528665, 0))
        path.addCurve(to: bottomRight(0.631494, 0.074911),
                      control1: bottomRight(1.088493, 0), control2: bottomRight(0.868407, 0))
        path.addCurve(to: bottomRight(0.074911, 0.631494),
                      control1: bottomRight(0.372824, 0.169060), control2: bottomRight(0.169060, 0.372824))
        path.addCurve(to: bottomRight(0, 1.528665),
                      control1: bottomRight(0, 0.868407), control2: bottomRight(0, 1.088493))

        // The right ear, mirrored: up the side and out flat along the top edge.
        path.addLine(to: CGPoint(x: right, y: rect.minY + radius))
        path.addArc(
            tangent1End: CGPoint(x: right, y: rect.minY),
            tangent2End: CGPoint(x: rect.maxX, y: rect.minY),
            radius: radius
        )

        path.closeSubpath()
        return path
    }

    /// The floating island: the same body without the ears, rounded all the way round.
    private func pill(in rect: CGRect, radius requested: CGFloat) -> Path {
        let body = rect.insetBy(dx: min(cornerRadius, rect.width / 2), dy: 0)
        // Round all the way while small, but never rounder than this once it grows, or it cuts into what it holds.
        let natural: CGFloat = 20
        let radius = min(requested > 0 ? requested : natural, body.height / 2, body.width / 2)
        return RoundedRectangle(cornerRadius: max(radius, 0), style: .continuous).path(in: body)
    }
}

private struct IslandFloatingKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// Non-nil while the island being drawn is a floating pill: its corner radius, 0 for round.
    var islandFloating: CGFloat? {
        get { self[IslandFloatingKey.self] }
        set { self[IslandFloatingKey.self] = newValue }
    }
}
