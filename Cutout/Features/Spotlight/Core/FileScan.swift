//
//  FileScan.swift
//  Cutout
//
//  Looks through the folders people keep their things in, one by one. The Spotlight index is
//  quicker, but it can be switched off, behind, or leave out whole folders such as an iCloud
//  Desktop, so this fills in what it misses.
//

import Foundation
import UniformTypeIdentifiers

nonisolated enum FileScan {
    static var defaultRoots: [URL] {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let names = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public",
                     "Library/Mobile Documents/com~apple~CloudDocs"]
        return names.map { home.appendingPathComponent($0, isDirectory: true) }
    }

    private static let skipped: Set<String> = ["node_modules", "Pods", "DerivedData", ".git", ".Trash", "Library"]

    /// Paths whose names hold every word, within a time and size budget.
    static func paths(words: [String], scope: SpotlightScope, roots: [URL] = defaultRoots, maxDepth: Int = 6,
                      limit: Int = 300, budget: TimeInterval = 0.9, isCancelled: () -> Bool = { false }) -> [String] {
        let wanted = words.map(NameMatch.fold).filter { !$0.isEmpty }
        guard !wanted.isEmpty else { return [] }
        let deadline = Date().addingTimeInterval(budget)
        var found: [String] = []
        var visited = 0

        for root in roots {
            let rootDepth = root.pathComponents.count
            guard let walker = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in walker {
                visited += 1
                if visited % 256 == 0, Date() > deadline || isCancelled() { return found }
                if visited > 80_000 { return found }

                let name = url.lastPathComponent
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                let isFolder = values?.isDirectory == true
                let isPackage = values?.isPackage == true

                if isFolder, !isPackage {
                    if skipped.contains(name) || url.pathComponents.count - rootDepth >= maxDepth {
                        walker.skipDescendants()
                    }
                }

                let folded = NameMatch.fold(name)
                guard wanted.allSatisfy({ folded.contains($0) }) else { continue }
                guard fits(url, isFolder: isFolder && !isPackage, scope: scope) else { continue }
                found.append(url.path)
                if found.count >= limit { return found }
            }
        }
        return found
    }

    static func fits(_ url: URL, isFolder: Bool, scope: SpotlightScope) -> Bool {
        if scope == .folders { return isFolder }
        if isFolder { return false }
        if url.pathExtension.lowercased() == "app" { return false }
        if scope == .files || scope == .everything { return true }

        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        switch scope {
        case .videos: return type.conforms(to: .movie) || type.conforms(to: .video)
        case .audio: return type.conforms(to: .audio)
        case .images: return type.conforms(to: .image)
        case .pdfs: return type.conforms(to: .pdf)
        case .documents:
            return type.conforms(to: .text) || type.conforms(to: .pdf) || type.conforms(to: .presentation)
                || type.conforms(to: .spreadsheet) || type.conforms(to: .compositeContent)
        default: return true
        }
    }
}
