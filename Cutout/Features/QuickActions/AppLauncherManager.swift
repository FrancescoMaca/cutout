import AppKit
import Combine

struct LaunchableApp: Identifiable, Equatable {
    let url: URL
    let name: String

    var id: String { url.path }
}

@MainActor
final class AppLauncherManager: ObservableObject {
    @Published private(set) var apps: [LaunchableApp] = []
    @Published private(set) var favorites: [String] = UserDefaults.standard.stringArray(forKey: "favoriteApps") ?? []

    private var lastScan = Date.distantPast
    private let icons = NSCache<NSString, NSImage>()

    func refresh() {
        guard Date().timeIntervalSince(lastScan) > 60 else { return }
        lastScan = Date()

        let manager = FileManager.default
        let roots = [
            "/Applications", "/Applications/Utilities",
            "/System/Applications", "/System/Applications/Utilities",
            manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        ]

        var found: [String: LaunchableApp] = [:]
        for root in roots {
            let urls = (try? manager.contentsOfDirectory(
                at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )) ?? []
            for url in urls where url.pathExtension == "app" {
                found[url.path] = LaunchableApp(url: url, name: url.deletingPathExtension().lastPathComponent)
            }
        }
        apps = found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Favorites come first. With a search query, name prefixes rank above other matches.
    func results(for query: String) -> [LaunchableApp] {
        guard !query.isEmpty else {
            let pinned = favorites.compactMap { path in apps.first { $0.id == path } }
            return pinned + apps.filter { !favorites.contains($0.id) }
        }
        let matches = apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
        let isPrefix: (LaunchableApp) -> Bool = { $0.name.lowercased().hasPrefix(query.lowercased()) }
        return matches.filter(isPrefix) + matches.filter { !isPrefix($0) }
    }

    func icon(for app: LaunchableApp) -> NSImage {
        let key = app.id as NSString
        if let cached = icons.object(forKey: key) { return cached }
        let image = NSWorkspace.shared.icon(forFile: app.id)
        icons.setObject(image, forKey: key)
        return image
    }

    func launch(_ app: LaunchableApp) {
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
    }

    func toggleFavorite(_ app: LaunchableApp) {
        if let index = favorites.firstIndex(of: app.id) {
            favorites.remove(at: index)
        } else {
            favorites.append(app.id)
        }
        UserDefaults.standard.set(favorites, forKey: "favoriteApps")
    }
}
