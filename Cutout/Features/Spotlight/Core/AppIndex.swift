//
//  AppIndex.swift
//  Cutout
//
//  The apps on this Mac, found by looking in the folders they live in. It is quicker and more
//  dependable than asking the Spotlight index, which can be switched off or still be catching up.
//

import Foundation

nonisolated struct MacApp: Equatable, Sendable {
    /// What Finder shows for it.
    let name: String
    /// What the file is called, which may differ from the name it shows.
    let fileName: String
    let url: URL
    /// The names inside its Info.plist, which may be shorter ("Code").
    var aliases: [String] = []
}

nonisolated enum AppIndex {
    static var defaultFolders: [URL] {
        var paths = ["/Applications", "/System/Applications", "/System/Cryptexes/App/System/Applications",
                     "/System/Library/CoreServices/Applications", "/System/Library/CoreServices"]
        paths.append(NSHomeDirectory() + "/Applications")
        return paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Looks one folder level into plain folders such as Utilities, but not into apps.
    static func scan(folders: [URL] = defaultFolders, depth: Int = 2) -> [MacApp] {
        var found: [MacApp] = []
        var seen = Set<String>()

        func visit(_ folder: URL, level: Int) {
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            ) else { return }
            for item in items {
                if item.pathExtension.lowercased() == "app" {
                    let key = item.resolvingSymlinksInPath().path
                    guard !seen.contains(key), let app = read(item) else { continue }
                    seen.insert(key)
                    found.append(app)
                } else if level < depth, (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          // CoreServices holds hundreds of folders that aren't apps.
                          folder.lastPathComponent != "CoreServices" {
                    visit(item, level: level + 1)
                }
            }
        }
        for folder in folders { visit(folder, level: 1) }
        return found
    }

    /// Nil for apps that run in the background and have nothing to open.
    static func read(_ bundle: URL) -> MacApp? {
        let fileName = bundle.deletingPathExtension().lastPathComponent
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        var info: [String: Any] = [:]
        if let data = try? Data(contentsOf: plist),
           let parsed = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            info = parsed
        }
        if (info["LSUIElement"] as? Bool) == true || (info["LSUIElement"] as? String) == "1" { return nil }
        if (info["LSBackgroundOnly"] as? Bool) == true || (info["LSBackgroundOnly"] as? String) == "1" { return nil }

        // What Finder shows, which may be translated. The names in the plist are often shortened
        // ("Code" for Visual Studio Code), so they only count as other names to find it by.
        var shown = FileManager.default.displayName(atPath: bundle.path)
        if shown.lowercased().hasSuffix(".app") { shown = String(shown.dropLast(4)) }
        let name = shown.trimmingCharacters(in: .whitespaces).isEmpty ? fileName : shown
        let aliases = [info["CFBundleDisplayName"], info["CFBundleName"]]
            .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != name }
        return MacApp(name: name, fileName: fileName, url: bundle, aliases: aliases)
    }

    static func results(for query: String, in apps: [MacApp]) -> [SpotlightResult] {
        apps.compactMap { app in
            let scores = ([app.name, app.fileName] + app.aliases).map { NameMatch.score($0, query: query) }
            guard let best = scores.compactMap({ $0 }).max() else { return nil }
            return SpotlightResult(
                id: "app:" + app.url.path, kind: .app, title: app.name,
                subtitle: abbreviated(app.url.deletingLastPathComponent().path), url: app.url,
                artworkURL: nil,
                // Apps in /Applications edge ahead of copies kept elsewhere.
                score: best + (app.url.path.hasPrefix("/Applications/") ? 5 : 0))
        }
    }

    static func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}
