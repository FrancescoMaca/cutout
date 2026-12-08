import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

nonisolated enum VaultError: LocalizedError, Equatable {
    case damaged
    case newerVersion
    /// A vault from before Touch ID and security keys replaced the master password.
    case legacyFormat
    case unlockFailed
    case cancelled
    case storage(String)
    /// A message that's already complete.
    case message(String)

    var errorDescription: String? {
        switch self {
        case .damaged:
            return "The vault file is damaged or isn't a Cutout vault."
        case .newerVersion:
            return "This vault was made by a newer version of Cutout."
        case .legacyFormat:
            return "This vault uses the old master password format, which Cutout no longer opens."
        case .unlockFailed:
            return "That couldn't open the vault. If you're sure it's the right way in, the vault file may have been changed or damaged."
        case .cancelled:
            return "Cancelled."
        case .storage(let detail):
            return "The vault couldn't be saved. \(detail)"
        case .message(let text):
            return text
        }
    }
}

/// The way in that uses this Mac: a secret kept in the Keychain, released by Touch ID or the
/// Mac's password. None of what's here is secret.
nonisolated struct VaultDeviceMethod: Codable, Equatable {
    var salt: Data
    /// The vault key, encrypted with a key made from the Keychain secret.
    var wrappedKey: Data
}

/// The way in that uses a FIDO2 security key. None of what's here is secret.
nonisolated struct VaultSecurityKey: Codable, Equatable {
    var type: String
    var rpID: String
    var credentialID: Data
    var salt: Data
    /// The vault key, encrypted with a key made from the secret only the security key can produce.
    var wrappedKey: Data

    static let fido2Type = "fido2-hmac-secret"
}

/// What a new security key way in is made of.
nonisolated struct VaultKeyEnrollment {
    var credentialID: Data
    var salt: Data
    var secret: Data
}

/// One way of opening the vault, with the secret it produced.
nonisolated enum VaultUnlock {
    case device(secret: Data)
    case securityKey(secret: Data)
}

/// The vault as it sits on disk. Either way in, or both, opens the same vault key.
nonisolated struct VaultEnvelope: Codable, Equatable {
    var format: String
    var version: Int
    var device: VaultDeviceMethod?
    var securityKey: VaultSecurityKey?
    /// Every item, encrypted as one block so names, addresses and the item count stay hidden.
    var payload: Data

    nonisolated private struct Probe: Decodable {
        let format: String
        let version: Int
    }

    static let formatName = "cutout-vault"
    static let currentVersion = 2

    static func parse(_ data: Data) throws -> VaultEnvelope {
        let decoder = JSONDecoder()
        guard let probe = try? decoder.decode(Probe.self, from: data), probe.format == formatName else {
            throw VaultError.damaged
        }
        guard probe.version >= currentVersion else { throw VaultError.legacyFormat }
        guard probe.version <= currentVersion else { throw VaultError.newerVersion }
        guard let envelope = try? decoder.decode(VaultEnvelope.self, from: data),
              envelope.version == currentVersion,
              envelope.device != nil || envelope.securityKey != nil else {
            throw VaultError.damaged
        }
        if let device = envelope.device {
            guard device.salt.count == 32 else { throw VaultError.damaged }
        }
        if let key = envelope.securityKey {
            guard key.type == VaultSecurityKey.fido2Type,
                  key.rpID == CTAPClient.relyingPartyID,
                  (1...1023).contains(key.credentialID.count),
                  key.salt.count == 32 else {
                throw VaultError.damaged
            }
        }
        return envelope
    }

    func serialized() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    /// Lays fields out unambiguously, so what's bound into an encrypted block can't be reread another way.
    fileprivate static func bound(_ fields: [Data]) -> Data {
        var output = Data()
        for field in fields {
            var length = UInt32(field.count).bigEndian
            withUnsafeBytes(of: &length) { output.append(contentsOf: $0) }
            output.append(field)
        }
        return output
    }

    private static func text(_ string: String) -> Data { Data(string.utf8) }

    /// The items are bound to the format alone, so adding or removing a way in leaves them valid.
    fileprivate func itemsAssociatedData() -> Data {
        Self.bound([Self.text(format), Self.text(String(version)), Self.text("items")])
    }

    fileprivate static func associatedData(format: String, version: Int, device: VaultDeviceMethod) -> Data {
        bound([text(format), text(String(version)), text("device"), device.salt])
    }

    fileprivate static func associatedData(format: String, version: Int, key: VaultSecurityKey) -> Data {
        bound([text(format), text(String(version)), text("security-key"), text(key.type), text(key.rpID),
               key.credentialID, key.salt])
    }
}

