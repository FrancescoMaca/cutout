//
//  AddonManager.swift
//  Cutout
//
//  Loads the add-ons installed in ~/Library/Application Support/Cutout/Addons, and installs, updates
//  and removes them. What can be installed comes from a catalog, an index.json kept with the add-ons
//  on GitHub. Each entry names a zip and its SHA-256, and the add-on inside is checked against
//  Cutout's own signature before any of its code runs.
//

import AppKit
import SwiftUI
import CryptoKit
import Security

/// The add-ons Cutout itself knows by name, for the few places that use one.
enum AddonIDs {
    static let spotlight = "com.swondi.cutout.addon.spotlight"
    static let clipboard = "com.swondi.cutout.addon.clipboard"
}

/// The parts of Cutout that add-ons reach through their host. Filled in once the island exists.
final class AddonHostContext {
    var screen: () -> NSScreen? = { nil }
    var pinnedSpace: () -> PinnedSpace? = { nil }
    var island: () -> IslandModel? = { nil }
    var openSettings: (String) -> Void = { _ in }
    /// The name of an add-on's island page, if it has one.
    var tabKey: (String) -> String? = { _ in nil }
    var isInstalled: (String) -> Bool = { _ in false }
    var perform: (String, String) -> Void = { _, _ in }
}

/// What Cutout offers an add-on. Each add-on has its own.
final class AddonHost: NSObject, CutoutAddonHost {
    private let addonID: String
    private let context: AddonHostContext

    init(addonID: String, context: AddonHostContext) {
        self.addonID = addonID
        self.context = context
    }

    func islandScreen() -> NSScreen? { context.screen() }

    func pinToIslandSpace(_ window: NSWindow) { context.pinnedSpace()?.pin(window) }

    func log(_ message: String) { NSLog("[add-on %@] %@", addonID, message) }

    func holdIslandOpen() { context.island()?.holdOpen = true }

    func releaseIslandHold() { context.island()?.releaseKeyboardHold() }

    func showToast(_ id: String) { context.island()?.presentToast(.addonToast("\(addonID)/\(id)")) }

    func openSettings() { context.openSettings(addonID) }

    func openIslandPage() {
        guard let key = context.tabKey(addonID), let tab = IslandTab(rawValue: key) else { return }
        context.island()?.open(tab)
    }

    func setIslandPageSize(width: Double, height: Double) {
        context.island()?.setAddonPageSize(CGSize(width: width, height: height))
    }

    func resetIslandPageSize() { context.island()?.setAddonPageSize(nil) }

    func isInstalled(addon id: String) -> Bool { context.isInstalled(id) }

    func perform(_ action: String, inAddon id: String) { context.perform(action, id) }
}

@MainActor
final class AddonManager: ObservableObject {
    struct Installed: Identifiable, Equatable {
        let id: String
        let name: String
        let version: String
        let summary: String
        let symbol: String
        let color: Color
        let url: URL
        /// Still being tried out; shown with a Beta mark.
        var isBeta = false
        /// The kind of add-on it is, such as "System", for the Add-ons page to gather them.
        var group: String?
        /// What the add-on's settings page is made of, for the search to look through.
        let settingTitles: [String]

        static func == (a: Installed, b: Installed) -> Bool { a.id == b.id && a.version == b.version }
    }

    struct CatalogEntry: Identifiable, Decodable, Equatable {
        let id: String
        let name: String
        let version: String
        let summary: String
        let symbol: String?
        let apiVersion: Int
        let minAppVersion: String?
        let url: URL
        let sha256: String
        let beta: Bool?
        let group: String?
    }

    /// One thing an add-on puts in the island.
    struct Contribution: Identifiable, Equatable {
        let addonID: String
        let slot: String
        /// What the add-on knows it by.
        let contributionID: String
        let title: String
        let symbol: String
        /// The page of the System page it belongs to, for its controls.
        let page: String
        let size: CGSize
        /// The name a page of the island goes by, when it has kept one from before it was an add-on.
        let tabID: String?

        var id: String { key }
        var key: String { tabID ?? "\(addonID)/\(contributionID)" }
    }

    private struct CatalogIndex: Decodable { let addons: [CatalogEntry] }

    enum CatalogState: Equatable {
        case idle, loading
        case failed(String)
    }

