//
//  SpotlightResult.swift
//  Cutout
//

import Foundation

nonisolated enum SpotlightKind: String, Sendable {
    case app, file, folder, video, audio, image, document, phoneApp, web, calc
}

nonisolated struct SpotlightResult: Identifiable, Equatable, Sendable {
    let id: String
    let kind: SpotlightKind
    let title: String
    let subtitle: String
    /// What opens: the item itself, or an iPhone app's page in the App Store.
    let url: URL
    let artworkURL: URL?
    let score: Int
    /// For a calculator answer: what Return puts on the clipboard.
    var copyText: String?
    /// For equation answers: the unknown shown as the icon, like x₁.
    var symbol: String? = nil

    /// Something in the file system, which Finder can show.
    var isLocal: Bool { kind != .phoneApp && kind != .web && kind != .calc }
}

nonisolated struct SpotlightSection: Identifiable, Equatable, Sendable {
    enum Group: String, Sendable {
        case recent = "Recent", calculator = "Calculator", apps = "Applications", files = "Files",
             phoneApps = "iPhone Apps", web = "Web"
    }
    let group: Group
    let results: [SpotlightResult]
    var id: String { group.rawValue }
}

nonisolated enum SpotlightRanker {
    /// Best first. A name that is shorter, or alphabetically first, wins a tie.
    static func sorted(_ results: [SpotlightResult]) -> [SpotlightResult] {
        results.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.title.count != $1.title.count { return $0.title.count < $1.title.count }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    /// A calculator answer leads, then Mac apps, then files, then iPhone apps, however well each
    /// matched. With a prefix there is only one kind, so it gets more room.
    static func arrange(apps: [SpotlightResult], files: [SpotlightResult], phoneApps: [SpotlightResult],
                        calc: [SpotlightResult] = [], web: [SpotlightResult] = [],
                        scope: SpotlightScope) -> [SpotlightSection] {
        func section(_ group: SpotlightSection.Group, _ results: [SpotlightResult], limit: Int) -> SpotlightSection? {
            let top = Array(sorted(results).prefix(limit))
            return top.isEmpty ? nil : SpotlightSection(group: group, results: top)
        }
        switch scope {
        case .calc:
            return calc.isEmpty ? [] : [SpotlightSection(group: .calculator, results: calc)]
        case .web:
            return [section(.web, web, limit: 4)].compactMap { $0 }
        case .everything:
            return [calc.isEmpty ? nil : SpotlightSection(group: .calculator, results: calc),
                    section(.apps, apps, limit: 5), section(.files, files, limit: 5),
                    section(.phoneApps, phoneApps, limit: 4)].compactMap { $0 }
        default:
            let group: SpotlightSection.Group = scope == .apps ? .apps : scope == .phoneApps ? .phoneApps : .files
            return [section(group, apps + files + phoneApps, limit: 12)].compactMap { $0 }
        }
    }
}