/// An opened vault: what's needed to save it again without asking for anything.
nonisolated struct OpenVault {
    var envelope: VaultEnvelope
    let key: SymmetricKey
    var items: [VaultItem]
}

nonisolated enum VaultCrypto {
    nonisolated private struct Contents: Codable {
        var items: [VaultItem]
    }

    private static let paddingBlock = 4096

    /// Each way in turns its own 32-byte secret into a key that wraps the vault key.
    private static func wrappingKey(secret: Data, salt: Data, kind: String) throws -> SymmetricKey {
        guard secret.count == 32, salt.count == 32 else { throw VaultError.damaged }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: salt,
                                      info: Data("cutout-vault/wrap/v2/\(kind)".utf8), outputByteCount: 32)
    }

    private static func wrap(_ vaultKey: SymmetricKey, secret: Data, salt: Data, kind: String,
                             associatedData: Data) throws -> Data {
        let wrapping = try wrappingKey(secret: secret, salt: salt, kind: kind)
        var raw = vaultKey.withUnsafeBytes { Data($0) }
        defer { raw.resetBytes(in: 0..<raw.count) }
        guard let combined = try AES.GCM.seal(raw, using: wrapping, authenticating: associatedData).combined else {
            throw VaultError.damaged
        }
        return combined
    }

    private static func deviceMethod(for vaultKey: SymmetricKey, secret: Data) throws -> VaultDeviceMethod {
        let salt = CTAPClient.randomBytes(32)
        var method = VaultDeviceMethod(salt: salt, wrappedKey: Data())
        let bound = VaultEnvelope.associatedData(format: VaultEnvelope.formatName,
                                                 version: VaultEnvelope.currentVersion, device: method)
        method.wrappedKey = try wrap(vaultKey, secret: secret, salt: salt, kind: "device", associatedData: bound)
        return method
    }

    private static func keyMethod(for vaultKey: SymmetricKey, enrollment: VaultKeyEnrollment) throws -> VaultSecurityKey {
        var method = VaultSecurityKey(type: VaultSecurityKey.fido2Type, rpID: CTAPClient.relyingPartyID,
                                      credentialID: enrollment.credentialID, salt: enrollment.salt,
                                      wrappedKey: Data())
        let bound = VaultEnvelope.associatedData(format: VaultEnvelope.formatName,
                                                 version: VaultEnvelope.currentVersion, key: method)
        method.wrappedKey = try wrap(vaultKey, secret: enrollment.secret, salt: enrollment.salt,
                                     kind: "security-key", associatedData: bound)
        return method
    }

    /// Makes a new vault with a fresh item key, openable by whichever ways in are given.
    static func create(items: [VaultItem], device deviceSecret: Data?,
                       securityKey enrollment: VaultKeyEnrollment?) throws -> OpenVault {
        guard deviceSecret != nil || enrollment != nil else {
            throw VaultError.message("A vault needs at least one way to open it.")
        }
        let vaultKey = SymmetricKey(size: .bits256)
        var envelope = VaultEnvelope(format: VaultEnvelope.formatName, version: VaultEnvelope.currentVersion,
                                     device: nil, securityKey: nil, payload: Data())
        if let deviceSecret { envelope.device = try deviceMethod(for: vaultKey, secret: deviceSecret) }
        if let enrollment { envelope.securityKey = try keyMethod(for: vaultKey, enrollment: enrollment) }
        envelope.payload = try seal(items, key: vaultKey, envelope: envelope)
        return OpenVault(envelope: envelope, key: vaultKey, items: items)
    }

    static func open(_ envelope: VaultEnvelope, using unlock: VaultUnlock) throws -> OpenVault {
        var rawKey: Data
        do {
            switch unlock {
            case .device(let secret):
                guard let method = envelope.device else { throw VaultError.unlockFailed }
                let wrapping = try wrappingKey(secret: secret, salt: method.salt, kind: "device")
                let box = try AES.GCM.SealedBox(combined: method.wrappedKey)
                rawKey = try AES.GCM.open(box, using: wrapping, authenticating:
                    VaultEnvelope.associatedData(format: envelope.format, version: envelope.version, device: method))
            case .securityKey(let secret):
                guard let method = envelope.securityKey else { throw VaultError.unlockFailed }
                let wrapping = try wrappingKey(secret: secret, salt: method.salt, kind: "security-key")
                let box = try AES.GCM.SealedBox(combined: method.wrappedKey)
                rawKey = try AES.GCM.open(box, using: wrapping, authenticating:
                    VaultEnvelope.associatedData(format: envelope.format, version: envelope.version, key: method))
            }
        } catch {
            throw VaultError.unlockFailed
        }
        defer { rawKey.resetBytes(in: 0..<rawKey.count) }
        guard rawKey.count == 32 else { throw VaultError.damaged }
        let vaultKey = SymmetricKey(data: rawKey)

        do {
            let box = try AES.GCM.SealedBox(combined: envelope.payload)
            var plaintext = try AES.GCM.open(box, using: vaultKey, authenticating: envelope.itemsAssociatedData())
            defer { plaintext.resetBytes(in: 0..<plaintext.count) }
            let contents = try JSONDecoder().decode(Contents.self, from: plaintext)
            return OpenVault(envelope: envelope, key: vaultKey, items: contents.items)
        } catch {
            throw VaultError.damaged
        }
    }

    /// Returns the vault with `items` encrypted into it.
    static func updating(_ vault: OpenVault, items: [VaultItem]) throws -> OpenVault {
        var updated = vault
        updated.items = items
        updated.envelope.payload = try seal(items, key: vault.key, envelope: vault.envelope)
        return updated
    }

    /// Adds, or replaces, the way in that uses this Mac.
    static func settingDevice(_ secret: Data, in vault: OpenVault) throws -> OpenVault {
        var updated = vault
        updated.envelope.device = try deviceMethod(for: vault.key, secret: secret)
        return updated
    }

    /// Adds, or replaces, the way in that uses a security key.
    static func settingSecurityKey(_ enrollment: VaultKeyEnrollment, in vault: OpenVault) throws -> OpenVault {
        var updated = vault
        updated.envelope.securityKey = try keyMethod(for: vault.key, enrollment: enrollment)
        return updated
    }

    /// Takes one way in away. The other has to stay, or nothing could open the vault again.
    static func removingDevice(from vault: OpenVault) throws -> OpenVault {
        guard vault.envelope.securityKey != nil else { throw VaultError.message("Keep at least one way to unlock.") }
        var updated = vault
        updated.envelope.device = nil
        return updated
    }

    static func removingSecurityKey(from vault: OpenVault) throws -> OpenVault {
        guard vault.envelope.device != nil else { throw VaultError.message("Keep at least one way to unlock.") }
        var updated = vault
        updated.envelope.securityKey = nil
        return updated
    }

    private static func seal(_ items: [VaultItem], key: SymmetricKey, envelope: VaultEnvelope) throws -> Data {
        var plaintext = try JSONEncoder().encode(Contents(items: items))
        defer { plaintext.resetBytes(in: 0..<plaintext.count) }
        // Trailing spaces are still valid JSON. They blur how much is stored.
        let target = (plaintext.count / paddingBlock + 1) * paddingBlock
        plaintext.append(Data(repeating: 0x20, count: target - plaintext.count))
        guard let combined = try AES.GCM.seal(plaintext, using: key,
                                              authenticating: envelope.itemsAssociatedData()).combined else {
            throw VaultError.damaged
        }
        return combined
    }
}