    /// Where the list of add-ons is kept. A file: address works too, for trying an add-on out.
    static let defaultIndexURL = "https://raw.githubusercontent.com/FrancescoMaca/cutout-addons/main/index.json"

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cutout/Addons", isDirectory: true)
    }

    let context = AddonHostContext()

    init() {
        context.tabKey = { [weak self] id in
            self?.contributions.first { $0.addonID == id && $0.slot == AddonContribution.tab }?.key
        }
    }

    @Published private(set) var installed: [Installed] = []
    /// What the installed add-ons add to the island.
    @Published private(set) var contributions: [Contribution] = []
    @Published private(set) var catalog: [CatalogEntry] = []
    @Published private(set) var catalogState: CatalogState = .idle
    /// Add-ons being downloaded or removed right now.
    @Published private(set) var busy: Set<String> = []
    /// Something was updated that is still running its old code until Cutout restarts.
    @Published private(set) var restartNeeded = false
    @Published var message: String?

    private struct Running {
        let addon: CutoutAddon
        let schema: [[String: Any]]
        let contributions: [Contribution]
    }

    private var running: [String: Running] = [:]
    /// The version of each add-on's code that is in memory. Code can't be unloaded.
    private var resident: [String: String] = [:]

    // MARK: - Starting and stopping

    /// Loads everything that is installed. Called once, when Cutout starts.
    func start() {
        restoreOrphanedSpotlightShortcut()
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: Self.directory, includingPropertiesForKeys: nil)) ?? []
        for url in urls where url.pathExtension == AddonAPI.bundleExtension {
            do { try load(url) } catch { NSLog("Add-on %@ wasn't loaded: %@", url.lastPathComponent, "\(error)") }
        }
        sortInstalled()
        publishContributions()
    }

    /// Cutout is quitting.
    func stopAll() {
        for entry in running.values { entry.addon.stop() }
        running.removeAll()
    }

    // MARK: - Using an add-on

    func settingsPage(for id: String) -> [[String: Any]] { running[id]?.schema ?? [] }

    func settingsState(for id: String) -> [String: Any] { running[id]?.addon.settingsState() ?? [:] }

    func perform(_ action: String, on id: String) {
        running[id]?.addon.perform(action: action)
        // What the add-on shows in menus and switches may have changed with it.
        objectWillChange.send()
    }

    /// The island closed or left a page, so the sizes add-ons asked for are void. Tells those that had asked.
    func islandPageDidReset() {
        for entry in running.values { entry.addon.islandPageDidReset?() }
    }

    /// The contributions to a slot, in the order the add-ons were loaded.
    func contributions(to slot: String, page: String? = nil) -> [Contribution] {
        contributions.filter { $0.slot == slot && (page == nil || $0.page == page) }
    }

    /// The view an add-on made for one of its contributions. Nothing if it has none.
    func view(for contribution: Contribution) -> AnyView {
        running[contribution.addonID]?.addon.view?(for: contribution.contributionID) as? AnyView ?? AnyView(EmptyView())
    }

    /// The view for a contribution placed in a context.
    func view(for contribution: Contribution, context: [String: Any]) -> AnyView {
        running[contribution.addonID]?.addon.view?(for: contribution.contributionID, context: context) as? AnyView
            ?? AnyView(EmptyView())
    }

    /// Rebuilds what is shown from what is running: the island's menu pages and the slots of other pages.
    private func publishContributions() {
        contributions = installed.flatMap { running[$0.id]?.contributions ?? [] }
        AddonToastSizes.sizes = Dictionary(
            contributions.filter { $0.slot == AddonContribution.toast }.map { ($0.key, $0.size) },
            uniquingKeysWith: { first, _ in first })
        IslandTab.addonTabs = contributions.filter { $0.slot == AddonContribution.tab }.map {
            AddonTab(id: $0.key, title: $0.title, symbolName: $0.symbol, size: $0.size)
        }
    }

    private static func contributions(from raw: [[String: Any]], addonID: String) -> [Contribution] {
        raw.compactMap { item in
            guard let slot = item["slot"] as? String, let id = item["id"] as? String else { return nil }
            return Contribution(
                addonID: addonID, slot: slot, contributionID: id, title: item["title"] as? String ?? "",
                symbol: item["symbol"] as? String ?? "puzzlepiece.extension.fill",
                page: item["page"] as? String ?? "",
                size: CGSize(width: (item["width"] as? Double) ?? 480, height: (item["height"] as? Double) ?? 260),
                tabID: item["tabID"] as? String)
        }
    }

    func isInstalled(_ id: String) -> Bool { installed.contains { $0.id == id } }

    func installedVersion(of id: String) -> String? { installed.first { $0.id == id }?.version }

    // MARK: - Loading

    private enum LoadError: LocalizedError {
        case unreadable, wrongAPI(Int), untrusted, noClass, notAnAddon

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Its Info.plist couldn't be read."
            case .wrongAPI(let version): return "It was made for add-on API \(version), and this Cutout uses \(AddonAPI.version)."
            case .untrusted: return "Its signature isn't valid, or isn't from the same developer as Cutout."
            case .noClass: return "It has no principal class."
            case .notAnAddon: return "Its principal class isn't an add-on."
            }
        }
    }

    @discardableResult
    private func load(_ url: URL) throws -> Installed {
        // Read from the file: Bundle keeps what it read the first time for a path, which after an
        // update in place is the old version's.
        guard let info = Self.info(at: url), let id = info["CFBundleIdentifier"] as? String else { throw LoadError.unreadable }
        let api = info["CutoutAddonAPIVersion"] as? Int ?? 0
        guard api == AddonAPI.version else { throw LoadError.wrongAPI(api) }
        guard Self.isTrusted(url) else { throw LoadError.untrusted }

        let version = info["CFBundleShortVersionString"] as? String ?? "1"
        var schema: [[String: Any]] = []
        if running[id] == nil {
            guard let bundle = Bundle(url: url) else { throw LoadError.unreadable }
            try bundle.loadAndReturnError()
            guard let type = bundle.principalClass as? NSObject.Type else { throw LoadError.noClass }
            guard let addon = type.init() as? CutoutAddon else { throw LoadError.notAnAddon }
            addon.start(host: AddonHost(addonID: id, context: context))
            schema = addon.settingsPage()
            let contributions = Self.contributions(from: addon.contributions?() ?? [], addonID: id)
            running[id] = Running(addon: addon, schema: schema, contributions: contributions)
            resident[id] = version
        } else {
            schema = running[id]?.schema ?? []
        }

        let entry = Installed(
            id: id, name: info["CFBundleName"] as? String ?? id, version: version,
            summary: info["CutoutAddonSummary"] as? String ?? "",
            symbol: info["CutoutAddonSymbol"] as? String ?? "puzzlepiece.extension.fill",
            color: Self.color(named: info["CutoutAddonColor"] as? String), url: url,
            isBeta: info["CutoutAddonBeta"] as? Bool ?? false,
            group: info["CutoutAddonGroup"] as? String,
            settingTitles: schema.flatMap { ($0["items"] as? [[String: Any]]) ?? [] }
                .filter { ["toggle", "choice", "slider", "button"].contains($0["type"] as? String) }
                .compactMap { $0["title"] as? String })
        installed.removeAll { $0.id == id }
        installed.append(entry)
        publishContributions()
        return entry
    }

    nonisolated private static func info(at bundle: URL) -> [String: Any]? {
        NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
    }

    /// Opens Cutout again, which is how an updated add-on's new code gets in.
    func relaunch() {
        let path = Bundle.main.bundlePath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", path]
        try? process.run()
        NSApp.terminate(nil)
    }

    private func sortInstalled() {
        installed.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func color(named name: String?) -> Color {
        switch name {
        case "yellow": return .yellow
        case "red": return .red
        case "orange": return .orange
        case "green": return .green
        case "teal": return .teal
        case "blue": return .blue
        case "indigo": return .indigo
        case "purple": return .purple
        case "pink": return .pink
        case "mint": return .mint
        case "cyan": return .cyan
        case "brown": return .brown
        default: return .gray
        }
    }

    // MARK: - Trust

    /// The developer team Cutout itself is signed by. A local build has none.
    private static var hostTeam: String? {
        var me: SecCode?
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Code that isn't validly signed, or isn't signed by the developer who signed Cutout, doesn't run.
    private static func isTrusted(_ url: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var requirement: SecRequirement?
        if let team = hostTeam {
            let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
            guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return false }
        }
        return SecStaticCodeCheckValidityWithErrors(
            code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), requirement, nil) == errSecSuccess
    }

    // MARK: - Catalog

    private var indexURL: URL? {
        URL(string: UserDefaults.standard.string(forKey: "addonIndexURL") ?? Self.defaultIndexURL)
    }

    func refreshCatalog() {
        guard catalogState != .loading, let url = indexURL else { return }
        catalogState = .loading
        Task {
            do {
                // Always asks again: GitHub lets the list be cached for minutes, which hides a new add-on.
                // GitHub's servers keep a copy for five minutes too, so each ask carries a new number to skip it.
                var address = URLComponents(url: url, resolvingAgainstBaseURL: false)
                if url.scheme != "file" {
                    address?.queryItems = [URLQueryItem(name: "t", value: "\(Int(Date().timeIntervalSince1970))")]
                }
                let (data, response) = try await URLSession.shared.data(for: URLRequest(
                    url: address?.url ?? url, cachePolicy: .reloadIgnoringLocalCacheData))
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    throw URLError(.badServerResponse)
                }
                let index = try JSONDecoder().decode(CatalogIndex.self, from: data)
                catalog = index.addons.filter { $0.apiVersion == AddonAPI.version }
                catalogState = .idle
            } catch {
                catalog = []
                catalogState = .failed("The list of add-ons couldn't be loaded. Check your connection and try again.")
            }
        }
    }

    /// An entry that has a newer version than the installed one.
    func hasUpdate(_ entry: CatalogEntry) -> Bool {
        guard let current = installedVersion(of: entry.id) else { return false }
        return entry.version.compare(current, options: .numeric) == .orderedDescending
    }

    // MARK: - Installing

    func install(_ entry: CatalogEntry) {
        guard !busy.contains(entry.id) else { return }
        busy.insert(entry.id)
        message = nil
        Task {
            defer { busy.remove(entry.id) }
            do {
                let (file, _) = try await URLSession.shared.download(from: entry.url)
                let digest = try await Task.detached { try Self.sha256(of: file) }.value
                guard digest.caseInsensitiveCompare(entry.sha256) == .orderedSame else {
                    throw InstallError.checksum
                }
                try await install(zip: file, expecting: entry.id)
            } catch {
                message = "\(entry.name) wasn't installed. \(error.localizedDescription)"
            }
        }
    }

    /// Installs an add-on from a zip on this Mac.
    func installFile(_ zip: URL) {
        Task {
            do { try await install(zip: zip, expecting: nil) } catch {
                message = "The add-on wasn't installed. \(error.localizedDescription)"
            }
        }
    }

    private enum InstallError: LocalizedError {
        case checksum, empty, mismatch

        var errorDescription: String? {
            switch self {
            case .checksum: return "The download didn't match its checksum."
            case .empty: return "There was no add-on in it."
            case .mismatch: return "It wasn't the add-on that was asked for."
            }
        }
    }

    private func install(zip: URL, expecting id: String?) async throws {
        let stage = FileManager.default.temporaryDirectory.appendingPathComponent("cutout-addon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stage) }

        try await Task.detached { try Self.unzip(zip, to: stage) }.value
        let found = (try? FileManager.default.contentsOfDirectory(at: stage, includingPropertiesForKeys: nil)) ?? []
        guard let bundle = found.first(where: { $0.pathExtension == AddonAPI.bundleExtension }) else { throw InstallError.empty }
        guard let newID = Self.info(at: bundle)?["CFBundleIdentifier"] as? String else { throw LoadError.unreadable }
        if let id, id != newID { throw InstallError.mismatch }
        guard Self.isTrusted(bundle) else { throw LoadError.untrusted }

        let destination = Self.directory.appendingPathComponent(bundle.lastPathComponent)
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let hadOld = installed.contains { $0.id == newID }
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try FileManager.default.moveItem(at: bundle, to: destination)

        let entry = try load(destination)
        sortInstalled()
        publishContributions()
        // The old code of an add-on that was already running stays in memory until Cutout restarts.
        if hadOld, let version = resident[newID], version != entry.version { restartNeeded = true }
    }

    nonisolated private static func unzip(_ zip: URL, to folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, folder.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
    }

    nonisolated private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Removing

    /// What the add-on wants the person told before it goes, if it keeps data of theirs.
    func removalPrompt(for id: String) -> String? {
        running[id]?.addon.removalPrompt?()
    }

    func remove(_ id: String, eraseData: Bool = false) {
        guard let entry = installed.first(where: { $0.id == id }) else { return }
        if let addon = running[id]?.addon {
            if eraseData { addon.eraseData?() }
            addon.stop()
            addon.uninstall?()
        }
        running[id] = nil
        try? FileManager.default.removeItem(at: entry.url)
        installed.removeAll { $0.id == id }
        publishContributions()
        message = nil
    }

    // MARK: - Leftovers

    /// Cutout used to include the search. If it had turned off macOS's ⌘Space and the add-on isn't
    /// here, nothing would answer the key, so it's handed back.
    private func restoreOrphanedSpotlightShortcut() {
        let released = "spotlightShortcutReleased"
        guard UserDefaults.standard.bool(forKey: released),
              !FileManager.default.fileExists(atPath: Self.directory.appendingPathComponent("Spotlight.\(AddonAPI.bundleExtension)").path)
        else { return }
        UserDefaults.standard.set(false, forKey: released)

        let domain = "com.apple.symbolichotkeys" as CFString
        let listKey = "AppleSymbolicHotKeys" as CFString
        var list = (CFPreferencesCopyAppValue(listKey, domain) as? [String: Any]) ?? [:]
        guard var entry = list["64"] as? [String: Any] else { return }
        entry["enabled"] = true
        list["64"] = entry
        CFPreferencesSetAppValue(listKey, list as CFDictionary, domain)
        CFPreferencesAppSynchronize(domain)
    }
}
