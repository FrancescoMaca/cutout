//
//  WebSearch.swift
//  Cutout
//
//  "web: something" opens a search for it in the browser. An address is opened as it is.
//

import Foundation

nonisolated enum WebSearchEngine: String, CaseIterable, Identifiable, Sendable {
    case google, duckDuckGo, bing, brave

    var id: String { rawValue }

    var title: String {
        switch self {
        case .google: return "Google"
        case .duckDuckGo: return "DuckDuckGo"
        case .bing: return "Bing"
        case .brave: return "Brave"
        }
    }

    private var base: String {
        switch self {
        case .google: return "https://www.google.com/search"
        case .duckDuckGo: return "https://duckduckgo.com/"
        case .bing: return "https://www.bing.com/search"
        case .brave: return "https://search.brave.com/search"
        }
    }

    func searchURL(for text: String) -> URL? {
        var components = URLComponents(string: base)
        components?.queryItems = [URLQueryItem(name: "q", value: text)]
        return components?.url
    }
}

nonisolated enum WebSearch {
    /// An address typed as one: with http(s)://, or a name with dots and no spaces, like apple.com/mac.
    static func address(in text: String) -> URL? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: { $0.isWhitespace }) else { return nil }
        let lower = typed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return URL(string: typed).flatMap { $0.host?.isEmpty == false ? $0 : nil }
        }
        let host = typed.split(separator: "/", maxSplits: 1).first.map(String.init) ?? typed
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }),
              labels.last!.count >= 2, labels.last!.allSatisfy({ $0.isLetter }) else { return nil }
        return URL(string: "https://" + typed)
    }

    static func results(for text: String, engine: WebSearchEngine) -> [SpotlightResult] {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return [] }
        var results: [SpotlightResult] = []
        if let address = address(in: typed) {
            results.append(SpotlightResult(
                id: "web:open:" + address.absoluteString, kind: .web, title: "Open \(address.host ?? typed)",
                subtitle: address.absoluteString, url: address, artworkURL: nil, score: 2000))
        }
        if let search = engine.searchURL(for: typed) {
            results.append(SpotlightResult(
                id: "web:search:" + typed, kind: .web, title: "Search \(engine.title) for “\(typed)”",
                subtitle: search.host ?? "", url: search, artworkURL: nil, score: 1000))
        }
        return results
    }
}
