//
//  WindowButtons.swift
//  Cutout
//
//  For a window whose own header row sits in the title bar. The window buttons are centred in
//  that row, and start the same distance from the edge as the ones in Settings, so the two windows
//  agree. AppKit puts the buttons back whenever it lays the window out, so this runs again then.
//

import AppKit
import SwiftUI

@MainActor
enum WindowButtons {
    /// The height of the header row the buttons are centred in.
    static let barHeight: CGFloat = 54
    /// Where the window buttons end, so a title can start after them.
    static let trailingEdge: CGFloat = 20 + 2 * 23 + 14 + 16

    static func place(in window: NSWindow?) {
        guard let window, !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton),
              let titlebar = close.superview, let container = titlebar.superview else { return }
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap(window.standardWindowButton)

        // As tall as the header, so that the buttons can still be clicked where they sit.
        var frame = container.frame
        frame.size.height = barHeight
        frame.origin.y = window.frame.height - barHeight
        if container.frame != frame { container.frame = frame }

        for (index, button) in buttons.enumerated() {
            let origin = NSPoint(x: 20 + CGFloat(index) * 23, y: (barHeight - button.frame.height) / 2)
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }

    /// Keeps the buttons in place as the window changes. Hold on to what it returns.
    static func keepPlaced(in window: NSWindow) -> [NSObjectProtocol] {
        [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
         NSWindow.didExitFullScreenNotification, NSWindow.didUpdateNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated { place(in: window) }
            }
        }
    }
}

/// Lets the window be moved by dragging an empty part of the header.
struct WindowDragArea: NSViewRepresentable {
    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ view: NSView, context: Context) {}
}
