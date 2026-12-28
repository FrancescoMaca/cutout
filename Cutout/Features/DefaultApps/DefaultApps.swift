//
//  DefaultApps.swift
//  Cutout
//
//  Chooses which app opens a kind of file, by extension, for the whole Mac: Finder, Spotlight and
//  everything else follow it. It uses the system's own call for this, so macOS may ask once to
//  confirm a change. The choices are remembered and put back at launch, because an app update
//  (Xcode, Office) likes to take them over again.
//

import AppKit
import UniformTypeIdentifiers

struct DefaultAppRule: Codable, Identifiable, Equatable {
    /// Lowercase, without the dot: "csv".
    var ext: String
    /// Where the chosen app is.
    var appPath: String
    /// The app that opened this type before Cutout changed it, to give it back when the rule is removed.
    var previousPath: String?

    var id: String { ext }
    var appURL: URL { URL(fileURLWithPath: appPath) }
    var appName: String { FileManager.default.displayName(atPath: appPath).replacingOccurrences(of: ".app", with: "") }
}

@MainActor
enum DefaultApps {
    /// "csv, .TSV  plist" -> ["csv", "tsv", "plist"].
    static func extensions(from text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func type(for ext: String) -> UTType? { UTType(filenameExtension: ext) }

    struct Category: Identifiable {
        let name: String
        let symbol: String
        let extensions: [String]
        var id: String { name }
    }

    /// The file types listed by default, grouped the way people think of them.
    static let categories: [Category] = [
        Category(name: "Text & Documents", symbol: "doc.text.fill",
                 extensions: ["txt", "md", "rtf", "pdf", "epub", "doc", "docx", "pages", "log"]),
        Category(name: "Spreadsheets", symbol: "tablecells.fill",
                 extensions: ["csv", "tsv", "xls", "xlsx", "numbers"]),
        Category(name: "Presentations", symbol: "rectangle.on.rectangle.angled.fill",
                 extensions: ["ppt", "pptx", "key"]),
        Category(name: "Audio & Video", symbol: "play.rectangle.fill",
                 extensions: ["mp4", "mov", "mkv", "avi", "webm", "m4v", "mp3", "m4a", "wav", "flac", "aac", "ogg"]),
        Category(name: "Images", symbol: "photo.fill",
                 extensions: ["png", "jpg", "gif", "webp", "heic", "svg", "tiff", "bmp"]),
        Category(name: "Programming", symbol: "chevron.left.forwardslash.chevron.right",
                 extensions: ["swift", "py", "js", "ts", "jsx", "tsx", "html", "css", "sh", "rb", "go", "rs",
                              "java", "c", "cpp", "h", "php", "sql"]),
        Category(name: "Data & Config", symbol: "curlybraces",
                 extensions: ["json", "xml", "plist", "yaml", "toml", "ini", "conf"]),
        Category(name: "Archives", symbol: "doc.zipper", extensions: ["zip", "rar", "7z", "tar", "gz"])
    ]

    /// Every extension in a category, which the extra list leaves out.
    static let categorized: Set<String> = Set(categories.flatMap(\.extensions))

    /// The other extensions macOS treats as the same kind of file: `yml` for `yaml`.
    static func siblings(of ext: String) -> [String] {
        (type(for: ext)?.tags[.filenameExtension] ?? []).filter { $0.lowercased() != ext }.sorted()
    }

    /// Every app macOS says can open the type, by name.
    static func candidates(for ext: String) -> [URL] {
        guard let type = type(for: ext) else { return [] }
        var seen = Set<String>()
        return NSWorkspace.shared.urlsForApplications(toOpen: type)
            .filter { seen.insert($0.path).inserted }
            .sorted { name(of: $0).localizedCaseInsensitiveCompare(name(of: $1)) == .orderedAscending }
    }

    static func name(of app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    /// The app that opens the type today.
    static func current(for ext: String) -> URL? {
        type(for: ext).flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }

    /// Makes `app` the default for each extension. Returns the rules made, with the app each one replaced,
    /// and the extensions macOS has no file type for or refused.
    static func apply(app: URL, to extensions: [String], existing: [DefaultAppRule]) async -> (rules: [DefaultAppRule], failed: [String]) {
        var rules: [DefaultAppRule] = []
        var failed: [String] = []
        for ext in extensions {
            guard let type = type(for: ext) else { failed.append(ext); continue }
            let before = existing.first { $0.ext == ext }?.previousPath ?? current(for: ext)?.path
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
                rules.append(DefaultAppRule(ext: ext, appPath: app.path, previousPath: before == app.path ? nil : before))
            } catch {
                failed.append(ext)
            }
        }
        return (rules, failed)
    }

    /// Gives the type back to the app that had it.
    static func restore(_ rule: DefaultAppRule) async {
        guard let type = type(for: rule.ext), let previous = rule.previousPath,
              FileManager.default.fileExists(atPath: previous) else { return }
        try? await NSWorkspace.shared.setDefaultApplication(at: URL(fileURLWithPath: previous), toOpen: type)
    }

    /// Whether the system still agrees with the rule.
    static func isInEffect(_ rule: DefaultAppRule) -> Bool {
        current(for: rule.ext)?.standardizedFileURL == rule.appURL.standardizedFileURL
    }

    /// Puts back any rule an update has undone.
    static func reapply(_ rules: [DefaultAppRule]) async {
        for rule in rules where !isInEffect(rule) && FileManager.default.fileExists(atPath: rule.appPath) {
            guard let type = type(for: rule.ext) else { continue }
            try? await NSWorkspace.shared.setDefaultApplication(at: rule.appURL, toOpen: type)
        }
    }

    static func chooseApp() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose an App"
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }
}
