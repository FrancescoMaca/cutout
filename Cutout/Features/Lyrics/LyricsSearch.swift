//
//  LyricsSearch.swift
//  Cutout
//

import Foundation

/// What is needed to find a song's lyrics.
nonisolated struct LyricsQuery: Hashable, Codable, Sendable {
    let title: String
    let artist: String
    let album: String
    /// Whole seconds, or 0 if unknown.
    let duration: Int
    /// From a video site rather than a music app. The title is whatever the uploader typed,
    /// often "Artist - Song (Official Video)", and the artist is the channel.
    let isVideo: Bool

    init(title: String, artist: String, album: String, duration: Int, isVideo: Bool = false) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.isVideo = isVideo
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        artist = try values.decode(String.self, forKey: .artist)
        album = try values.decode(String.self, forKey: .album)
        duration = try values.decode(Int.self, forKey: .duration)
        // Saved before videos were searched.
        isVideo = try values.decodeIfPresent(Bool.self, forKey: .isVideo) ?? false
    }

    /// Whether a video is worth a search: the length of a song, not a stream, a talk or a mix.
    var couldBeSong: Bool {
        !isVideo || (!title.isEmpty && (45...900).contains(duration))
    }
}

/// Looks lyrics up on LRCLIB (lrclib.net), a free community database. Apple gives other apps
/// no way to read the lyrics shown in Music.
nonisolated enum LyricsSearch {
    nonisolated enum Outcome: Sendable {
        case found(Lyrics)
        case notFound
        /// Worth trying again.
        case failed
    }

    nonisolated struct Record: Decodable {
        let id: Int?
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    /// Timings only line up with a recording of the same length.
    private static let timingTolerance = 2.5
    /// Words without timings can come from a slightly different edit.
    private static let wordsTolerance = 10.0

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        // LRCLIB asks apps to say who they are.
        configuration.httpAdditionalHeaders = ["User-Agent": "Cutout/1.0 (macOS notch app)"]
        return URLSession(configuration: configuration)
    }()

    static func find(_ query: LyricsQuery) async -> Outcome {
        guard query.isVideo else { return await lookUp(query, strict: false) }

        // Videos are named by whoever uploaded them, so each likely reading of the title is tried.
        // Records have to match a reading's names, which keeps a wrong guess from finding the
        // wrong song. The length of a video can differ from the song's, so a second round
        // ignores it and so can only give words without timings.
        var hasFailed = false
        for ignoresLength in [false, true] {
            for reading in readings(of: query) {
                let attempt = LyricsQuery(title: reading.title, artist: reading.artist, album: "",
                                          duration: ignoresLength ? 0 : query.duration)
                switch await lookUp(attempt, strict: true) {
                case .found(let lyrics): return .found(lyrics)
                case .failed: hasFailed = true
                case .notFound: break
                }
            }
        }

        // The channel is often not the artist: a re-upload under another name, or a label. When
        // the artist can't be matched, the same title with the same length (to within two
        // seconds) is as good as a name, and still rules out a different song.
        if query.duration > 0 {
            for reading in readings(of: query) {
                switch await lookUpByLength(title: reading.title, duration: query.duration) {
                case .found(let lyrics): return .found(lyrics)
                case .failed: hasFailed = true
                case .notFound: break
                }
            }
        }
        return hasFailed ? .failed : .notFound
    }

    /// Records of the same title whose length is the song's, whoever they say the artist is.
    private static func lookUpByLength(title: String, duration: Int) async -> Outcome {
        switch await request("search", [URLQueryItem(name: "track_name", value: simpleTitle(title))]) {
        case .failed: return .failed
        case .missing: return .notFound
        case .data(let data):
            let records = (try? JSONDecoder().decode([Record].self, from: data)) ?? []
            let close = records
                .filter { sameTitle($0.trackName ?? "", title) && abs(($0.duration ?? 0) - Double(duration)) <= 2 }
                .sorted { abs(($0.duration ?? 0) - Double(duration)) < abs(($1.duration ?? 0) - Double(duration)) }
            for record in close {
                if let lyrics = read(record, allowsTiming: true) { return .found(lyrics) }
            }
            return .notFound
        }
    }

    /// What a video's title and channel could mean as a song and its artist, likeliest first.
    static func readings(of query: LyricsQuery) -> [(title: String, artist: String)] {
        var title = query.title
        for pattern in [
            // "(Official Video)", "[Lyrics]" and the like.
            #"\s*[\(\[][^\)\]]*\b(official|video|audio|lyrics?|visuali[sz]er|clip|m/?v|hd|4k|hq|premiere)\b[^\)\]]*[\)\]]"#,
            #"\s*[|｜].*$"#,
            #"\s+-\s+youtube$"#,
            #"\s+(official\s+)?(music\s+)?(video|audio|lyrics?\s+video|visuali[sz]er)$"#
        ] {
            title = title.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        title = title.trimmingCharacters(in: .whitespaces)

        let channel = query.artist
            .replacingOccurrences(of: #"\s*-\s*topic$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"(?<=[a-z])VEVO$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        var found: [(title: String, artist: String)] = []

        // "Series Song - Real Title (TAG) - Channel": the channel repeated at the end and tags in
        // brackets are noise, and each piece between dashes may be the song. These come before the
        // whole title, since records filed under a long video title are often another song's.
        var pieces = title.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces) }
        if pieces.count > 1, let last = pieces.last, sameArtist(last, channel) { pieces.removeLast() }
        if pieces.count > 1, !channel.isEmpty {
            for piece in pieces.reversed() {
                let bare = piece.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]\s*$"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                if !bare.isEmpty { found.append((bare, channel)) }
            }
        }

        if let split = title.range(of: #"\s+[-–—]\s+"#, options: .regularExpression) {
            let left = String(title[..<split.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(title[split.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !left.isEmpty, !right.isEmpty {
                found.append((right, left))
                found.append((left, right))
            }
        }
        // YouTube Music and uploads by the artist: the title is the song, the channel the artist.
        if !title.isEmpty, !channel.isEmpty { found.append((title, channel)) }
        return found
    }

    /// With `strict`, the record LRCLIB picks itself must also have the names asked for.
    private static func lookUp(_ query: LyricsQuery, strict: Bool) async -> Outcome {
        var fields = [
            URLQueryItem(name: "track_name", value: query.title),
            URLQueryItem(name: "artist_name", value: query.artist)
        ]
        if !query.album.isEmpty {
            fields.append(URLQueryItem(name: "album_name", value: query.album))
        }
        if (1...3600).contains(query.duration) {
            fields.append(URLQueryItem(name: "duration", value: String(query.duration)))
        }
        let search = [
            URLQueryItem(name: "track_name", value: simpleTitle(query.title)),
            // The listing only knows one name, and the records are checked against all of them.
            URLQueryItem(name: "artist_name", value: firstArtist(query.artist))
        ]

        // The direct lookup gives one record, which may be a translation. Only the search shows
        // what else there is, so both are asked at once.
        async let lookup = request("get", fields)
        async let listing = request("search", search)

        var direct: Record?
        var hasFailed = false
        switch await lookup {
        case .data(let data): direct = try? JSONDecoder().decode(Record.self, from: data)
        case .missing: break
        case .failed: hasFailed = true
        }

        if strict, let record = direct,
           !(sameTitle(record.trackName ?? "", query.title) && sameArtist(record.artistName ?? "", query.artist)) {
            direct = nil
        }

        // Words in another alphabet can't be a translation into Latin letters, so they need
        // no second opinion.
        if let direct, usesOtherScript(direct),
           let lyrics = read(direct, allowsTiming: query.duration > 0), lyrics.isTimedOrInstrumental {
            return .found(lyrics)
        }

        var others: [Record] = []
        switch await listing {
        case .data(let data): others = (try? JSONDecoder().decode([Record].self, from: data)) ?? []
        case .missing: break
        case .failed: hasFailed = true
        }

        if let best = bestMatch(for: query, direct: direct, in: others) { return .found(best) }
        return hasFailed ? .failed : .notFound
    }

    private nonisolated struct Candidate {
        let record: Record
        /// How far its length is from the song's, in seconds.
        let gap: Double
        let isDirect: Bool
    }

    /// Only records for the same title and artist count. Wrong words are worse than none.
    static func bestMatch(for query: LyricsQuery, direct: Record?, in records: [Record]) -> Lyrics? {
        func gap(_ record: Record) -> Double {
            query.duration > 0 ? abs((record.duration ?? 0) - Double(query.duration)) : .infinity
        }

        var candidates: [Candidate] = []
        // LRCLIB matched this one itself.
        if let direct {
            candidates.append(Candidate(record: direct, gap: query.duration > 0 ? 0 : .infinity, isDirect: true))
        }
        for record in records where direct?.id == nil || record.id != direct?.id {
            guard sameTitle(record.trackName ?? "", query.title),
                  sameArtist(record.artistName ?? "", query.artist) else { continue }
            candidates.append(Candidate(record: record, gap: gap(record), isDirect: false))
        }
        candidates = candidates.filter {
            $0.isDirect || query.duration == 0 || $0.gap <= wordsTolerance
        }

        // People file translations under the song's own name. When a good share of the records
        // are in another alphabet, that is taken to be the language it is sung in.
        let originals = candidates.filter { usesOtherScript($0.record) }
        let isNamedInOtherScript = isOtherScript(query.title + query.artist)
        if !originals.isEmpty,
           isNamedInOtherScript || (originals.count >= 2 && originals.count * 4 >= candidates.count) {
            candidates = originals
        }

        // LRCLIB's own pick first, then the closest in length.
        let ordered = candidates.enumerated().sorted { first, second in
            let a = first.element, b = second.element
            if a.isDirect != b.isDirect { return a.isDirect }
            return a.gap == b.gap ? first.offset < second.offset : a.gap < b.gap
        }
        .map { $0.element }

        for candidate in ordered where candidate.isDirect || candidate.gap <= timingTolerance {
            if let lyrics = read(candidate.record, allowsTiming: query.duration > 0),
               lyrics.isTimedOrInstrumental {
                return lyrics
            }
        }
        for candidate in ordered {
            if let lyrics = read(candidate.record, allowsTiming: false) { return lyrics }
        }
        return nil
    }

    private static func usesOtherScript(_ record: Record) -> Bool {
        let words = record.plainLyrics ?? ""
        if !words.isEmpty { return isOtherScript(words) }
        let timed = Lyrics.parseTimed(record.syncedLyrics ?? "")
        return isOtherScript(timed.map(\.text).joined())
    }

    /// Whether a good part of the letters are something other than Latin ones. Songs in other
    /// alphabets often have some English in them.
    static func isOtherScript(_ text: String) -> Bool {
        var letters = 0
        var others = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            letters += 1
            switch scalar.value {
            // Latin, its accented forms, and the wide versions.
            case 0..<0x0370, 0x1D00..<0x1F00, 0x2C60..<0x2C80, 0xA720..<0xA800, 0xFF21..<0xFF5B: break
            default: others += 1
            }
        }
        return letters > 0 && others * 10 > letters * 3
    }

    static func read(_ record: Record, allowsTiming: Bool) -> Lyrics? {
        if record.instrumental == true { return .instrumental }

        if allowsTiming, let synced = record.syncedLyrics {
            let lines = Lyrics.parseTimed(synced)
            if lines.contains(where: { !$0.text.isEmpty }) { return .timed(lines) }
        }

        let lines = (record.plainLyrics ?? "")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return lines.contains(where: { !$0.isEmpty }) ? .plain(lines) : nil
    }

    /// Drops the additions that differ between catalogs, such as "(feat. …)" or "- Remastered 2011".
    /// Others, like "Live" or "Remix", mean a different recording and stay.
    static func simpleTitle(_ title: String) -> String {
        [
            #"\s*[\(\[][^\)\]]*\b(feat|ft|featuring|remaster|remastered)\b[^\)\]]*[\)\]]"#,
            #"\s+-\s+[^-]*\bremaster(ed)?\b[^-]*$"#,
            #"\s+(feat\.|ft\.)\s.*$"#
        ]
        .reduce(title) { $0.replacingOccurrences(of: $1, with: "", options: [.regularExpression, .caseInsensitive]) }
        .trimmingCharacters(in: .whitespaces)
    }

    private static func letters(_ text: String) -> String {
        String(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber })
    }

    private static func sameTitle(_ first: String, _ second: String) -> Bool {
        let a = letters(simpleTitle(first))
        return !a.isEmpty && a == letters(simpleTitle(second))
    }

    private static func firstArtist(_ names: String) -> String {
        let separators = #"\s*(,|&|;|\bfeat\.|\bft\.|\s+x\s+)"#
        let end = names.range(of: separators, options: [.regularExpression, .caseInsensitive])?.lowerBound
        let first = String(names[..<(end ?? names.endIndex)]).trimmingCharacters(in: .whitespaces)
        return first.isEmpty ? names : first
    }

    /// Catalogs list several artists differently, so one list containing the other's first name counts.
    private static func sameArtist(_ first: String, _ second: String) -> Bool {
        func lead(_ names: String) -> String {
            let separators = #"\s*(,|&|;|\bfeat\.|\bft\.|\s+x\s+)"#
            let end = names.range(of: separators, options: [.regularExpression, .caseInsensitive])?.lowerBound
            return letters(String(names[..<(end ?? names.endIndex)]))
        }
        let a = letters(first), b = letters(second)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || lead(first) == lead(second)
    }

    private nonisolated enum Reply {
        case data(Data)
        case missing
        case failed
    }

    private static func request(_ path: String, _ fields: [URLQueryItem]) async -> Reply {
        guard var components = URLComponents(string: "https://lrclib.net/api/\(path)") else { return .failed }
        components.queryItems = fields
        // A bare "+" would be read as a space.
        let encoded = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components.percentEncodedQuery = encoded

        guard let url = components.url,
              let (data, response) = try? await session.data(from: url),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .failed }

        switch status {
        case 200: return .data(data)
        case 404: return .missing
        default: return .failed
        }
    }
}

private extension Lyrics {
    nonisolated var isTimedOrInstrumental: Bool {
        if case .plain = self { return false }
        return true
    }
}
