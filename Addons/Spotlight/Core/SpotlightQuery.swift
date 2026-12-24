//
//  SpotlightQuery.swift
//  Cutout
//
//  What was typed in the search box, split into where to look and what for. A word and a colon at
//  the start ("video: holiday") narrows the search to one kind of thing. Without one, everything is
//  searched, with Mac apps first.
//

import Foundation

nonisolated enum SpotlightScope: String, CaseIterable, Sendable {
    case everything, apps, files, folders, videos, audio, images, documents, pdfs, phoneApps, web, calc

    /// What the prefix is called in the search box, shown next to it once it is recognised.
    var title: String {
        switch self {
        case .everything: return "All"
        case .apps: return "Apps"
        case .files: return "Files"
        case .folders: return "Folders"
        case .videos: return "Videos"
        case .audio: return "Audio"
        case .images: return "Images"
        case .documents: return "Documents"
        case .pdfs: return "PDFs"
        case .phoneApps: return "iPhone Apps"
        case .web: return "Web"
        case .calc: return "Calculator"
        }
    }

    /// Every word that picks this scope. The first is the one to show in help.
    var prefixes: [String] {
        switch self {
        case .everything: return []
        case .apps: return ["app", "apps"]
        case .files: return ["file", "files", "f"]
        case .folders: return ["folder", "folders", "dir"]
        case .videos: return ["video", "videos", "movie", "vid"]
        case .audio: return ["audio", "music", "song", "sound"]
        case .images: return ["image", "images", "img", "photo", "pic"]
        case .documents: return ["doc", "docs", "document"]
        case .pdfs: return ["pdf"]
        case .phoneApps: return ["iphone", "ios", "store", "phone"]
        case .web: return ["web", "google", "search"]
        case .calc: return ["calc", "math", "solve"]
        }
    }

    /// Looks for Mac apps.
    var includesMacApps: Bool { self == .everything || self == .apps }
    /// Looks for things in the Spotlight index.
    var includesIndexedItems: Bool {
        switch self {
        case .apps, .phoneApps, .web, .calc: return false
        default: return true
        }
    }
    var includesPhoneApps: Bool { self == .everything || self == .phoneApps }

    /// Whether something found earlier belongs under this prefix, for the recent items.
    func accepts(_ kind: SpotlightKind) -> Bool {
        switch self {
        case .everything: return kind != .web && kind != .calc
        case .apps: return kind == .app
        case .files: return [.file, .document, .video, .audio, .image].contains(kind)
        case .folders: return kind == .folder
        case .videos: return kind == .video
        case .audio: return kind == .audio
        case .images: return kind == .image
        case .documents, .pdfs: return kind == .document
        case .phoneApps: return kind == .phoneApp
        case .web, .calc: return false
        }
    }
}

nonisolated struct SpotlightQuery: Equatable, Sendable {
    let scope: SpotlightScope
    /// What is searched for, without the prefix.
    let text: String
    /// Whether the scope was asked for, as opposed to being the default.
    let hasPrefix: Bool

    var words: [String] { text.split(whereSeparator: { $0.isWhitespace }).map(String.init) }
    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    static func parse(_ raw: String) -> SpotlightQuery {
        let typed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = typed.firstIndex(of: ":") {
            let word = typed[typed.startIndex..<colon].lowercased()
            if word.allSatisfy({ $0.isLetter }), !word.isEmpty,
               let scope = SpotlightScope.allCases.first(where: { $0.prefixes.contains(word) }) {
                let rest = typed[typed.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                return SpotlightQuery(scope: scope, text: rest, hasPrefix: true)
            }
        }
        return SpotlightQuery(scope: .everything, text: typed, hasPrefix: false)
    }
}
