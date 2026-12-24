//
//  SpotlightSearch.swift
//  Cutout
//
//  Runs a search as it is typed. Apps on this Mac answer at once, files come from the Spotlight
//  index a moment later, and iPhone apps from the App Store last of all.
//

import Foundation
import Combine

/// Asks the Spotlight index for the paths of what matches.
@MainActor
final class IndexedFileSearch {
    private var query: NSMetadataQuery?
    private var observer: NSObjectProtocol?
    private var continuation: CheckedContinuation<[String], Never>?

    func paths(matching predicate: NSPredicate, limit: Int = 400, scopes: [Any] = [NSMetadataQueryUserHomeScope],
               sortedBy key: String = "kMDItemLastUsedDate") async -> [String] {
        cancel()
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            let query = NSMetadataQuery()
            query.predicate = predicate
            query.searchScopes = scopes
            // What was used lately is likelier to be what is wanted.
            query.sortDescriptors = [NSSortDescriptor(key: key, ascending: false)]
            observer = NotificationCenter.default.addObserver(
                forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main
            ) { [weak self, weak query] _ in
                MainActor.assumeIsolated {
                    guard let self, let query else { return }
                    query.disableUpdates()
                    var found: [String] = []
                    for index in 0..<min(query.resultCount, limit) {
                        if let item = query.result(at: index) as? NSMetadataItem,
                           let path = item.value(forAttribute: NSMetadataItemPathKey) as? String {
                            found.append(path)
                        }
                    }
                    self.finish(found)
                }
            }
            self.query = query
            query.start()
        }
    }

    func cancel() { finish([]) }

    private func finish(_ paths: [String]) {
        query?.stop()
        query = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        let waiting = continuation
        continuation = nil
        waiting?.resume(returning: paths)
    }
}

@MainActor
final class SpotlightSearch: ObservableObject {
    @Published private(set) var sections: [SpotlightSection] = []
    @Published private(set) var query = SpotlightQuery.parse("")
    /// True until the last of the places being searched has answered.
    @Published private(set) var isSearching = false
    /// What to write after a trailing "=": the answer to the sum or equation.
    @Published private(set) var ghost: String?
    var searchesPhoneApps = true
    var webEngine = WebSearchEngine.google

    private var apps: [MacApp] = []
    private var generation = 0
    private var appResults: [SpotlightResult] = []
    private var fileResults: [SpotlightResult] = []
    private var phoneResults: [SpotlightResult] = []
    private var calcResults: [SpotlightResult] = []
    private var webResults: [SpotlightResult] = []
    private var recents: [SpotlightResult] = []
    private var recentTask: Task<Void, Never>?
    private let recentIndex = IndexedFileSearch()
    private var fileTask: Task<Void, Never>?
    private var phoneTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private let index = IndexedFileSearch()
    private var lastText = ""

    var results: [SpotlightResult] { sections.flatMap(\.results) }

