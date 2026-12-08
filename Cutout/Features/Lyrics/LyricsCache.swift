//
//  LyricsCache.swift
//  Cutout
//

import Foundation

/// The lyrics of the last few songs, saved so that playing one again doesn't mean asking for it
/// again. It stays small: the song used longest ago makes room for a new one.
@MainActor
final class LyricsCache {
    private nonisolated struct Entry: Codable {
        let query: LyricsQuery
        let lyrics: Lyrics
        /// When they were fetched.
        let saved: Date
    }

    static let limit = 15
    /// The database gets corrected, so old answers are asked for again.
    private static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    /// Most recently used first.
    private var entries: [Entry] = []

    /// In Caches, which is for things that can be fetched again.
    private let fileURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("com.swondi.cutout", isDirectory: true)
        .appendingPathComponent("lyrics.json")

    init() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        let oldest = Date().addingTimeInterval(-Self.lifetime)
        entries = Array(saved.filter { $0.saved > oldest }.prefix(Self.limit))
    }

    func lyrics(for query: LyricsQuery) -> Lyrics? {
        guard let index = entries.firstIndex(where: { $0.query == query }) else { return nil }
        let entry = entries[index]
        if index > 0 {
            entries.remove(at: index)
            entries.insert(entry, at: 0)
            write()
        }
        return entry.lyrics
    }

    func store(_ lyrics: Lyrics, for query: LyricsQuery) {
        entries.removeAll { $0.query == query }
        entries.insert(Entry(query: query, lyrics: lyrics, saved: Date()), at: 0)
        if entries.count > Self.limit {
            entries.removeLast(entries.count - Self.limit)
        }
        write()
    }

    /// A failure only means the songs get fetched again.
    private func write() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
