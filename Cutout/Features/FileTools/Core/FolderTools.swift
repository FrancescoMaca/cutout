//
//  FolderTools.swift
//  Cutout
//
//  What is in a folder: where the space goes, what is there twice, a tree of it, and packing it up.
//

import Foundation
import AppKit
import CryptoKit

nonisolated struct DiskUsage: Sendable {
    struct Entry: Sendable, Equatable {
        let url: URL
        let size: Int64
        let isFolder: Bool
    }
    var total: Int64 = 0
    var fileCount = 0
    var folderCount = 0
    /// The folder's own contents, biggest first.
    var entries: [Entry] = []
    /// The biggest single files anywhere inside, biggest first.
    var largestFiles: [Entry] = []
    /// Space by kind of file, biggest first.
    var byKind: [(kind: String, size: Int64)] = []

    var text: String {
        var lines = ["\(ByteText.string(total)) in \(fileCount) files and \(folderCount) folders", ""]
        lines.append("Biggest items here")
        for entry in entries.prefix(15) {
            let share = total > 0 ? Int((Double(entry.size) / Double(total) * 100).rounded()) : 0
            lines.append("  \(ByteText.string(entry.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(share)%  \(entry.url.lastPathComponent)\(entry.isFolder ? "/" : "")")
        }
        lines.append("")
        lines.append("Biggest files")
        for entry in largestFiles.prefix(10) {
            lines.append("  \(ByteText.string(entry.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(entry.url.lastPathComponent)")
        }
        lines.append("")
        lines.append("By kind")
        for item in byKind {
            lines.append("  \(ByteText.string(item.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(item.kind)")
        }
        return lines.joined(separator: "\n")
    }
}

nonisolated struct DuplicateGroup: Sendable, Equatable {
    /// Each copy's size.
    let size: Int64
    /// Oldest first, which is the one to keep.
    let files: [URL]
    var wasted: Int64 { size * Int64(files.count - 1) }
}

