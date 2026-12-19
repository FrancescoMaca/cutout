//
//  RecentItems.swift
//  Cutout
//
//  What was opened from the search lately, shown when the box is empty.
//

import Foundation

nonisolated enum RecentItems {
    static let key = "spotlightRecentItems"
    static let limit = 8

    private nonisolated struct Stored: Codable, Equatable {
        let id: String
        let kind: String
        let title: String
        let subtitle: String
        let url: String
        let artwork: String?
    }

    /// Only things that are somewhere to go back to.
    static func canRemember(_ result: SpotlightResult) -> Bool {
        switch result.kind {
        case .web, .calc: return false
        default: return true
        }
    }

    static func record(_ result: SpotlightResult, defaults: UserDefaults = .standard) {
        guard canRemember(result) else { return }
        var items = stored(defaults).filter { $0.id != result.id }
        items.insert(Stored(id: result.id, kind: result.kind.rawValue, title: result.title, subtitle: result.subtitle,
                            url: result.url.absoluteString, artwork: result.artworkURL?.absoluteString), at: 0)
        save(Array(items.prefix(limit)), defaults)
    }

    /// Newest first. Files that were moved or deleted since are left out.
    static func load(defaults: UserDefaults = .standard) -> [SpotlightResult] {
        stored(defaults).enumerated().compactMap { index, item in
            guard let kind = SpotlightKind(rawValue: item.kind), let url = URL(string: item.url) else { return nil }
            if kind != .phoneApp, !FileManager.default.fileExists(atPath: url.path) { return nil }
            return SpotlightResult(id: item.id, kind: kind, title: item.title, subtitle: item.subtitle, url: url,
                                   artworkURL: item.artwork.flatMap(URL.init(string:)), score: 10_000 - index)
        }
    }

    static func clear(defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    private static func stored(_ defaults: UserDefaults) -> [Stored] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Stored].self, from: data)) ?? []
    }

    private static func save(_ items: [Stored], _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: key) }
    }
}
