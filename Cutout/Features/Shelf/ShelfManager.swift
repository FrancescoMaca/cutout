import AppKit
import Combine
import UniformTypeIdentifiers

struct ShelfItem: Identifiable, Equatable {
    let url: URL

    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

/// A holding area for files. It keeps references only: files are never copied, moved or deleted.
@MainActor
final class ShelfManager: ObservableObject {
    @Published private(set) var items: [ShelfItem] = []
    /// The files picked for something to be done to them, by path.
    @Published private(set) var selection: Set<String> = []

    private let storeKey = "shelfBookmarks"
    private let maxItems = 40

    init() {
        load()
    }

    func add(_ urls: [URL]) {
        for url in urls where url.isFileURL {
            guard !items.contains(where: { $0.id == url.path }) else { continue }
            items.insert(ShelfItem(url: url), at: 0)
        }
        items = Array(items.prefix(maxItems))
        save()
    }

    /// Reads file URLs out of a drag and adds them.
    @discardableResult
    func accept(_ providers: [NSItemProvider]) -> Bool {
        loadURLs(providers) { [weak self] url in self?.add([url]) }
    }

    @discardableResult
    func loadURLs(_ providers: [NSItemProvider], handler: @escaping @MainActor @Sendable (URL) -> Void) -> Bool {
        var accepted = false
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            accepted = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in handler(url) }
            }
        }
        return accepted
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
        selection.remove(item.id)
        save()
    }

    func removeURLs(_ urls: [URL]) {
        let paths = Set(urls.map(\.path))
        items.removeAll { paths.contains($0.id) }
        selection.subtract(paths)
        save()
    }

    func clear() {
        items = []
        selection = []
        save()
    }

    /// The file a ⇧-click range starts from.
    private var anchor: String?
    /// A short line about what was just done, such as "Copied 3 files".
    @Published private(set) var notice: String?
    private var noticeTask: Task<Void, Never>?

    /// A click as Finder takes it: alone it picks only that file, ⌘ adds or takes away one, and ⇧
    /// picks everything between the last click and this one.
    func click(_ item: ShelfItem, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.shift), let anchor,
           let from = items.firstIndex(where: { $0.id == anchor }), let to = items.firstIndex(where: { $0.id == item.id }) {
            let range = items[min(from, to)...max(from, to)].map(\.id)
            selection = modifiers.contains(.command) ? selection.union(range) : Set(range)
        } else if modifiers.contains(.command) {
            if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
            anchor = item.id
        } else {
            selection = [item.id]
            anchor = item.id
        }
    }

    func setSelection(_ ids: Set<String>) { selection = ids }
    func selectAll() { selection = Set(items.map(\.id)); anchor = items.first?.id }
    func clearSelection() { selection = []; anchor = nil }

    var selectedURLs: [URL] { items.filter { selection.contains($0.id) }.map(\.url) }

    func say(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    /// The picked files on the clipboard, which Finder and most apps paste as files.
    func copySelection() {
        let urls = selectedURLs
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
        say(urls.count == 1 ? "Copied 1 file" : "Copied \(urls.count) files")
    }

    /// Files copied in Finder are added to the shelf.
    func pasteFiles() {
        let urls = (NSPasteboard.general.readObjects(forClasses: [NSURL.self],
                                                     options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return }
        add(urls)
        say(urls.count == 1 ? "Added 1 file" : "Added \(urls.count) files")
    }

    func removeSelected() {
        let urls = selectedURLs
        guard !urls.isEmpty else { return }
        removeURLs(urls)
    }

    /// What an action on this file applies to: all the picked files if it is one of them, else just it.
    func targets(for item: ShelfItem) -> [URL] {
        guard selection.contains(item.id) else { return [item.url] }
        return items.filter { selection.contains($0.id) }.map(\.url)
    }

    /// Drops entries whose file has since been moved or deleted.
    func prune() {
        let present = items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        if present.count != items.count {
            items = present
            selection.formIntersection(Set(present.map(\.id)))
            save()
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "Add to Shelf"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            add(panel.urls)
        }
    }

    func airDrop(_ urls: [URL]) {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    func open(_ item: ShelfItem) {
        NSWorkspace.shared.open(item.url)
    }

    func reveal(_ item: ShelfItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    private func save() {
        let bookmarks = items.compactMap { try? $0.url.bookmarkData() }
        UserDefaults.standard.set(bookmarks, forKey: storeKey)
    }

    private func load() {
        let bookmarks = UserDefaults.standard.array(forKey: storeKey) as? [Data] ?? []
        items = bookmarks.compactMap { data in
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                                     relativeTo: nil, bookmarkDataIsStale: &isStale) else { return nil }
            return ShelfItem(url: url)
        }
    }
}
