import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import CommonCrypto

/// PIN/UV auth protocol one from the CTAP2 specification. It encrypts what travels over USB:
/// the PIN, the PIN token, and the salt and secret used by `hmac-secret`.
nonisolated struct PINProtocol {
    static let version = 1

    /// Cutout's half of the key exchange, in the COSE form the security key expects.
    let platformKey: CBOR
    let sharedSecret: Data

    nonisolated enum Failure: Error {
        case badPeerKey
        case cipher
    }

    init(peerKey: CBOR) throws {
        try self.init(peerKey: peerKey, privateKey: P256.KeyAgreement.PrivateKey())
    }

    init(peerKey: CBOR, privateKey: P256.KeyAgreement.PrivateKey) throws {
        guard let x = peerKey[-2]?.dataValue, let y = peerKey[-3]?.dataValue,
              x.count == 32, y.count == 32 else { throw Failure.badPeerKey }
        let peer = try P256.KeyAgreement.PublicKey(rawRepresentation: x + y)
        let agreement = try privateKey.sharedSecretFromKeyAgreement(with: peer)
        let point = agreement.withUnsafeBytes { Data($0) }
        sharedSecret = Data(SHA256.hash(data: point))

        let publicKey = [UInt8](privateKey.publicKey.rawRepresentation)
        platformKey = .map([
            CBOR.Pair(.int(1), .int(2)),
            CBOR.Pair(.int(3), .int(-25)),
            CBOR.Pair(.int(-1), .int(1)),
            CBOR.Pair(.int(-2), .bytes(Data(publicKey[0..<32]))),
            CBOR.Pair(.int(-3), .bytes(Data(publicKey[32..<64])))
        ])
    }

    func encrypt(_ plaintext: Data) throws -> Data {
        try Self.aesCBC(key: sharedSecret, input: plaintext, encrypting: true)
    }

    func decrypt(_ ciphertext: Data) throws -> Data {
        try Self.aesCBC(key: sharedSecret, input: ciphertext, encrypting: false)
    }

    static func authenticate(key: Data, message: Data) -> Data {
        let code = HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key))
        return Data(Data(code).prefix(16))
    }

    /// AES-256-CBC with a zero IV and no padding, exactly as protocol one defines it.
    private static func aesCBC(key: Data, input: Data, encrypting: Bool) throws -> Data {
        guard key.count == kCCKeySizeAES256, !input.isEmpty,
              input.count % kCCBlockSizeAES128 == 0 else { throw Failure.cipher }
        let keyBytes = [UInt8](key)
        let inputBytes = [UInt8](input)
        let iv = [UInt8](repeating: 0, count: kCCBlockSizeAES128)
        var output = [UInt8](repeating: 0, count: inputBytes.count)
        let capacity = output.count
        var moved = 0
        let status = CCCrypt(CCOperation(encrypting ? kCCEncrypt : kCCDecrypt),
                             CCAlgorithm(kCCAlgorithmAES),
                             CCOptions(0),
                             keyBytes, keyBytes.count,
                             iv,
                             inputBytes, inputBytes.count,
                             &output, capacity,
                             &moved)
        guard status == CCCryptorStatus(kCCSuccess), moved == inputBytes.count else { throw Failure.cipher }
        return Data(output)
    }
}