nonisolated struct DuplicateReport: Sendable {
    var groups: [DuplicateGroup]
    var scannedFiles: Int
    var wasted: Int64 { groups.reduce(0) { $0 + $1.wasted } }

    var text: String {
        guard !groups.isEmpty else { return "No duplicates among \(scannedFiles) files." }
        var lines = ["\(groups.count) sets of identical files, \(ByteText.string(wasted)) could be freed", ""]
        for (index, group) in groups.enumerated() {
            lines.append("Set \(index + 1): \(group.files.count) copies of \(ByteText.string(group.size))")
            for file in group.files { lines.append("  \(file.path)") }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}

nonisolated enum FolderTools {
    // MARK: - Disk usage

    private static let kindExtensions: [(String, Set<String>)] = [
        ("Images", ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp", "raw", "cr2", "nef", "arw", "dng", "svg", "psd", "ico", "avif"]),
        ("Video", ["mp4", "mov", "m4v", "mkv", "avi", "webm", "wmv", "flv", "mpg", "mpeg", "3gp", "mts"]),
        ("Audio", ["mp3", "m4a", "wav", "aiff", "aif", "flac", "ogg", "aac", "caf", "opus", "wma"]),
        ("Documents", ["pdf", "doc", "docx", "txt", "rtf", "pages", "key", "numbers", "xls", "xlsx", "ppt", "pptx", "md", "odt", "csv", "epub"]),
        ("Archives & disk images", ["zip", "dmg", "iso", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "pkg", "xip"]),
        ("Code", ["swift", "m", "h", "c", "cpp", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "java", "kt", "html", "css", "json", "xml", "yml", "yaml", "sh", "php"])
    ]

    private static func kind(forExtension ext: String) -> String {
        let ext = ext.lowercased()
        return kindExtensions.first { $0.1.contains(ext) }?.0 ?? "Other"
    }

    private static let sizeKeys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey
    ]

    private static func allocatedSize(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
    }

    static func diskUsage(of folder: URL, control: JobControl, report: @escaping ProgressReport) throws -> DiskUsage {
        let manager = FileManager.default
        let children = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: sizeKeys, options: [])
        var usage = DiskUsage()
        var kinds: [String: Int64] = [:]
        var largest: [DiskUsage.Entry] = []
        let keep = 10

        func note(file url: URL, size: Int64) {
            usage.fileCount += 1
            usage.total += size
            kinds[kind(forExtension: url.pathExtension), default: 0] += size
            if largest.count < keep || size > (largest.last?.size ?? 0) {
                largest.append(.init(url: url, size: size, isFolder: false))
                largest.sort { $0.size > $1.size }
                if largest.count > keep { largest.removeLast() }
            }
        }

        report(0)
        for (index, child) in children.enumerated() {
            try control.check()
            let values = try? child.resourceValues(forKeys: Set(sizeKeys))
            if values?.isSymbolicLink == true { continue }

            if values?.isDirectory == true {
                usage.folderCount += 1
                var folderSize: Int64 = 0
                if let walker = manager.enumerator(at: child, includingPropertiesForKeys: sizeKeys, options: [],
                                                   errorHandler: { _, _ in true }) {
                    var counter = 0
                    for case let url as URL in walker {
                        counter += 1
                        if counter % 500 == 0 { try control.check() }
                        guard let inner = try? url.resourceValues(forKeys: Set(sizeKeys)) else { continue }
                        if inner.isSymbolicLink == true { walker.skipDescendants(); continue }
                        if inner.isDirectory == true { usage.folderCount += 1; continue }
                        let size = allocatedSize(inner)
                        folderSize += size
                        note(file: url, size: size)
                    }
                }
                usage.entries.append(.init(url: child, size: folderSize, isFolder: true))
            } else {
                let size = values.map(allocatedSize) ?? 0
                note(file: child, size: size)
                usage.entries.append(.init(url: child, size: size, isFolder: false))
            }
            report(Double(index + 1) / Double(max(children.count, 1)))
        }
        usage.entries.sort { $0.size > $1.size }
        usage.largestFiles = largest
        usage.byKind = kinds.map { (kind: $0.key, size: $0.value) }.sorted { $0.size > $1.size }
        return usage
    }

    // MARK: - Duplicates

    static func findDuplicates(in folder: URL, control: JobControl, report: @escaping ProgressReport) throws -> DuplicateReport {
        let manager = FileManager.default
        report(nil)

        var bySize: [Int64: [URL]] = [:]
        var scanned = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        if let walker = manager.enumerator(at: folder, includingPropertiesForKeys: keys, options: [],
                                           errorHandler: { _, _ in true }) {
            for case let url as URL in walker {
                scanned += 1
                if scanned % 500 == 0 { try control.check() }
                guard url.lastPathComponent != ".DS_Store",
                      let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true, values.isSymbolicLink != true,
                      let size = values.fileSize, size > 0 else { continue }
                bySize[Int64(size), default: []].append(url)
            }
        }

        // Files of different sizes can't be the same, so only equal sizes are looked at further.
        let sameSize = bySize.filter { $0.value.count > 1 }
        var bytesToRead: Int64 = 0
        for (size, urls) in sameSize { bytesToRead += size * Int64(urls.count) }
        var bytesRead: Int64 = 0

        var groups: [DuplicateGroup] = []
        for (size, urls) in sameSize.sorted(by: { $0.key > $1.key }) {
            // A cheap look at the ends first, since most files of one size still differ.
            var byEnds: [String: [URL]] = [:]
            for url in urls {
                try control.check()
                if let key = try? endsDigest(url, size: size) { byEnds[key, default: []].append(url) }
            }
            for candidates in byEnds.values where candidates.count > 1 {
                var byDigest: [String: [URL]] = [:]
                for url in candidates {
                    try control.check()
                    if let digest = try fullDigest(url, control: control, onBytes: { chunk in
                        bytesRead += chunk
                        report(min(Double(bytesRead) / Double(max(bytesToRead, 1)), 1))
                    }) {
                        byDigest[digest, default: []].append(url)
                    }
                }
                for same in byDigest.values where same.count > 1 {
                    let ordered = same.sorted { oldest($0) < oldest($1) }
                    groups.append(DuplicateGroup(size: size, files: ordered))
                }
            }
        }
        groups.sort { $0.wasted > $1.wasted }
        report(1)
        return DuplicateReport(groups: groups, scannedFiles: scanned)
    }

    private static func oldest(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantFuture
    }

    private static func endsDigest(_ url: URL, size: Int64) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        if let head = try handle.read(upToCount: 4096) { hasher.update(data: head) }
        if size > 8192 {
            try handle.seek(toOffset: UInt64(size - 4096))
            if let tail = try handle.read(upToCount: 4096) { hasher.update(data: tail) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func fullDigest(_ url: URL, control: JobControl, onBytes: (Int64) -> Void) throws -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try control.check()
            guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
            onBytes(Int64(chunk.count))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Puts every copy but the one to keep in the Trash, where they can still be got back.
    @discardableResult
    static func trashExtras(of group: DuplicateGroup, keeping kept: URL? = nil,
                            using remove: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> Int {
        // The same file can be reached through /var and /private/var, so paths are compared resolved.
        let keep = (kept ?? group.files.first)?.resolvingSymlinksInPath().path
        var moved = 0
        for file in group.files where file.resolvingSymlinksInPath().path != keep {
            try remove(file)
            moved += 1
        }
        return moved
    }

    // MARK: - Tree

    static let ignoredByDefault: Set<String> = [
        ".git", "node_modules", ".build", "DerivedData", "Pods", "venv", ".venv", "__pycache__", ".svn", ".idea"
    ]

    /// Like the `tree` command. Hidden files and big generated folders (named but not entered)
    /// are left out unless asked for.
    static func directoryTree(of folder: URL, maxDepth: Int = 8, includesHidden: Bool = false,
                              control: JobControl) throws -> String {
        let manager = FileManager.default
        var lines = [folder.lastPathComponent + "/"]
        var folders = 0, files = 0

        func walk(_ url: URL, prefix: String, depth: Int) throws {
            try control.check()
            var children = (try? manager.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey], options: [])) ?? []
            if !includesHidden { children.removeAll { $0.lastPathComponent.hasPrefix(".") } }

            func isFolder(_ url: URL) -> Bool {
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return values?.isDirectory == true && values?.isSymbolicLink != true
            }
            children.sort { a, b in
                let (fa, fb) = (isFolder(a), isFolder(b))
                if fa != fb { return fa }
                return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
            }

            for (index, child) in children.enumerated() {
                let isLast = index == children.count - 1
                let branch = isLast ? "└── " : "├── "
                let name = child.lastPathComponent
                if isFolder(child) {
                    folders += 1
                    let skipped = ignoredByDefault.contains(name) && !includesHidden
                    let tooDeep = depth >= maxDepth
                    lines.append(prefix + branch + name + "/" + (skipped ? "  (not entered)" : tooDeep ? "  …" : ""))
                    if !skipped, !tooDeep {
                        try walk(child, prefix: prefix + (isLast ? "    " : "│   "), depth: depth + 1)
                    }
                } else {
                    files += 1
                    lines.append(prefix + branch + name)
                }
            }
        }
        try walk(folder, prefix: "", depth: 1)
        lines.append("")
        lines.append("\(folders) folder\(folders == 1 ? "" : "s"), \(files) file\(files == 1 ? "" : "s")")
        return lines.joined(separator: "\n")
    }

    static func saveTree(_ tree: String, for folder: URL) throws -> URL {
        let output = OutputName.unique(in: folder.deletingLastPathComponent(),
                                       name: "\(folder.lastPathComponent) (tree)", ext: "txt")
        do { try tree.write(to: output, atomically: true, encoding: .utf8) }
        catch { throw FileToolError("Couldn't save the tree: \(error.localizedDescription)") }
        return output
    }

    // MARK: - Packing up

    private static func countItems(in folder: URL) -> Int {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return 1 }
        return walker.reduce(1) { count, _ in count + 1 }
    }

    /// Runs a tool, handing each line it prints to `onLine`.
    private static func run(_ path: String, _ arguments: [String], input: Data? = nil, control: JobControl,
                            merging: Bool, onLine: @escaping @Sendable (String) -> Void) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments

        let output = Pipe()
        process.standardOutput = output
        process.standardError = merging ? output : FileHandle.nullDevice
        let stdin = Pipe()
        if input != nil { process.standardInput = stdin }

        let buffer = LineBuffer(onLine)
        output.fileHandleForReading.readabilityHandler = { handle in buffer.append(handle.availableData) }

        control.onCancel { if process.isRunning { process.terminate() } }
        try process.run()
        if let input {
            stdin.fileHandleForWriting.write(input)
            try? stdin.fileHandleForWriting.close()
        }
        process.waitUntilExit()
        output.fileHandleForReading.readabilityHandler = nil
        buffer.append(output.fileHandleForReading.readDataToEndOfFile())
        buffer.flush()
        return process.terminationStatus
    }

    private final class LineBuffer: @unchecked Sendable {
        private var pending = ""
        private let lock = NSLock()
        private let onLine: @Sendable (String) -> Void
        init(_ onLine: @escaping @Sendable (String) -> Void) { self.onLine = onLine }

        func append(_ data: Data) {
            guard !data.isEmpty else { return }
            lock.lock()
            pending += String(decoding: data, as: UTF8.self)
            var lines: [String] = []
            while let end = pending.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
                lines.append(String(pending[..<end]))
                pending = String(pending[pending.index(after: end)...])
            }
            lock.unlock()
            lines.filter { !$0.isEmpty }.forEach(onLine)
        }

        func flush() {
            lock.lock()
            let rest = pending
            pending = ""
            lock.unlock()
            if !rest.isEmpty { onLine(rest) }
        }
    }

    /// A zip that opens anywhere, made by the system's own `ditto`.
    static func compress(_ folder: URL, control: JobControl, report: @escaping ProgressReport) throws -> URL {
        let output = OutputName.unique(in: folder.deletingLastPathComponent(), name: folder.lastPathComponent, ext: "zip")
        let total = max(countItems(in: folder), 1)
        let seen = CountBox()
        report(0)
        let status = try run("/usr/bin/ditto", ["-V", "-c", "-k", "--sequesterRsrc", "--keepParent", folder.path, output.path],
                             control: control, merging: true) { _ in
            report(min(Double(seen.next()) / Double(total), 0.99))
        }
        if control.isCancelled {
            try? FileManager.default.removeItem(at: output)
            throw FileToolError.cancelled
        }
        guard status == 0 else {
            try? FileManager.default.removeItem(at: output)
            throw FileToolError("Compressing failed.")
        }
        report(1)
        return output
    }

    private final class CountBox: @unchecked Sendable {
        private var count = 0
        private let lock = NSLock()
        func next() -> Int { lock.lock(); defer { lock.unlock() }; count += 1; return count }
    }

    /// An encrypted disk image holding a copy of the folder. Double-clicking it in Finder asks for
    /// the password, and it needs nothing from Cutout to open.
    static func encrypt(_ folder: URL, password: String, control: JobControl, report: @escaping ProgressReport) throws -> URL {
        guard !password.isEmpty else { throw FileToolError("Choose a password first.") }
        let output = OutputName.unique(in: folder.deletingLastPathComponent(),
                                       name: "\(folder.lastPathComponent) (encrypted)", ext: "dmg")
        report(0)
        let status = try run("/usr/bin/hdiutil",
                             ["create", "-srcfolder", folder.path, "-volname", folder.lastPathComponent,
                              "-format", "UDZO", "-encryption", "AES-256", "-stdinpass", "-puppetstrings", "-ov", output.path],
                             input: Data(password.utf8), control: control, merging: true) { line in
            if line.hasPrefix("PERCENT:"), let percent = Double(line.dropFirst(8).trimmingCharacters(in: .whitespaces)), percent >= 0 {
                report(min(percent / 100, 0.99))
            }
        }
        if control.isCancelled {
            try? FileManager.default.removeItem(at: output)
            throw FileToolError.cancelled
        }
        guard status == 0 else {
            try? FileManager.default.removeItem(at: output)
            throw FileToolError("Encrypting failed.")
        }
        report(1)
        return output
    }

    // MARK: - Opening elsewhere

    private static let codeBundleIDs = ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium"]

    /// Where Visual Studio Code is, when it is installed.
    static func visualStudioCodeURL() -> URL? {
        codeBundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }

    static var terminalURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
    }

    @MainActor
    static func open(_ folder: URL, with app: URL) {
        NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
