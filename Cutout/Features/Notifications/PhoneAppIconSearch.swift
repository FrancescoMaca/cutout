//
//  PhoneAppIconSearch.swift
//  Cutout
//

import Foundation

/// Finds the icon of an iPhone app that isn't on this Mac, using Apple's App Store search.
/// All that is known is the app's name, so only a close match on the name is accepted.
/// The request carries that name and the Mac's region, and nothing from the notification's message.
nonisolated enum PhoneAppIconSearch {
    nonisolated enum Outcome: Sendable {
        case found(Data)
        /// The search worked, but no app has a name that matches well enough.
        case noMatch
        /// Worth trying again later.
        case failed
    }

    nonisolated struct Listing: Decodable {
        let trackName: String?
        let artworkUrl512: String?
        let artworkUrl100: String?
    }

    private nonisolated struct Response: Decodable {
        let results: [Listing]
    }

    /// Keeps no cookies and writes no cache to disk.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        return URLSession(configuration: configuration)
    }()

    static func icon(forAppNamed name: String) async -> Outcome {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: name),
            URLQueryItem(name: "entity", value: "software"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")
        ]
        guard let url = components?.url,
              let data = await download(url),
              let response = try? JSONDecoder().decode(Response.self, from: data)
        else { return .failed }

        guard let listing = bestMatch(for: name, in: response.results),
              let address = listing.artworkUrl512 ?? listing.artworkUrl100,
              let artwork = URL(string: address),
              // Apple serves its artwork from this domain.
              artwork.scheme == "https", artwork.host?.hasSuffix(".mzstatic.com") == true
        else { return .noMatch }

        guard let image = await download(artwork) else { return .failed }
        return .found(image)
    }

    /// Results arrive with the most relevant first. An app with exactly this name wins, then one
    /// with a tagline after the name ("Gmail - Email by Google"), then one whose name starts
    /// with it ("WhatsApp Messenger"). Short names are too common for that last kind of match.
    static func bestMatch(for name: String, in listings: [Listing]) -> Listing? {
        let wanted = simplified(name)
        guard !wanted.isEmpty else { return nil }

        let named = listings.compactMap { listing in
            listing.trackName.map { (listing: listing, name: simplified($0)) }
        }
        if let exact = named.first(where: { $0.name == wanted }) {
            return exact.listing
        }
        if let tagged = named.first(where: { entry in
            [" - ", " – ", " — ", ": ", " | ", ", "].contains { entry.name.hasPrefix(wanted + $0) }
        }) {
            return tagged.listing
        }
        guard wanted.count >= 5 else { return nil }
        return named.first { $0.name.hasPrefix(wanted + " ") }?.listing
    }

    private static func simplified(_ text: String) -> String {
        NotificationDevice.clean(text).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func download(_ url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