    /// Looks through the apps folders again. Quick, and done in the background.
    func refreshApps() {
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { AppIndex.scan() }.value
            guard !Task.isCancelled, let self else { return }
            self.apps = found
            if self.query.isEmpty { self.loadRecents() }
            // The first search can come before the apps do.
            if !self.query.isEmpty { self.update(self.lastText) }
        }
    }

    func update(_ raw: String) {
        generation += 1
        let current = generation
        lastText = raw
        fileTask?.cancel()
        phoneTask?.cancel()
        index.cancel()

        let parsed = SpotlightQuery.parse(raw)
        query = parsed
        appResults = []
        fileResults = []
        phoneResults = []
        calcResults = []
        webResults = []
        ghost = nil
        guard !parsed.isEmpty else {
            isSearching = false
            publish()
            return
        }

        // Maths is worked out at once. Without the prefix it has to look like maths.
        if parsed.scope == .everything || parsed.scope == .calc,
           let answer = EquationSolver.answer(for: parsed.text, lenient: parsed.scope == .calc) {
            calcResults = answer.lines.enumerated().map { index, line in
                SpotlightResult(id: "calc:\(index):" + line.title, kind: .calc, title: line.title, subtitle: line.detail,
                                url: URL(string: "cutout://calculator")!, artworkURL: nil, score: 5000 - index,
                                copyText: line.copy, symbol: line.symbol)
            }
            if let value = answer.ghost, raw.trimmingCharacters(in: .whitespaces).hasSuffix("=") {
                ghost = (raw.hasSuffix(" ") ? "" : " ") + value
            }
        }
        if parsed.scope == .web { webResults = WebSearch.results(for: parsed.text, engine: webEngine) }

        if parsed.scope.includesMacApps { appResults = AppIndex.results(for: parsed.text, in: apps) }

        var waiting = 0
        func done() {
            waiting -= 1
            if waiting <= 0, current == generation { isSearching = false }
        }

        // One letter would match nearly everything, and ask a lot of the index and the network.
        if parsed.scope.includesIndexedItems, parsed.text.count >= 2 {
            waiting += 1
            fileTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let self else { return }
                // The index and a look through the usual folders run together. The index can be
                // behind or leave out folders, and the scan fills in.
                let scan = Task.detached(priority: .userInitiated) {
                    FileScan.paths(words: parsed.words, scope: parsed.scope, isCancelled: { Task.isCancelled })
                }
                var paths: [String] = []
                if let predicate = FileSearch.predicate(words: parsed.words, scope: parsed.scope) {
                    paths = await self.index.paths(matching: predicate)
                }
                let scanned = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
                guard !Task.isCancelled, current == self.generation else { return }
                var seen = Set(paths)
                for path in scanned where seen.insert(path).inserted { paths.append(path) }
                self.fileResults = FileSearch.results(for: parsed.text, paths: paths, scope: parsed.scope)
                self.publish()
                done()
            }
        }
        if parsed.scope.includesPhoneApps, searchesPhoneApps, parsed.text.count >= 2 {
            waiting += 1
            phoneTask = Task { [weak self] in
                // Waits for a pause in the typing, so that not every letter is sent.
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, let self else { return }
                let found = await AppStoreSearch.search(parsed.text)
                guard !Task.isCancelled, current == self.generation else { return }
                self.phoneResults = AppStoreSearch.results(for: parsed.text, in: found ?? [])
                self.publish()
                done()
            }
        }
        isSearching = waiting > 0
        publish()
    }

    func clear() { update("") }

    // MARK: - Recent items

    /// What was opened lately, and for a new user what the Mac has had open lately.
    func loadRecents() {
        recentTask?.cancel()
        let stored = RecentItems.load()
        recents = stored
        publishIfIdle()
        guard stored.count < 6 else { return }

        recentTask = Task { [weak self] in
            guard let self else { return }
            let since = Date().addingTimeInterval(-30 * 24 * 3600)
            let predicate = NSPredicate(format: "%K > %@", "kMDItemLastUsedDate", since as NSDate)
            let paths = await self.recentIndex.paths(matching: predicate, limit: 80, scopes: [NSMetadataQueryLocalComputerScope])
            guard !Task.isCancelled else { return }
            var extra: [SpotlightResult] = []
            let known = Dictionary(self.apps.map { ($0.url.path, $0) }, uniquingKeysWith: { first, _ in first })
            for path in paths {
                if path.hasSuffix(".app") {
                    guard let app = known[path] else { continue }
                    extra.append(AppIndex.results(for: app.name, in: [app]).first.map {
                        SpotlightResult(id: $0.id, kind: .app, title: $0.title, subtitle: $0.subtitle, url: $0.url,
                                        artworkURL: nil, score: 0)
                    } ?? SpotlightResult(id: "app:" + path, kind: .app, title: app.name, subtitle: "", url: app.url, artworkURL: nil, score: 0))
                } else if let file = FileSearch.recentResult(path: path, rank: 0) {
                    extra.append(file)
                }
            }
            var seen = Set(stored.map(\.id))
            var merged = stored
            for item in extra where seen.insert(item.id).inserted && merged.count < RecentItems.limit {
                merged.append(SpotlightResult(id: item.id, kind: item.kind, title: item.title, subtitle: item.subtitle, url: item.url,
                                              artworkURL: item.artworkURL, score: 10_000 - merged.count))
            }
            self.recents = merged
            self.publishIfIdle()
        }
    }

    private func publishIfIdle() {
        if query.isEmpty { publish() }
    }

    private func publish() {
        if query.isEmpty {
            let shown = recents.filter { query.scope.accepts($0.kind) }
            sections = shown.isEmpty ? [] : [SpotlightSection(group: .recent, results: Array(shown.prefix(RecentItems.limit)))]
            return
        }
        sections = SpotlightRanker.arrange(apps: appResults, files: fileResults, phoneApps: phoneResults,
                                           calc: calcResults, web: webResults, scope: query.scope)
    }
}
