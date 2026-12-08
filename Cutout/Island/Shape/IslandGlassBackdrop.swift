//
//  IslandGlassBackdrop.swift
//  Cutout
//

import SwiftUI
import AppKit

/// The blur of whatever is behind the island, which shows where its black thins out.
///
/// It moves with the island, so the glass is there from the first frame. SwiftUI works out the
/// island's size for each frame of an animation and the blur is put there by hand. The view that
/// holds it never changes size, because SwiftUI doesn't resize an AppKit view in step.
///
/// It has to stay in the view tree, hidden when not wanted. A view that has only just been added
/// has no earlier size to move from, and would start out at its final one.
///
/// It goes under the island rather than inside it, so that the island's clipping and shadows
/// don't reach it.
struct IslandGlassBackdrop: View, Animatable {
    var width: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat
    /// The island's growth under the pointer, which it does by scaling.
    var scale: CGFloat
    /// The notch row, which is solid black and needs nothing behind it.
    let top: CGFloat
    let material: NSVisualEffectView.Material
    /// False while the island is black. The blur then goes at once.
    let isShowing: Bool

    nonisolated var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>,
                                                   AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(width, height), AnimatablePair(cornerRadius, scale)) }
        set {
            width = newValue.first.first
            height = newValue.first.second
            cornerRadius = newValue.second.first
            scale = newValue.second.second
        }
    }

    var body: some View {
        // Held just inside the island's outline, so that none of it peeks out around the edge.
        BehindWindowBlur(
            blurSize: CGSize(width: max(0, width * scale - 1),
                             height: max(0, (height - top) * scale - 0.5)),
            blurTop: top * scale,
            cornerRadius: cornerRadius * scale,
            material: material,
            isShowing: isShowing
        )
        .allowsHitTesting(false)
    }
}

/// macOS's own blur of the windows and desktop behind, with rounded bottom corners.
private struct BehindWindowBlur: NSViewRepresentable {
    let blurSize: CGSize
    let blurTop: CGFloat
    let cornerRadius: CGFloat
    let material: NSVisualEffectView.Material
    let isShowing: Bool

    func makeNSView(context: Context) -> BlurHostView {
        BlurHostView(frame: .zero)
    }

    func updateNSView(_ view: BlurHostView, context: Context) {
        view.place(size: blurSize, top: blurTop, radius: cornerRadius,
                   material: material, isShowing: isShowing)
    }
}

/// Fills the island's window and holds the blur, centered under the top edge.
private final class BlurHostView: NSView {
    private let blur = BottomRoundedEffectView()
    private var blurSize = CGSize.zero
    private var blurTop: CGFloat = 0

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        blur.blendingMode = .behindWindow
        // It is told to stay active. The island's panel never becomes the active window, and
        // glass that follows the window's state would look washed out there.
        blur.state = .active
        blur.appearance = NSAppearance(named: .darkAqua)
        blur.isHidden = true
        addSubview(blur)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Clicks belong to the island above.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        positionBlur()
    }

    func place(size: CGSize, top: CGFloat, radius: CGFloat,
               material: NSVisualEffectView.Material, isShowing: Bool) {
        blurSize = size
        blurTop = top

        // Nothing here may animate on its own: each call is already one frame of the animation.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if blur.material != material { blur.material = material }
        positionBlur()
        blur.shape(size: size, radius: radius)
        blur.isHidden = !isShowing || size.width < 1 || size.height < 1
        CATransaction.commit()
    }

    private func positionBlur() {
        blur.frame = CGRect(x: (bounds.width - blurSize.width) / 2, y: blurTop,
                            width: blurSize.width, height: blurSize.height)
    }
}

private final class BottomRoundedEffectView: NSVisualEffectView {
    /// What the current mask was drawn for.
    private var maskKey = ""

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// A blur behind the window can only be shaped by a mask image.
    func shape(size: CGSize, radius: CGFloat) {
        let radius = (radius * 2).rounded() / 2
        guard size.width >= 1, size.height >= 1 else { return }

        // A continuous curve starts further from the corner than its radius.
        let corner = ceil(max(radius, 1) * 1.6)
        let side = corner * 2 + 1

        // Usually the mask is the island's own curve, drawn small, with a middle that stretches.
        // While the island is too short or narrow for that, it is drawn at the exact size.
        let stretches = size.width >= side && size.height >= side
        let key = stretches ? "\(radius)" : "\(radius) \(size.width) \(size.height)"
        guard key != maskKey else { return }
        maskKey = key

        maskImage = stretches
            ? Self.mask(size: NSSize(width: side, height: side), radius: radius, corner: corner)
            : Self.mask(size: size, radius: radius, corner: nil)
    }

    private nonisolated static func mask(size: NSSize, radius: CGFloat, corner: CGFloat?) -> NSImage {
        let image = NSImage(size: size, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let path = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius)
                .path(in: rect)
            context.addPath(path.cgPath)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath()
            return true
        }
        if let corner {
            image.capInsets = NSEdgeInsets(top: corner, left: corner, bottom: corner, right: corner)
            image.resizingMode = .stretch
        }
        return image
    }
}
