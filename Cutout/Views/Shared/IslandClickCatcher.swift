//
//  IslandClickCatcher.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//

import SwiftUI
import AppKit

/// A press on the island that moves, as the model follows it. Distances and speeds are in points
/// (per second), positive downward.
enum IslandDragEvent {
    case began
    case changed(CGFloat)
    /// How far the pointer has moved to the right of where it was pressed.
    case sideways(CGFloat)
    case ended(velocity: CGFloat)
}

struct IslandClickCatcher: NSViewRepresentable {
    let onClick: () -> Void
    var onDrag: ((IslandDragEvent) -> Void)?

    func makeNSView(context: Context) -> NSView {
        let view = ClickCatcherNSView()
        view.onClick = onClick
        view.onDrag = onDrag
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? ClickCatcherNSView else { return }
        view.onClick = onClick
        view.onDrag = onDrag
    }
}

final class ClickCatcherNSView: NSView {
    var onClick: (() -> Void)?
    var onDrag: ((IslandDragEvent) -> Void)?

    /// How far the pointer has to move before a press counts as a drag and not a click.
    private static let dragSlop: CGFloat = 4

    private var pressStart: NSPoint?
    private var isDragging = false
    private var samples: [(time: TimeInterval, distance: CGFloat)] = []

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        // Without a drag handler a press is a click at once, as it always was.
        guard onDrag != nil else {
            onClick?()
            return
        }
        pressStart = event.locationInWindow
        isDragging = false
        samples = []
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressStart, let onDrag else { return }
        // Window coordinates point up, so moving down makes this larger.
        let distance = start.y - event.locationInWindow.y

        if !isDragging {
            guard hypot(event.locationInWindow.x - start.x, distance) > Self.dragSlop else { return }
            isDragging = true
            onDrag(.began)
        }
        samples.append((event.timestamp, distance))
        if samples.count > 8 { samples.removeFirst() }
        onDrag(.sideways(event.locationInWindow.x - start.x))
        onDrag(.changed(distance))
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            pressStart = nil
            isDragging = false
            samples = []
        }
        guard onDrag != nil else { return }
        guard isDragging else {
            onClick?()
            return
        }
        onDrag?(.ended(velocity: velocity(at: event.timestamp)))
    }

    /// The speed over the last tenth of a second. A pointer held still before letting go isn't a flick.
    private func velocity(at time: TimeInterval) -> CGFloat {
        guard let last = samples.last, time - last.time < 0.08,
              let first = samples.first(where: { last.time - $0.time <= 0.1 }),
              last.time > first.time else { return 0 }
        return (last.distance - first.distance) / CGFloat(last.time - first.time)
    }
}
