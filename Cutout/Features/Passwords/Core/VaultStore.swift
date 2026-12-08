import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// A backup that has been read and recognised, but not yet restored.
nonisolated struct VaultBackup: Equatable {
    let data: Data
    let envelope: VaultEnvelope
}

/// Reads and writes the encrypted vault file. It never sees anything unencrypted.
nonisolated struct VaultStore {
    let directory: URL

    static var standard: VaultStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return VaultStore(directory: support.appendingPathComponent("Cutout/Vault", isDirectory: true))
    }

    private static let sizeLimit = 64 * 1024 * 1024

    var fileURL: URL { directory.appendingPathComponent("vault.cutoutvault") }
    var previousURL: URL { directory.appendingPathComponent("vault.previous.cutoutvault") }

    var exists: Bool { FileManager.default.fileExists(atPath: fileURL.path) }
    var hasPrevious: Bool { FileManager.default.fileExists(atPath: previousURL.path) }

    func load() throws -> VaultEnvelope {
        try VaultEnvelope.parse(read(fileURL))
    }

    /// Saves the vault. Normally the copy being replaced is kept as the previous version.
    /// After a way in is removed pass `replacingPrevious`, so no copy still opens with it.
    func save(_ envelope: VaultEnvelope, replacingPrevious: Bool = false) throws {
        try prepareDirectory()
        let data = try envelope.serialized()
        if !replacingPrevious, let current = try? read(fileURL), (try? VaultEnvelope.parse(current)) != nil {
            try write(current, to: previousURL)
        }
        try write(data, to: fileURL)
        if replacingPrevious {
            try write(data, to: previousURL)
            try removeSetAsideCopies()
        }
    }

    /// Puts the previous copy back. The file it replaces is set aside, not deleted.
    func restorePrevious() throws {
        let data = try read(previousURL)
        _ = try VaultEnvelope.parse(data)
        try setAsideCurrent()
        try write(data, to: fileURL)
    }

    /// Writes the encrypted vault wherever the user chose. It opens only with this Mac's Touch ID secret or the security key.
    func export(to destination: URL) throws {
        let data = try read(fileURL)
        _ = try VaultEnvelope.parse(data)
        try write(data, to: destination)
    }

    /// Reads a backup and checks that it's a vault. Nothing is written.
    func readBackup(from source: URL) throws -> VaultBackup {
        let data = try read(source)
        return VaultBackup(data: data, envelope: try VaultEnvelope.parse(data))
    }

    /// Puts a backup in place, byte for byte. Only used when there is no vault.
    func install(_ backup: VaultBackup) throws {
        guard !exists else { throw VaultError.message("A vault already exists.") }
        try prepareDirectory()
        try write(backup.data, to: fileURL)
    }

    /// Brings in an exported backup. Only used when there is no vault.
    func importBackup(from source: URL) throws {
        guard !exists else { throw VaultError.message("A vault already exists.") }
        try install(readBackup(from: source))
    }

    /// Reads the saved vault back and checks that it's exactly what was meant to be saved.
    func loadConfirming(_ envelope: VaultEnvelope) throws -> VaultEnvelope {
        let saved = try load()
        guard saved == envelope else { throw VaultError.storage("The saved file doesn't match what was written.") }
        return saved
    }

    /// Removes a vault that was written moments ago and didn't pass its checks, so setup
    /// never leaves a half-made vault behind. Never call this for a vault that was already there.
    func discardUnverifiedVault() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func removeSetAsideCopies() throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path)
        where name.hasPrefix("vault.replaced-") {
            try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private func setAsideCurrent() throws {
        guard exists else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = directory.appendingPathComponent("vault.replaced-\(stamp).cutoutvault")
        try FileManager.default.moveItem(at: fileURL, to: aside)
    }

    private func read(_ url: URL) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size <= Self.sizeLimit else { throw VaultError.damaged }
        return try Data(contentsOf: url)
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    /// Writes to a new file only the owner can read, flushes it to disk, then swaps it into place,
    /// so a crash leaves either the old vault or the new one.
    private func write(_ data: Data, to destination: URL) throws {
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).tmp")
        let descriptor = temporary.path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600)) }
        guard descriptor >= 0 else { throw posixError() }
        var finished = false
        defer {
            if !finished { unlink(temporary.path) }
        }

        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        #if canImport(Darwin)
        // fsync alone can leave data in the drive's cache on a Mac.
        if fcntl(descriptor, F_FULLFSYNC) != 0 { try handle.synchronize() }
        #else
        try handle.synchronize()
        #endif
        try handle.close()

        guard rename(temporary.path, destination.path) == 0 else { throw posixError() }
        finished = true
    }

    private func posixError() -> VaultError {
        VaultError.storage(String(cString: strerror(errno)))
    }
}
