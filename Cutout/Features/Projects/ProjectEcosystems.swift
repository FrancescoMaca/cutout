//
//  ProjectEcosystems.swift
//  Cutout
//
//  Which folders of a project can go, and the command that brings each back. A folder is only
//  offered when a lockfile says exactly what to put back, and, in a git repository, when git
//  itself ignores it, so that nothing that belongs to the project's own files is ever removed.
//

import Foundation

nonisolated enum ProjectEcosystems {
    /// Folders that never count as the user's work when judging what was touched last.
    static let regenerable: Set<String> = [
        "node_modules", ".git", ".venv", "venv", "target", ".build", "Pods", "build", "dist",
        ".next", ".nuxt", ".gradle", "__pycache__", "DerivedData", ".turbo", ".cache", ".DS_Store"
    ]

    static func exists(_ path: String, in dir: URL) -> Bool {
        FileManager.default.fileExists(atPath: dir.appendingPathComponent(path).path)
    }

    static func plan(for project: Project) -> OffloadPlan {
        let dir = URL(fileURLWithPath: project.path)
        var plan = OffloadPlan()
        let isRepository = exists(".git", in: dir)

        func offer(_ target: OffloadTarget) {
            guard exists(target.folder, in: dir) else { return }
            let url = dir.appendingPathComponent(target.folder)
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                plan.skipped.append("\(target.folder) is a link"); return
            }
            if isRepository, !gitIgnores(target.folder, in: dir) {
                plan.skipped.append("\(target.folder) isn't ignored by git"); return
            }
            plan.targets.append(target)
        }

        if exists("package.json", in: dir), exists("node_modules", in: dir) {
            if exists("pnpm-lock.yaml", in: dir) {
                offer(.init(folder: "node_modules", command: "pnpm install --frozen-lockfile", tool: "pnpm"))
            } else if exists("yarn.lock", in: dir) {
                offer(.init(folder: "node_modules", command: "yarn install --frozen-lockfile", tool: "yarn"))
            } else if exists("bun.lock", in: dir) || exists("bun.lockb", in: dir) {
                offer(.init(folder: "node_modules", command: "bun install --frozen-lockfile", tool: "bun"))
            } else if exists("package-lock.json", in: dir) || exists("npm-shrinkwrap.json", in: dir) {
                offer(.init(folder: "node_modules", command: "npm ci", tool: "npm"))
            } else {
                plan.skipped.append("node_modules has no lockfile")
            }
        }

        for venv in [".venv", "venv"] where exists(venv, in: dir) {
            if exists("uv.lock", in: dir) {
                offer(.init(folder: venv, command: "uv sync --frozen", tool: "uv"))
            } else if exists("requirements.txt", in: dir) {
                offer(.init(folder: venv, command: "python3 -m venv \(venv) && \(venv)/bin/pip install -r requirements.txt", tool: "python3"))
            } else {
                plan.skipped.append("\(venv) has no requirements to rebuild it from")
            }
        }

        if exists("Cargo.toml", in: dir) { offer(.init(folder: "target", command: nil, tool: nil)) }
        if exists("Package.swift", in: dir) { offer(.init(folder: ".build", command: nil, tool: nil)) }
        if exists("Podfile.lock", in: dir) { offer(.init(folder: "Pods", command: "pod install", tool: "pod")) }
        if exists("build.gradle", in: dir) || exists("build.gradle.kts", in: dir) {
            offer(.init(folder: ".gradle", command: nil, tool: nil))
        }
        return plan
    }

    private static func gitIgnores(_ folder: String, in dir: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", dir.path, "check-ignore", "-q", "--", folder]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// The disk space a folder takes, in bytes.
    static func size(of url: URL) -> Int64 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-sk", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return 0 }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        return (Int64(text.split(separator: "\t").first ?? "") ?? 0) * 1024
    }

    /// When the user last changed something that is theirs. Folders that are only made by tools
    /// don't count, and neither do hidden files, except git's own record of what was done.
    static func lastTouched(_ project: Project) -> Date? {
        let dir = URL(fileURLWithPath: project.path)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        var newest: Date?
        func consider(_ date: Date?) { if let date, date > (newest ?? .distantPast) { newest = date } }

        for name in [".git/index", ".git/HEAD", ".git/logs/HEAD"] {
            consider((try? dir.appendingPathComponent(name).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate)
        }

        guard let walker = FileManager.default.enumerator(
            at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return newest }
        for case let url as URL in walker {
            if regenerable.contains(url.lastPathComponent) { walker.skipDescendants(); continue }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            consider(values.contentModificationDate)
        }
        return newest
    }
}
