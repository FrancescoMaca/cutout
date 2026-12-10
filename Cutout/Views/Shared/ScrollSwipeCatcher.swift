//
//  ScrollSwipeCatcher.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//

import SwiftUI
import AppKit

/// One scroll event, with what the model needs to follow a trackpad swipe from start to finish.
struct ScrollSample {
    var dx: CGFloat
    var dy: CGFloat
    /// True for a trackpad or Magic Mouse. A wheel sends whole steps and has no phases.
    var isPrecise: Bool
    var phase: NSEvent.Phase
    var momentum: NSEvent.Phase
    var isInverted: Bool

    /// How far the fingers moved down, whatever the scroll direction setting is.
    var fingersDown: CGFloat { isInverted ? dy : -dy }
}

struct ScrollSwipeCatcher: NSViewRepresentable {
    var onScroll: (ScrollSample) -> Void

    init(onScroll: @escaping (ScrollSample) -> Void) {
        self.onScroll = onScroll
    }

    /// For places that only want the distances.
    init(onScroll: @escaping (CGFloat, CGFloat) -> Void) {
        self.onScroll = { onScroll($0.dx, $0.dy) }
    }

    func makeNSView(context: Context) -> ScrollTrackingView {
        let view = ScrollTrackingView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollTrackingView, context: Context) {
        nsView.onScroll = onScroll
    }
}

final class ScrollTrackingView: NSView {
    var onScroll: ((ScrollSample) -> Void)?

    private var scrollMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    deinit {
        removeMonitor()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        removeMonitor()

        guard window != nil else { return }

        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            guard let window = self.window else { return event }
            guard !self.isHidden, self.alphaValue > 0 else { return event }

            let pointInWindow = window.mouseLocationOutsideOfEventStream
            let pointInView = self.convert(pointInWindow, from: nil)

            guard self.bounds.contains(pointInView) else { return event }

            self.onScroll?(ScrollSample(
                dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                isPrecise: event.hasPreciseScrollingDeltas,
                phase: event.phase, momentum: event.momentumPhase,
                isInverted: event.isDirectionInvertedFromDevice
            ))
            return event
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    private func removeMonitor() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
    }
}
