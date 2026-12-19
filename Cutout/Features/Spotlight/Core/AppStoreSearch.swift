//
//  AppStoreSearch.swift
//  Cutout
//
//  iPhone apps by name, from the App Store's search. What was typed is sent to Apple to do this,
//  which is why it can be switched off in Settings.
//

import Foundation

nonisolated struct StoreApp: Equatable, Sendable {
    let name: String
    let seller: String
    let artworkURL: URL?
    let pageURL: URL
}

nonisolated enum AppStoreSearch {
    private nonisolated struct Listing: Decodable {
        let trackName: String?
        let sellerName: String?
        let artworkUrl100: String?
        let artworkUrl512: String?
        let trackViewUrl: String?
    }
    private nonisolated struct Response: Decodable { let results: [Listing] }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        return URLSession(configuration: configuration)
    }()

    static func requestURL(for text: String, country: String, limit: Int = 10) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: text), URLQueryItem(name: "entity", value: "software"),
            URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "country", value: country)
        ]
        return components?.url
    }

    static func parse(_ data: Data) -> [StoreApp] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
        return response.results.compactMap { listing in
            guard let name = listing.trackName, let page = listing.trackViewUrl.flatMap(URL.init(string:)),
                  page.scheme == "https", page.host?.hasSuffix("apple.com") == true else { return nil }
            // Apple serves its artwork from this domain.
            let artwork = (listing.artworkUrl100 ?? listing.artworkUrl512).flatMap(URL.init(string:))
                .flatMap { $0.scheme == "https" && $0.host?.hasSuffix(".mzstatic.com") == true ? $0 : nil }
            return StoreApp(name: name, seller: listing.sellerName ?? "", artworkURL: artwork, pageURL: page)
        }
    }

    /// Nil if the search couldn't be made.
    static func search(_ text: String, country: String = Locale.current.region?.identifier ?? "US") async -> [StoreApp]? {
        guard let url = requestURL(for: text, country: country),
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data)
    }

    static func results(for query: String, in apps: [StoreApp]) -> [SpotlightResult] {
        apps.compactMap { app in
            guard let score = NameMatch.score(app.name, query: query) else { return nil }
            return SpotlightResult(
                id: "store:" + app.pageURL.absoluteString, kind: .phoneApp, title: app.name,
                subtitle: app.seller.isEmpty ? "iPhone App" : "iPhone App · " + app.seller,
                url: opensInStore(app.pageURL), artworkURL: app.artworkURL, score: score)
        }
    }

    /// The App Store app takes the page, where a browser would only show a web page.
    static func opensInStore(_ page: URL) -> URL {
        guard page.host == "apps.apple.com" || page.host == "itunes.apple.com",
              var components = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return page }
        components.scheme = "itms-apps"
        return components.url ?? page
    }
}
