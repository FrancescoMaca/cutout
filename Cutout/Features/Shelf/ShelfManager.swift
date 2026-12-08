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
        save()
    }

    func clear() {
        items = []
        save()
    }

    /// Drops entries whose file has since been moved or deleted.
    func prune() {
        let present = items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        if present.count != items.count {
            items = present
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
