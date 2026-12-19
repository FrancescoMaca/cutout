//
//  LyricsStore.swift
//  Cutout
//

import Foundation
import Combine

/// The lyrics for the song on show. Lyrics that were found are saved for the last few songs.
@MainActor
final class LyricsStore: ObservableObject {
    enum State: Equatable {
        case loading
        case found(Lyrics)
        case notFound
        case failed
    }

    @Published private(set) var state: State = .loading
    /// The song `state` belongs to.
    @Published private(set) var query: LyricsQuery?

    /// Translations made this run, by song and language. Translating is quick, so they aren't saved.
    @Published private(set) var translations: [String: [Int: String]] = [:]

    func saveTranslation(_ lines: [Int: String], key: String) {
        if translations.count >= 12, let oldest = translations.keys.first { translations[oldest] = nil }
        translations[key] = lines
    }

    /// The language of the song on show, when its translation pack still has to be downloaded.
    @Published var languageToDownload: String?
    /// Goes up each time a pack finishes downloading.
    @Published var downloadsFinished = 0

    private let cache = LyricsCache()
    /// Songs with no lyrics. Only remembered until Cutout quits, as someone may add them.
    private var missing: Set<LyricsQuery> = []
    private var search: Task<Void, Never>?

    func load(_ next: LyricsQuery) {
        guard next != query || state == .failed else { return }
        search?.cancel()
        query = next

        if let lyrics = cache.lyrics(for: next) {
            state = .found(lyrics)
            return
        }
        if missing.contains(next) {
            state = .notFound
            return
        }

        state = .loading
        search = Task { [weak self] in
            let outcome = await LyricsSearch.find(next)
            guard !Task.isCancelled, let self, self.query == next else { return }

            switch outcome {
            case .found(let lyrics):
                self.state = .found(lyrics)
                self.cache.store(lyrics, for: next)
            case .notFound:
                self.state = .notFound
                self.missing.insert(next)
            case .failed:
                self.state = .failed
            }
        }
    }
}
