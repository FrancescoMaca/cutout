//
//  FileSearch.swift
//  Cutout
//
//  What to ask the Spotlight index for, and which of its answers to keep.
//

import Foundation

nonisolated enum FileSearch {
    /// Every word has to be in the name. Kinds of file are told apart by the index's own types.
    static func predicate(words: [String], scope: SpotlightScope) -> NSPredicate? {
        let clean = words.map { $0.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "?", with: "") }
            .filter { !$0.isEmpty }
        guard !clean.isEmpty else { return nil }

        var parts: [NSPredicate] = clean.map { NSPredicate(format: "%K LIKE[cd] %@", "kMDItemFSName", "*\($0)*") }

        func type(_ identifier: String) -> NSPredicate { NSPredicate(format: "%K == %@", "kMDItemContentTypeTree", identifier) }
        switch scope {
        case .videos: parts.append(type("public.movie"))
        case .audio: parts.append(type("public.audio"))
        case .images: parts.append(type("public.image"))
        case .pdfs: parts.append(type("com.adobe.pdf"))
        case .documents:
            parts.append(NSCompoundPredicate(orPredicateWithSubpredicates: [
                "public.composite-content", "public.text", "public.presentation", "public.spreadsheet"
            ].map(type)))
        case .folders:
            parts.append(NSPredicate(format: "%K == %@", "kMDItemContentType", "public.folder"))
        default:
            // Folders have their own prefix and apps have a list of their own.
            parts.append(NSCompoundPredicate(notPredicateWithSubpredicate: type("public.folder")))
            parts.append(NSCompoundPredicate(notPredicateWithSubpredicate: type("com.apple.application-bundle")))
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: parts)
    }

    private static let skippedFolders: Set<String> = ["Library", "node_modules", ".Trash", "Pods", "DerivedData", ".git"]

    /// Leaves out what lives inside apps and libraries, and hidden things.
    static func isWorthShowing(path: String) -> Bool {
        let home = NSHomeDirectory()
        var relative = path.hasPrefix(home + "/") ? String(path.dropFirst(home.count + 1)) : path
        // iCloud Drive lives inside Library, but it is the user's own files.
        let iCloud = "Library/Mobile Documents/com~apple~CloudDocs/"
        if relative.hasPrefix(iCloud) { relative = String(relative.dropFirst(iCloud.count)) }
        for component in relative.split(separator: "/").dropLast() {
            if component.hasPrefix(".") || skippedFolders.contains(String(component)) { return false }
            if component.hasSuffix(".app") || component.hasSuffix(".photoslibrary") { return false }
        }
        return !(relative.split(separator: "/").last?.hasPrefix(".") ?? true)
    }

    static func results(for query: String, paths: [String], scope: SpotlightScope) -> [SpotlightResult] {
        paths.compactMap { path in
            guard isWorthShowing(path: path) else { return nil }
            let url = URL(fileURLWithPath: path)
            let name = url.lastPathComponent
            guard let score = NameMatch.score(name, query: query, isFile: scope != .folders) else { return nil }
            return SpotlightResult(
                id: "file:" + path, kind: kind(of: url, scope: scope), title: name,
                subtitle: AppIndex.abbreviated(url.deletingLastPathComponent().path), url: url,
                artworkURL: nil, score: score)
        }
    }

    /// A file from the recent list, with no search to rank it by.
    static func recentResult(path: String, rank: Int) -> SpotlightResult? {
        guard isWorthShowing(path: path), FileManager.default.fileExists(atPath: path) else { return nil }
        let url = URL(fileURLWithPath: path)
        return SpotlightResult(
            id: "file:" + path, kind: kind(of: url, scope: .everything), title: url.lastPathComponent,
            subtitle: AppIndex.abbreviated(url.deletingLastPathComponent().path), url: url, artworkURL: nil, score: rank)
    }

    private static func kind(of url: URL, scope: SpotlightScope) -> SpotlightKind {
        switch scope {
        case .folders: return .folder
        case .videos: return .video
        case .audio: return .audio
        case .images: return .image
        case .documents, .pdfs: return .document
        default:
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
            return isFolder.boolValue ? .folder : .file
        }
    }
}
