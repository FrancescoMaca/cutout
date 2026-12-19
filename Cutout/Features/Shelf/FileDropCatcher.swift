//
//  FileDropCatcher.swift
//  Cutout
//
//  Takes the files let go of over the island. It is plain AppKit, laid over the whole window, and
//  only exists for the mouse while files are being dragged, so clicks and scrolls pass through it.
//

import AppKit

final class FileDropCatcher: NSView {
    /// True while files are on their way to the island.
    var isDragActive: () -> Bool = { false }
    var onTargeted: (Bool) -> Void = { _ in }
    var onDrop: ([URL]) -> Bool = { _ in false }

    /// Where the island's pages are, around the top middle of the window.
    private static let size = NSSize(width: 520, height: 330)

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { fatalError() }

    private var zone: NSRect {
        NSRect(x: bounds.midX - Self.size.width / 2, y: bounds.maxY - Self.size.height,
               width: Self.size.width, height: Self.size.height)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isDragActive() else { return nil }
        let inside = zone.contains(convert(point, from: superview))
        return inside ? self : nil
    }

    private func accepts(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self],
                                                options: [.urlReadingFileURLsOnly: true])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard accepts(sender) else { return [] }
        onTargeted(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts(sender) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargeted(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { accepts(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted(false)
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                          options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        return onDrop(urls)
    }
}
