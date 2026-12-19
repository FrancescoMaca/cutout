//
//  FileKind.swift
//  Cutout
//
//  What a dropped file is, which decides the tools it is offered.
//

import Foundation
import UniformTypeIdentifiers

nonisolated enum FileKind: Equatable, Sendable {
    case image
    case video
    case audio
    case document
    case folder
    case other

    static func of(_ url: URL) -> FileKind {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey])
        if values?.isDirectory == true, values?.isPackage != true { return .folder }

        let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension)
        guard let type else { return .other }

        if type.conforms(to: .image) { return .image }
        // Video before audio: some containers (mp4, mov) are both audiovisual.
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .rtf)
            || type.conforms(to: .rtfd) || type.conforms(to: .flatRTFD) || type.conforms(to: .html)
            || DocumentTools.officeTypes.contains(where: { type.conforms(to: $0) }) {
            return .document
        }
        return .other
    }
}

nonisolated struct FileToolError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }

    static let cancelled = FileToolError("Cancelled")
}

/// Progress as a share of the whole, or nil when the length of the work isn't known.
typealias ProgressReport = @Sendable (Double?) -> Void

/// Lets a running job be stopped from outside.
nonisolated final class JobControl: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var handlers: [() -> Void] = []

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    func cancel() {
        lock.lock()
        stopped = true
        let pending = handlers
        handlers = []
        lock.unlock()
        pending.forEach { $0() }
    }

    /// Runs `handler` when the job is cancelled, or at once if it already was.
    func onCancel(_ handler: @escaping () -> Void) {
        lock.lock()
        if stopped {
            lock.unlock()
            handler()
        } else {
            handlers.append(handler)
            lock.unlock()
        }
    }

    func check() throws {
        if isCancelled { throw FileToolError.cancelled }
    }
}

nonisolated enum OutputName {
    /// A name that isn't taken next to the source, "photo.png", then "photo 2.png", "photo 3.png".
    static func unique(in folder: URL, name: String, ext: String) -> URL {
        let manager = FileManager.default
        func candidate(_ suffix: String) -> URL {
            let file = name + suffix
            return ext.isEmpty ? folder.appendingPathComponent(file)
                               : folder.appendingPathComponent(file).appendingPathExtension(ext)
        }
        var url = candidate("")
        var number = 2
        while manager.fileExists(atPath: url.path) {
            url = candidate(" \(number)")
            number += 1
        }
        return url
    }

    /// Next to the source file, named after it with an addition: "photo (no background).png".
    static func beside(_ source: URL, adding addition: String? = nil, ext: String) -> URL {
        let base = source.deletingPathExtension().lastPathComponent
        let name = addition.map { "\(base) (\($0))" } ?? base
        return unique(in: source.deletingLastPathComponent(), name: name, ext: ext)
    }
}

nonisolated enum ByteText {
    static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
