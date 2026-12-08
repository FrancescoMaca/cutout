import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Sends one CTAP2 command to a security key and returns its reply.
/// The real one talks USB; the tests use a pretend key.
nonisolated protocol CTAPTransport: AnyObject {
    func send(_ request: [UInt8]) throws -> [UInt8]
}

nonisolated enum SecurityKeyError: LocalizedError, Equatable {
    case noKey
    case severalKeys
    case cannotOpen(String)
    case unsupported(String)
    case disconnected
    case timedOut
    case cancelled
    case pinRequired
    case pinNotSetUp
    case wrongPIN(retriesLeft: Int?)
    case pinBlocked
    case pinNeedsReplug
    case pinMustChange
    case notThisKey
    case badReply
    case status(UInt8)

    var errorDescription: String? {
        switch self {
        case .noKey:
            return "No security key found. Plug in your YubiKey and try again."
        case .severalKeys:
            return "More than one security key is plugged in. Leave only the one for this vault."
        case .cannotOpen(let detail):
            return "Cutout couldn't open the security key. \(detail)"
        case .unsupported(let detail):
            return "This security key can't be used. \(detail)"
        case .disconnected:
            return "The security key was disconnected."
        case .timedOut:
            return "The security key didn't answer in time. Try again, and touch it when it blinks."
        case .cancelled:
            return "Cancelled."
        case .pinRequired:
            return "Enter your YubiKey's FIDO2 PIN."
        case .pinNotSetUp:
            return "This key requires a FIDO2 PIN, but none is set. Set one in Yubico Authenticator, then try again."
        case .wrongPIN(let retries):
            guard let retries else { return "Wrong YubiKey PIN." }
            return "Wrong YubiKey PIN. \(retries) tries left before the key locks for good."
        case .pinBlocked:
            return "The YubiKey's FIDO2 PIN is blocked. Only a reset clears it, and a reset destroys this vault's key."
        case .pinNeedsReplug:
            return "Too many wrong PINs in a row. Unplug the YubiKey, plug it back in, then try again."
        case .pinMustChange:
            return "The YubiKey wants its PIN changed first. Do that in Yubico Authenticator."
        case .notThisKey:
            return "This isn't the security key the vault was made with, or the key has been reset."
        case .badReply:
            return "The security key sent a reply Cutout couldn't read."
        case .status(let code):
            return "The security key reported an error (0x\(String(code, radix: 16)))."
        }
    }
}

nonisolated struct SecurityKeyInfo: Equatable {
    let supportsHMACSecret: Bool
    /// The key has a FIDO2 PIN, so Cutout has to send it.
    let hasPIN: Bool
    /// The key can hand out PIN tokens limited to one kind of action (CTAP 2.1).
    let supportsScopedTokens: Bool
    let supportsPINProtocolOne: Bool
}

