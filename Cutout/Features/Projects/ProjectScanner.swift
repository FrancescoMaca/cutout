//
//  ProjectScanner.swift
//  Cutout
//
//  Finds the development projects under a folder and says what each one is. A folder with a
//  manifest in it is a project. A folder without one that holds two or more projects is a group,
//  such as a bot, a server and a website that belong together.
//

import Foundation

nonisolated enum ProjectScanner {
    private static let maxDepth = 4
    private static let manifests = [
        "package.json", "Package.swift", "Cargo.toml", "go.mod", "pyproject.toml", "requirements.txt",
        "pubspec.yaml", "Gemfile", "pom.xml", "build.gradle", "build.gradle.kts", "Podfile", "composer.json", "deno.json"
    ]

    static func scan(_ roots: [URL]) -> [Project] {
        var found: [Project] = []
        for root in roots {
            // The roots themselves are only places to look in.
            for child in subfolders(of: root) {
                found += examine(child, depth: 1).projects
            }
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.path).inserted }
    }

    /// Looks at one folder the user picked by hand. It is a project, or a group of them.
    static func project(at url: URL) -> [Project] {
        let node = examine(url, depth: 0)
        if !node.projects.isEmpty { return node.projects }
        return [Project(path: url.path, role: "Project", groupPath: nil)]
    }

    /// A folder the user says is a group: whatever is inside it is a part of it. A part with no
    /// manifest of its own is still taken, as a plain project.
    static func group(at url: URL) -> [Project] {
        var parts: [Project] = []
        for child in subfolders(of: url) {
            let found = examine(child, depth: 1).projects
            parts += found.isEmpty ? [Project(path: child.path, role: "Project", groupPath: nil)] : found
        }
        return parts.map {
            var part = $0
            if part.groupPath == nil { part.groupPath = url.path }
            return part
        }
    }

    private struct Node {
        var projects: [Project] = []
    }

    private static func examine(_ dir: URL, depth: Int) -> Node {
        if hasManifest(dir) {
            return Node(projects: [Project(path: dir.path, role: role(of: dir), groupPath: nil)])
        }
        guard depth < maxDepth else { return Node() }

        var parts: [Project] = []
        for child in subfolders(of: dir) {
            parts += examine(child, depth: depth + 1).projects
        }
        switch parts.count {
        case 0, 1:
            return Node(projects: parts)
        case 7...:
            // A folder of many is a place where projects are kept, not one project in several parts.
            return Node(projects: parts)
        default:
            let direct = parts.filter { $0.groupPath == nil }
            // A deeper group keeps its own name.
            return Node(projects: parts.map {
                var part = $0
                if direct.contains(where: { $0.path == part.path }) { part.groupPath = dir.path }
                return part
            })
        }
    }

    private static func subfolders(of dir: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
        )) ?? []
        return contents.filter {
            let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
                && !ProjectEcosystems.regenerable.contains($0.lastPathComponent)
                && $0.pathExtension != "app" && $0.pathExtension != "xcodeproj"
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func hasManifest(_ dir: URL) -> Bool {
        if manifests.contains(where: { ProjectEcosystems.exists($0, in: dir) }) { return true }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
    }

    // MARK: - What a project is

    private static func role(of dir: URL) -> String {
        if ProjectEcosystems.exists("pubspec.yaml", in: dir) {
            return ProjectEcosystems.exists("android", in: dir) || ProjectEcosystems.exists("ios", in: dir) ? "Flutter app" : "Dart package"
        }
        let manifest = json(dir.appendingPathComponent("manifest.json"))
        if manifest?["manifest_version"] != nil { return "Browser extension" }

        if let package = json(dir.appendingPathComponent("package.json")) {
            let dependencies = Set(((package["dependencies"] as? [String: Any]) ?? [:]).keys)
                .union(((package["devDependencies"] as? [String: Any]) ?? [:]).keys)
            func uses(_ names: [String]) -> Bool { names.contains { dependencies.contains($0) } }

            if uses(["discord.js", "eris", "discordx", "@discordjs/voice"]) { return "Discord bot" }
            if uses(["electron"]) { return "Desktop app" }
            if uses(["react-native", "expo"]) { return "Mobile app" }
            if uses(["next", "nuxt", "astro", "gatsby", "@remix-run/react", "@sveltejs/kit"]) { return "Website" }
            if uses(["express", "fastify", "koa", "@nestjs/core", "hono", "@hapi/hapi", "ws", "socket.io"]) { return "Server" }
            if uses(["vite", "react", "vue", "svelte", "@angular/core", "solid-js", "webpack"]) { return "Website" }
            if package["bin"] != nil { return "Command-line tool" }
            return "Node project"
        }

        if ProjectEcosystems.exists("Package.swift", in: dir) { return "Swift package" }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        if names.contains(where: { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }) { return "Xcode app" }
        if ProjectEcosystems.exists("Cargo.toml", in: dir) { return "Rust project" }
        if ProjectEcosystems.exists("go.mod", in: dir) { return "Go project" }
        if ProjectEcosystems.exists("pom.xml", in: dir) || ProjectEcosystems.exists("build.gradle", in: dir)
            || ProjectEcosystems.exists("build.gradle.kts", in: dir) { return "Java or Android project" }
        if ProjectEcosystems.exists("Gemfile", in: dir) { return "Ruby project" }
        if ProjectEcosystems.exists("composer.json", in: dir) { return "PHP project" }

        let python = ["requirements.txt", "pyproject.toml"].compactMap { try? String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8).lowercased() }.joined()
        if python.contains("discord") { return "Discord bot" }
        if ["fastapi", "flask", "django", "uvicorn", "aiohttp"].contains(where: python.contains) { return "Server" }
        return "Python project"
    }

    private static func json(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
