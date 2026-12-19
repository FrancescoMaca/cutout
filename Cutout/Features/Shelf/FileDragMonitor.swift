//
//  FileDragMonitor.swift
//  Cutout
//
//  Notices files being dragged towards the notch, from any app, so the island can open its shelf
//  and show where to let go before the pointer is over it.
//
//  Mouse events aren't passed to other apps while a drag from Finder is under way, so this looks
//  at the pointer and the drag pasteboard a few times a second instead.
//

import AppKit

@MainActor
final class FileDragMonitor {
    private let screen: () -> NSScreen?
    private let onChange: (Bool) -> Void
    /// True while the island is open on the shelf, where a drag may start from anywhere.
    private let isShelfOpen: () -> Bool

    private var timer: Timer?
    private var isActive = false
    /// The drag pasteboard's count while no button was down: a drag changes it.
    private var idleChangeCount = NSPasteboard(name: .drag).changeCount
    private var carriesFiles: Bool?

    init(screen: @escaping () -> NSScreen?, isShelfOpen: @escaping () -> Bool, onChange: @escaping (Bool) -> Void) {
        self.screen = screen
        self.onChange = onChange
        self.isShelfOpen = isShelfOpen
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let board = NSPasteboard(name: .drag)
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            idleChangeCount = board.changeCount
            carriesFiles = nil
            if isActive {
                isActive = false
                onChange(false)
            }
            return
        }
        guard !isActive, board.changeCount != idleChangeCount else { return }

        if carriesFiles == nil {
            carriesFiles = board.canReadObject(forClasses: [NSURL.self],
                                               options: [.urlReadingFileURLsOnly: true])
        }
        guard carriesFiles == true, let screen = screen() else { return }

        // Generous around the notch, so it opens as the pointer approaches.
        let point = NSEvent.mouseLocation
        let frame = screen.frame
        let near = point.y >= frame.maxY - 110 && abs(point.x - frame.midX) <= 230
        guard near || isShelfOpen() else { return }

        isActive = true
        onChange(true)
    }
}