/// The few CTAP2 operations the vault needs. Nothing here can reset the key or change its settings.
nonisolated struct CTAPClient {
    /// `.invalid` is reserved, so no website can ever claim this ID.
    static let relyingPartyID = "cutout-vault.invalid"

    private static let makeCredentialCommand: UInt8 = 0x01
    private static let getAssertionCommand: UInt8 = 0x02
    private static let getInfoCommand: UInt8 = 0x04
    private static let clientPINCommand: UInt8 = 0x06

    private static let getRetries = 0x01
    private static let getKeyAgreement = 0x02
    private static let getPINToken = 0x05
    private static let getScopedPINToken = 0x09

    nonisolated enum Permission: Int {
        case makeCredential = 0x01
        case getAssertion = 0x02
    }

    let transport: CTAPTransport

    func info() throws -> SecurityKeyInfo {
        let reply = try call(Self.getInfoCommand, nil)
        let extensions = reply[2]?.arrayValue?.compactMap(\.textValue) ?? []
        let options = reply[4]
        let protocols = reply[6]?.arrayValue?.compactMap(\.intValue) ?? [1]
        return SecurityKeyInfo(supportsHMACSecret: extensions.contains("hmac-secret"),
                               hasPIN: options?["clientPin"]?.boolValue ?? false,
                               supportsScopedTokens: options?["pinUvAuthToken"]?.boolValue ?? false,
                               supportsPINProtocolOne: protocols.contains(PINProtocol.version))
    }

    func pinRetries() throws -> Int {
        let reply = try call(Self.clientPINCommand, Self.pinRetriesRequest())
        guard let retries = reply[3]?.intValue else { throw SecurityKeyError.badReply }
        return retries
    }

    /// Creates a new, non-discoverable credential with `hmac-secret` turned on and returns its ID.
    /// It uses none of the key's storage slots and leaves other credentials alone. Needs a touch.
    func makeCredential(pin: String?, info: SecurityKeyInfo) throws -> Data {
        try check(info)
        let clientDataHash = Self.randomBytes(32)
        let userID = Self.randomBytes(32)

        var pinAuth: Data?
        if info.hasPIN {
            let token = try pinToken(pin: pin, info: info, permission: .makeCredential)
            pinAuth = PINProtocol.authenticate(key: token, message: clientDataHash)
        }

        let reply = try call(Self.makeCredentialCommand,
                             Self.makeCredentialRequest(clientDataHash: clientDataHash,
                                                        userID: userID,
                                                        pinAuth: pinAuth))
        guard let authData = reply[2]?.dataValue else { throw SecurityKeyError.badReply }
        let parsed = try AuthenticatorData(authData)
        guard let credentialID = parsed.credentialID else { throw SecurityKeyError.badReply }
        guard parsed.extensions?["hmac-secret"]?.boolValue == true else {
            throw SecurityKeyError.unsupported("It didn't turn on hmac-secret.")
        }
        return credentialID
    }

    /// Asks the key for the 32-byte secret tied to this credential and salt. Needs a touch.
    /// The result differs with and without the PIN, so a vault always uses the mode it was made with.
    func hmacSecret(credentialID: Data, salt: Data, usePIN: Bool, pin: String?, info: SecurityKeyInfo) throws -> Data {
        try check(info)
        guard salt.count == 32 else { throw SecurityKeyError.badReply }
        let clientDataHash = Self.randomBytes(32)

        var pinAuth: Data?
        if usePIN {
            guard info.hasPIN else {
                throw SecurityKeyError.unsupported("The vault was made while the key had a PIN, and now it has none. The key may have been reset.")
            }
            let token = try pinToken(pin: pin, info: info, permission: .getAssertion)
            pinAuth = PINProtocol.authenticate(key: token, message: clientDataHash)
        }

        let channel = try keyAgreement()
        let saltEncrypted = try channel.encrypt(salt)
        let saltAuth = PINProtocol.authenticate(key: channel.sharedSecret, message: saltEncrypted)

        let reply = try call(Self.getAssertionCommand,
                             Self.getAssertionRequest(clientDataHash: clientDataHash,
                                                      credentialID: credentialID,
                                                      platformKey: channel.platformKey,
                                                      saltEncrypted: saltEncrypted,
                                                      saltAuth: saltAuth,
                                                      pinAuth: pinAuth))
        guard let authData = reply[2]?.dataValue else { throw SecurityKeyError.badReply }
        let parsed = try AuthenticatorData(authData)
        // Bit 0: touched. Bit 2: PIN checked.
        guard parsed.flags & 0x01 != 0, (parsed.flags & 0x04 != 0) == usePIN,
              let encrypted = parsed.extensions?["hmac-secret"]?.dataValue, encrypted.count == 32 else {
            throw SecurityKeyError.badReply
        }
        return try channel.decrypt(encrypted)
    }

    // MARK: Requests

    static func pinRetriesRequest() -> CBOR {
        .map([CBOR.Pair(.int(1), .int(PINProtocol.version)),
              CBOR.Pair(.int(2), .int(getRetries))])
    }

    static func makeCredentialRequest(clientDataHash: Data, userID: Data, pinAuth: Data?) -> CBOR {
        var pairs = [
            CBOR.Pair(.int(1), .bytes(clientDataHash)),
            CBOR.Pair(.int(2), .map([CBOR.Pair(.text("id"), .text(relyingPartyID)),
                                     CBOR.Pair(.text("name"), .text("Cutout Vault"))])),
            CBOR.Pair(.int(3), .map([CBOR.Pair(.text("id"), .bytes(userID)),
                                     CBOR.Pair(.text("name"), .text("vault")),
                                     CBOR.Pair(.text("displayName"), .text("Cutout Vault"))])),
            CBOR.Pair(.int(4), .array([.map([CBOR.Pair(.text("alg"), .int(-7)),
                                             CBOR.Pair(.text("type"), .text("public-key"))])])),
            CBOR.Pair(.int(6), .map([CBOR.Pair(.text("hmac-secret"), .bool(true))]))
        ]
        if let pinAuth {
            pairs.append(CBOR.Pair(.int(8), .bytes(pinAuth)))
            pairs.append(CBOR.Pair(.int(9), .int(PINProtocol.version)))
        }
        return .map(pairs)
    }

    static func getAssertionRequest(clientDataHash: Data, credentialID: Data, platformKey: CBOR,
                                    saltEncrypted: Data, saltAuth: Data, pinAuth: Data?) -> CBOR {
        var pairs = [
            CBOR.Pair(.int(1), .text(relyingPartyID)),
            CBOR.Pair(.int(2), .bytes(clientDataHash)),
            CBOR.Pair(.int(3), .array([.map([CBOR.Pair(.text("id"), .bytes(credentialID)),
                                             CBOR.Pair(.text("type"), .text("public-key"))])])),
            CBOR.Pair(.int(4), .map([CBOR.Pair(.text("hmac-secret"), .map([
                CBOR.Pair(.int(1), platformKey),
                CBOR.Pair(.int(2), .bytes(saltEncrypted)),
                CBOR.Pair(.int(3), .bytes(saltAuth)),
                CBOR.Pair(.int(4), .int(PINProtocol.version))
            ]))])),
            CBOR.Pair(.int(5), .map([CBOR.Pair(.text("up"), .bool(true))]))
        ]
        if let pinAuth {
            pairs.append(CBOR.Pair(.int(6), .bytes(pinAuth)))
            pairs.append(CBOR.Pair(.int(7), .int(PINProtocol.version)))
        }
        return .map(pairs)
    }

    static func pinTokenRequest(platformKey: CBOR, pinHashEncrypted: Data, permission: Permission?) -> CBOR {
        var pairs = [
            CBOR.Pair(.int(1), .int(PINProtocol.version)),
            CBOR.Pair(.int(2), .int(permission == nil ? getPINToken : getScopedPINToken)),
            CBOR.Pair(.int(3), platformKey),
            CBOR.Pair(.int(6), .bytes(pinHashEncrypted))
        ]
        if let permission {
            pairs.append(CBOR.Pair(.int(9), .int(permission.rawValue)))
            pairs.append(CBOR.Pair(.int(10), .text(relyingPartyID)))
        }
        return .map(pairs)
    }

    // MARK: Plumbing

    private func check(_ info: SecurityKeyInfo) throws {
        guard info.supportsHMACSecret else {
            throw SecurityKeyError.unsupported("It doesn't support the FIDO2 hmac-secret feature.")
        }
        guard info.supportsPINProtocolOne else {
            throw SecurityKeyError.unsupported("It doesn't support the PIN protocol Cutout uses.")
        }
    }

    private func keyAgreement() throws -> PINProtocol {
        let request = CBOR.map([CBOR.Pair(.int(1), .int(PINProtocol.version)),
                                CBOR.Pair(.int(2), .int(Self.getKeyAgreement))])
        let reply = try call(Self.clientPINCommand, request)
        guard let peerKey = reply[1] else { throw SecurityKeyError.badReply }
        return try PINProtocol(peerKey: peerKey)
    }

    private func pinToken(pin: String?, info: SecurityKeyInfo, permission: Permission) throws -> Data {
        guard let pin, !pin.isEmpty else { throw SecurityKeyError.pinRequired }
        let channel = try keyAgreement()
        let normalized = Data(pin.precomposedStringWithCanonicalMapping.utf8)
        let pinHash = Data(Data(SHA256.hash(data: normalized)).prefix(16))
        let pinHashEncrypted = try channel.encrypt(pinHash)
        let request = Self.pinTokenRequest(platformKey: channel.platformKey,
                                           pinHashEncrypted: pinHashEncrypted,
                                           permission: info.supportsScopedTokens ? permission : nil)
        do {
            let reply = try call(Self.clientPINCommand, request)
            guard let encrypted = reply[2]?.dataValue else { throw SecurityKeyError.badReply }
            return try channel.decrypt(encrypted)
        } catch SecurityKeyError.wrongPIN(_) {
            throw SecurityKeyError.wrongPIN(retriesLeft: try? pinRetries())
        }
    }

    private func call(_ command: UInt8, _ parameters: CBOR?) throws -> CBOR {
        var request: [UInt8] = [command]
        if let parameters { request.append(contentsOf: parameters.encoded()) }
        let reply = try transport.send(request)
        guard let status = reply.first else { throw SecurityKeyError.badReply }
        guard status == 0 else { throw Self.error(for: status) }
        guard reply.count > 1 else { return .map([]) }
        var offset = 1
        do {
            return try CBOR.decode(reply, offset: &offset)
        } catch {
            throw SecurityKeyError.badReply
        }
    }

    static func error(for status: UInt8) -> SecurityKeyError {
        switch status {
        case 0x27, 0x2F, 0x3A: return .timedOut
        case 0x2D: return .cancelled
        case 0x2E: return .notThisKey
        case 0x31: return .wrongPIN(retriesLeft: nil)
        case 0x32: return .pinBlocked
        case 0x34: return .pinNeedsReplug
        case 0x35, 0x36: return .pinNotSetUp
        case 0x37: return .pinMustChange
        default: return .status(status)
        }
    }

    static func randomBytes(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}

/// The signed block a security key returns with each credential and assertion.
nonisolated struct AuthenticatorData {
    let flags: UInt8
    let credentialID: Data?
    let extensions: CBOR?

    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        // 32 bytes of relying party hash, 1 of flags, 4 of signature counter.
        guard bytes.count >= 37,
              Data(bytes[0..<32]) == Data(SHA256.hash(data: Data(CTAPClient.relyingPartyID.utf8))) else {
            throw SecurityKeyError.badReply
        }
        flags = bytes[32]
        var offset = 37
        var credential: Data?
        var found: CBOR?
        do {
            if flags & 0x40 != 0 {
                // 16 bytes of model ID, then the credential ID with its length, then its public key.
                guard bytes.count >= offset + 18 else { throw SecurityKeyError.badReply }
                let length = Int(bytes[offset + 16]) << 8 | Int(bytes[offset + 17])
                offset += 18
                guard length > 0, length <= 1023, bytes.count >= offset + length else { throw SecurityKeyError.badReply }
                credential = Data(bytes[offset..<(offset + length)])
                offset += length
                _ = try CBOR.decode(bytes, offset: &offset)
            }
            if flags & 0x80 != 0 {
                found = try CBOR.decode(bytes, offset: &offset)
            }
        } catch {
            throw SecurityKeyError.badReply
        }
        credentialID = credential
        extensions = found
    }
}
