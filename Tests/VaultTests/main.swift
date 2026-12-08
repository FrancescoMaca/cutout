// Checks for the password vault. build.sh runs these before every build and stops if one fails.
// Protocol vectors come from Yubico's python-fido2; scrypt vectors from RFC 7914 and OpenSSL.

import Foundation
import CryptoKit

var failures = 0
var checks = 0

func expect(_ condition: Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !condition {
        failures += 1
        print("  FAILED (line \(line)): \(what)")
    }
}

func expectError<E: Error & Equatable>(_ expected: E, _ what: String, line: Int = #line, _ body: () throws -> Void) {
    do {
        try body()
        expect(false, "\(what): no error", line: line)
    } catch {
        expect(error as? E == expected, "\(what): got \(error)", line: line)
    }
}

func hex(_ string: String) -> Data {
    var data = Data()
    var index = string.startIndex
    while index < string.endIndex {
        let next = string.index(index, offsetBy: 2)
        data.append(UInt8(string[index..<next], radix: 16)!)
        index = next
    }
    return data
}

func repeated(_ byte: UInt8, _ count: Int) -> Data {
    Data(repeating: byte, count: count)
}

// MARK: - scrypt

func testScrypt() throws {
    func check(_ password: String, _ salt: Data, _ logN: Int, _ r: Int, _ p: Int, _ expected: String) throws {
        let want = hex(expected)
        let got = try Scrypt.deriveKey(password: Data(password.utf8), salt: salt, costExponent: logN,
                                       blockSize: r, parallelism: p, length: want.count)
        expect(got == want, "scrypt logN \(logN) r \(r) p \(p)")
    }
    let counting = Data((0..<32).map { UInt8($0) })
    try check("", Data(), 4, 1, 1, "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906")
    try check("password", Data("NaCl".utf8), 10, 8, 16, "fdbabe1c9d3472007856e7190d01e9fe7c6ad7cbc8237830e77376634b3731622eaf30d92e22a3886ff109279d9830dac727afb94a83ee6d8360cbdfa2cc0640")
    try check("correct horse battery staple", counting, 10, 8, 1, "b6b0e04f381ba81d73ffd3476078a3b8f335a54dc276bf28ada6c1209940842f")
    try check("pässwörd🔑", Data("salt".utf8), 8, 8, 1, "59fa1c69254a0241101b542c21410ef84cfb6744d04b5d81aa1cfd06b9887e2b")
    try check("correct horse battery staple", counting, 17, 8, 1, "55ec668cdcdcadc65ef8bc3635501a2078128ba78c6ee090a6a9ea1231ee42eb")
}

// MARK: - Security key protocol

func testCBOR() throws {
    let numbers = [0, 23, 24, 255, 256, 65535, 65536, -1, -24, -25, -257, 4_294_967_296]
    let encoded = CBOR.array(numbers.map { CBOR.int($0) }).encoded()
    expect(encoded == hex("8c0017181818ff19010019ffff1a00010000203738183901001b0000000100000000"), "integer encoding")
    expect(try CBOR.decode(encoded).arrayValue?.compactMap(\.intValue) == numbers, "integer decoding")

    // Keys given out of order must come out in canonical order.
    let shuffled = CBOR.map([CBOR.Pair(.text("aa"), .int(1)), CBOR.Pair(.int(-1), .int(2)),
                             CBOR.Pair(.text("b"), .int(3)), CBOR.Pair(.int(10), .int(4))])
    expect(shuffled.encoded() == hex("a40a042002616203626161 01".replacingOccurrences(of: " ", with: "")), "map key order")

    for bad in ["", "18", "5affffffff00", "9bffffffffffffffff", "bf", "c000", "fb0000000000000000",
                "62c328", "818181818181818181818100"] {
        expect((try? CBOR.decode(hex(bad))) == nil, "rejects \(bad)")
    }
    // Random bytes must never crash the decoder.
    for _ in 0..<3000 {
        _ = try? CBOR.decode(CTAPClient.randomBytes(Int.random(in: 0...64)))
    }
}

func testProtocolVectors() throws {
    let platform = try P256.KeyAgreement.PrivateKey(rawRepresentation: hex("b550864ba1e33c7296f940365ef01bcdcc5ae116780f849e57f3c74290f73757"))
    let peer = hex("e94da246499a0f429a5a0990c8223b93e0d97b818d58cbf5b4d8ab348f67a4df2e2091688bf23b7d415b6362ab0a28cea20d601c97c98dca1e45e163de7688dc")
    let peerKey = CBOR.map([CBOR.Pair(.int(-2), .bytes(Data(peer.prefix(32)))),
                            CBOR.Pair(.int(-3), .bytes(Data(peer.suffix(32))))])
    let channel = try PINProtocol(peerKey: peerKey, privateKey: platform)
    expect(channel.sharedSecret == hex("6cd260d648f6d93de88da8c64cb4c2e2628af02783d44b853d23607a41e6f3c0"), "shared secret")
    expect(channel.platformKey.encoded() == hex("a501020338182001215820ccb5e71b64bca50f2ce313e4a9747d3afb685d00747f1723b9feeb4b4e390251225820713d689bc086214cb3d30f700ff13a085ffd8fb845ac0c200824817edcbbf4f4"), "platform key")

    let plaintext = Data((0..<32).map { UInt8($0) })
    let encrypted = try channel.encrypt(plaintext)
    expect(encrypted == hex("498b38abb27b40c1ff0b27a85458a76db8a4943568ab25328ab043b66389eb47"), "PIN protocol encryption")
    expect(try channel.decrypt(encrypted) == plaintext, "PIN protocol decryption")
    expect(PINProtocol.authenticate(key: channel.sharedSecret, message: encrypted) == hex("dc1b8bb0c58c748a6dba7056e283c562"), "PIN protocol authentication")

    let make = CTAPClient.makeCredentialRequest(clientDataHash: repeated(0x11, 32), userID: repeated(0x22, 32),
                                                pinAuth: repeated(0x33, 16))
    expect(make.encoded() == hex("a7015820111111111111111111111111111111111111111111111111111111111111111102a2626964746375746f75742d7661756c742e696e76616c6964646e616d656c4375746f7574205661756c7403a362696458202222222222222222222222222222222222222222222222222222222222222222646e616d65657661756c746b646973706c61794e616d656c4375746f7574205661756c740481a263616c672664747970656a7075626c69632d6b657906a16b686d61632d736563726574f50850333333333333333333333333333333330901"), "makeCredential request")

    let assertion = CTAPClient.getAssertionRequest(clientDataHash: repeated(0x11, 32),
                                                   credentialID: Data((0..<64).map { UInt8($0) }),
                                                   platformKey: channel.platformKey,
                                                   saltEncrypted: repeated(0x44, 32),
                                                   saltAuth: repeated(0x55, 16),
                                                   pinAuth: repeated(0x33, 16))
    expect(assertion.encoded() == hex("a701746375746f75742d7661756c742e696e76616c696402582011111111111111111111111111111111111111111111111111111111111111110381a26269645840000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f64747970656a7075626c69632d6b657904a16b686d61632d736563726574a401a501020338182001215820ccb5e71b64bca50f2ce313e4a9747d3afb685d00747f1723b9feeb4b4e390251225820713d689bc086214cb3d30f700ff13a085ffd8fb845ac0c200824817edcbbf4f40258204444444444444444444444444444444444444444444444444444444444444444035055555555555555555555555555555555040105a1627570f50650333333333333333333333333333333330701"), "getAssertion request")

    let token = CTAPClient.pinTokenRequest(platformKey: channel.platformKey,
                                           pinHashEncrypted: repeated(0x66, 16),
                                           permission: .getAssertion)
    expect(token.encoded() == hex("a60101020903a501020338182001215820ccb5e71b64bca50f2ce313e4a9747d3afb685d00747f1723b9feeb4b4e390251225820713d689bc086214cb3d30f700ff13a085ffd8fb845ac0c200824817edcbbf4f406506666666666666666666666666666666609020a746375746f75742d7661756c742e696e76616c6964"), "PIN token request")
    expect(Data(SHA256.hash(data: Data(CTAPClient.relyingPartyID.utf8))) == hex("2376137edf9099fd3fa66b3cc6d37aae1b102bd8bced919faf9a59b6b69d1fe3"), "relying party hash")
}

func testFraming() throws {
    let payload = (0..<150).map { UInt8($0) }
    let packets = CTAPHID.packets(channel: 0x01020304, command: CTAPHID.cborCommand, payload: payload) ?? []
    expect(packets.map { Data($0) } == [hex("01020304900096000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738"), hex("0102030400393a3b3c3d3e3f404142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f606162636465666768696a6b6c6d6e6f70717273"), hex("01020304017475767778797a7b7c7d7e7f808182838485868788898a8b8c8d8e8f90919293949500000000000000000000000000000000000000000000000000")], "HID packets")

    for size in [0, 1, 57, 58, 116, 117, 1000, 7609] {
        let data = (0..<size).map { UInt8(truncatingIfNeeded: $0) }
        guard let parts = CTAPHID.packets(channel: 7, command: 0x10, payload: data) else {
            expect(false, "packets for \(size) bytes")
            continue
        }
        var assembler = CTAPHID.Assembler(channel: 7)
        var result: CTAPHID.Message?
        for (index, part) in parts.enumerated() {
            // Traffic for another program, and a keep-alive, must not disturb the reply.
            var other = part
            other[0] = 0xAA
            let skipped = try assembler.add(other)
            expect(skipped == nil, "ignores another channel")
            let message = try assembler.add(part)
            if index == parts.count - 1 { result = message } else { expect(message == nil, "waits for \(size)") }
        }
        expect(result?.payload == data, "reassembles \(size) bytes")
    }
    expect(CTAPHID.packets(channel: 7, command: 0x10, payload: [UInt8](repeating: 0, count: 7610)) == nil, "too long")
}

/// A pretend security key that follows the same rules as a real one.
final class PretendKey: CTAPTransport {
    var pin: String?
    var retries = 8
    var supportsScopedTokens = true
    private var credentials: [Data: (plain: SymmetricKey, verified: SymmetricKey)] = [:]
    private let agreementKey = P256.KeyAgreement.PrivateKey()
    private let token = CTAPClient.randomBytes(32)

    init(pin: String? = nil) {
        self.pin = pin
    }

    func reset() {
        credentials = [:]
    }

    func send(_ request: [UInt8]) throws -> [UInt8] {
        var offset = 1
        var body = CBOR.map([])
        if request.count > 1 { body = try CBOR.decode(request, offset: &offset) }
        switch request[0] {
        case 0x04: return ok(info())
        case 0x06: return try clientPIN(body)
        case 0x01: return try makeCredential(body)
        case 0x02: return try getAssertion(body)
        default: return [0x01]
        }
    }

    private func ok(_ value: CBOR) -> [UInt8] {
        [0] + [UInt8](value.encoded())
    }

    private func info() -> CBOR {
        .map([CBOR.Pair(.int(2), .array([.text("hmac-secret")])),
              CBOR.Pair(.int(4), .map([CBOR.Pair(.text("clientPin"), .bool(pin != nil)),
                                       CBOR.Pair(.text("pinUvAuthToken"), .bool(supportsScopedTokens))])),
              CBOR.Pair(.int(6), .array([.int(2), .int(1)]))])
    }

    private func exchange(_ platformKey: CBOR) throws -> PINProtocol {
        try PINProtocol(peerKey: platformKey, privateKey: agreementKey)
    }

    private func clientPIN(_ body: CBOR) throws -> [UInt8] {
        switch body[2]?.intValue {
        case 1:
            return ok(.map([CBOR.Pair(.int(3), .int(retries))]))
        case 2:
            let raw = agreementKey.publicKey.rawRepresentation
            return ok(.map([CBOR.Pair(.int(1), .map([CBOR.Pair(.int(-2), .bytes(Data(raw.prefix(32)))),
                                                     CBOR.Pair(.int(-3), .bytes(Data(raw.suffix(32))))]))]))
        case 5, 9:
            guard let pin, let platformKey = body[3], let encrypted = body[6]?.dataValue else { return [0x14] }
            let channel = try exchange(platformKey)
            let expected = Data(Data(SHA256.hash(data: Data(pin.utf8))).prefix(16))
            guard try channel.decrypt(encrypted) == expected else {
                retries -= 1
                return [0x31]
            }
            retries = 8
            return ok(.map([CBOR.Pair(.int(2), .bytes(try channel.encrypt(token)))]))
        default:
            return [0x01]
        }
    }

    private func checkPIN(_ body: CBOR, authKey: Int, hash: Data) -> Bool? {
        guard let auth = body[authKey]?.dataValue else { return false }
        return auth == PINProtocol.authenticate(key: token, message: hash) ? true : nil
    }

    private func authData(flags: UInt8, rest: Data) -> Data {
        Data(SHA256.hash(data: Data(CTAPClient.relyingPartyID.utf8))) + Data([flags, 0, 0, 0, 1]) + rest
    }

    private func makeCredential(_ body: CBOR) throws -> [UInt8] {
        guard let hash = body[1]?.dataValue, let verified = checkPIN(body, authKey: 8, hash: hash) else { return [0x33] }
        if pin != nil && !verified { return [0x36] }
        let id = CTAPClient.randomBytes(64)
        credentials[id] = (SymmetricKey(size: .bits256), SymmetricKey(size: .bits256))
        let publicKey = CBOR.map([CBOR.Pair(.int(1), .int(2))]).encoded()
        let attested = Data(count: 16) + Data([0, 64]) + id + publicKey
        let extensions = CBOR.map([CBOR.Pair(.text("hmac-secret"), .bool(true))]).encoded()
        return ok(.map([CBOR.Pair(.int(2), .bytes(authData(flags: 0xC1, rest: attested + extensions)))]))
    }

    private func getAssertion(_ body: CBOR) throws -> [UInt8] {
        guard let hash = body[2]?.dataValue,
              let id = body[3]?.arrayValue?.first?["id"]?.dataValue else { return [0x14] }
        guard let credential = credentials[id] else { return [0x2E] }
        guard let verified = checkPIN(body, authKey: 6, hash: hash) else { return [0x33] }
        guard let request = body[4]?["hmac-secret"], let platformKey = request[1],
              let saltEncrypted = request[2]?.dataValue, let saltAuth = request[3]?.dataValue else { return [0x14] }
        let channel = try exchange(platformKey)
        guard saltAuth == PINProtocol.authenticate(key: channel.sharedSecret, message: saltEncrypted) else { return [0x33] }
        let salt = try channel.decrypt(saltEncrypted)
        let secret = Data(HMAC<SHA256>.authenticationCode(for: salt, using: verified ? credential.verified : credential.plain))
        let extensions = CBOR.map([CBOR.Pair(.text("hmac-secret"), .bytes(try channel.encrypt(secret)))]).encoded()
        let flags: UInt8 = verified ? 0x85 : 0x81
        return ok(.map([CBOR.Pair(.int(2), .bytes(authData(flags: flags, rest: extensions)))]))
    }
}

func testSecurityKeyFlow() throws {
    for scoped in [true, false] {
        for pin in [nil, "482915"] as [String?] {
            let key = PretendKey(pin: pin)
            key.supportsScopedTokens = scoped
            let client = CTAPClient(transport: key)
            let info = try client.info()
            expect(info.hasPIN == (pin != nil) && info.supportsHMACSecret, "reads key info")
            let id = try client.makeCredential(pin: pin, info: info)
            let salt = CTAPClient.randomBytes(32)
            let usePIN = pin != nil
            let first = try client.hmacSecret(credentialID: id, salt: salt, usePIN: usePIN, pin: pin, info: info)
            let second = try client.hmacSecret(credentialID: id, salt: salt, usePIN: usePIN, pin: pin, info: info)
            expect(first == second && first.count == 32, "same salt gives the same secret")
            let other = try client.hmacSecret(credentialID: id, salt: CTAPClient.randomBytes(32), usePIN: usePIN, pin: pin, info: info)
            expect(other != first, "another salt gives another secret")

            if pin != nil {
                expectError(SecurityKeyError.wrongPIN(retriesLeft: 7), "wrong PIN") {
                    _ = try client.hmacSecret(credentialID: id, salt: salt, usePIN: true, pin: "000000", info: info)
                }
                expectError(SecurityKeyError.pinRequired, "missing PIN") {
                    _ = try client.hmacSecret(credentialID: id, salt: salt, usePIN: true, pin: nil, info: info)
                }
            } else {
                // A PIN added to the key later must not change an existing vault's secret.
                key.pin = "135790"
                let later = try client.hmacSecret(credentialID: id, salt: salt, usePIN: false, pin: nil, info: try client.info())
                expect(later == first, "secret is stable after adding a PIN")
            }

            key.reset()
            expectError(SecurityKeyError.notThisKey, "a reset key no longer works") {
                _ = try client.hmacSecret(credentialID: id, salt: salt, usePIN: usePIN, pin: pin, info: info)
            }
        }
    }
}

// MARK: - Vault

let testPassword = "violet-anchor-thimble-orbit"

func sampleItems() -> [VaultItem] {
    [VaultItem(kind: .login, title: "Very Private Bank", username: "someone@example.com",
               password: "hunter2-SECRET-VALUE", website: "bank.example.com"),
     VaultItem(kind: .note, title: "Door codes", notes: "the back door is 4821")]
}

func makeEnrollment() -> VaultKeyEnrollment {
    VaultKeyEnrollment(credentialID: CTAPClient.randomBytes(64), salt: CTAPClient.randomBytes(32),
                       secret: CTAPClient.randomBytes(32))
}

func testVaultFile() throws {
    let deviceSecret = CTAPClient.randomBytes(32)
    let enrollment = makeEnrollment()
    let items = sampleItems()
    let vault = try VaultCrypto.create(items: items, device: deviceSecret, securityKey: enrollment)
    let data = try vault.envelope.serialized()
    let parsed = try VaultEnvelope.parse(data)

    let viaDevice = try VaultCrypto.open(parsed, using: .device(secret: deviceSecret))
    let viaKey = try VaultCrypto.open(parsed, using: .securityKey(secret: enrollment.secret))
    expect(viaDevice.items.map(\.password) == items.map(\.password) && viaDevice.items.map(\.notes) == items.map(\.notes),
           "round trip with Touch ID's secret")
    expect(viaKey.items.map(\.password) == items.map(\.password), "round trip with the security key")

    let text = String(decoding: data, as: UTF8.self)
    for private_ in ["Very Private Bank", "someone@example.com", "hunter2", "bank.example", "Door codes", "4821"] {
        expect(!text.contains(private_), "'\(private_)' is not readable in the file")
    }
    // 12 bytes of nonce and 16 of tag around whole blocks.
    expect((parsed.payload.count - 28) % 4096 == 0, "payload is padded")

    expectError(VaultError.unlockFailed, "wrong device secret") {
        _ = try VaultCrypto.open(parsed, using: .device(secret: repeated(0, 32)))
    }
    expectError(VaultError.unlockFailed, "wrong key secret") {
        _ = try VaultCrypto.open(parsed, using: .securityKey(secret: repeated(0, 32)))
    }
    expectError(VaultError.unlockFailed, "one secret doesn't open the other way in") {
        _ = try VaultCrypto.open(parsed, using: .securityKey(secret: deviceSecret))
    }

    let changes: [(String, (inout VaultEnvelope) -> Void)] = [
        ("device salt", { $0.device?.salt[0] ^= 1 }),
        ("device wrapped key", { $0.device?.wrappedKey[0] ^= 1 }),
        ("credential", { $0.securityKey?.credentialID[0] ^= 1 }),
        ("key salt", { $0.securityKey?.salt[0] ^= 1 }),
        ("items", { $0.payload[$0.payload.count / 2] ^= 1 }),
        ("truncated items", { $0.payload = Data($0.payload.dropLast(10)) })
    ]
    for (name, change) in changes {
        var tampered = parsed
        change(&tampered)
        let fails = (try? VaultCrypto.open(tampered, using: .device(secret: deviceSecret))) == nil
            || (try? VaultCrypto.open(tampered, using: .securityKey(secret: enrollment.secret))) == nil
        expect(fails, "detects changed \(name)")
    }

    var future = parsed
    future.version = 3
    expectError(VaultError.newerVersion, "newer version") { _ = try VaultEnvelope.parse(try future.serialized()) }
    var legacy = parsed
    legacy.version = 1
    expectError(VaultError.legacyFormat, "the old master password format") { _ = try VaultEnvelope.parse(try legacy.serialized()) }
    expectError(VaultError.damaged, "not a vault") { _ = try VaultEnvelope.parse(Data("hello".utf8)) }
    var empty = parsed
    empty.device = nil
    empty.securityKey = nil
    expectError(VaultError.damaged, "no way in") { _ = try VaultEnvelope.parse(try empty.serialized()) }

    // Saving changes only the items.
    let updated = try VaultCrypto.updating(viaDevice, items: [items[0]])
    expect(updated.envelope.device == vault.envelope.device && updated.envelope.securityKey == vault.envelope.securityKey,
           "saving keeps the key blocks")
    expect(updated.envelope.payload.prefix(12) != vault.envelope.payload.prefix(12), "saving uses a new nonce")
    expect(try VaultCrypto.open(updated.envelope, using: .securityKey(secret: enrollment.secret)).items.count == 1, "saved items")

    // One way in alone works, and one can be added or taken away without touching the items.
    let deviceOnly = try VaultCrypto.create(items: items, device: deviceSecret, securityKey: nil)
    expect(deviceOnly.envelope.securityKey == nil, "Touch ID alone")
    expectError(VaultError.unlockFailed, "no key to open with") {
        _ = try VaultCrypto.open(deviceOnly.envelope, using: .securityKey(secret: enrollment.secret))
    }
    let added = try VaultCrypto.settingSecurityKey(enrollment, in: deviceOnly)
    expect(added.envelope.payload == deviceOnly.envelope.payload, "adding a way in leaves the items alone")
    expect(try VaultCrypto.open(try VaultEnvelope.parse(added.envelope.serialized()),
                                using: .securityKey(secret: enrollment.secret)).items.count == 2, "the added key opens it")
    let keyOnly = try VaultCrypto.removingDevice(from: added)
    expect(keyOnly.envelope.device == nil && keyOnly.envelope.securityKey != nil, "removes Touch ID")
    expect((try? VaultCrypto.open(keyOnly.envelope, using: .device(secret: deviceSecret))) == nil, "removed way in no longer opens")
    expect((try? VaultCrypto.removingSecurityKey(from: keyOnly)) == nil, "can't remove the last way in")
    let replaced = try VaultCrypto.settingDevice(CTAPClient.randomBytes(32), in: keyOnly)
    expect((try? VaultCrypto.open(replaced.envelope, using: .device(secret: deviceSecret))) == nil, "a new device secret replaces the old")

    expect((try? VaultCrypto.create(items: [], device: nil, securityKey: nil)) == nil, "a vault needs a way in")
}

func testVaultStore() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cutout-vault-tests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = VaultStore(directory: folder.appendingPathComponent("Vault"))
    let secret = CTAPClient.randomBytes(32)
    let first = try VaultCrypto.create(items: [], device: secret, securityKey: nil)
    expect(!store.exists, "starts empty")
    try store.save(first.envelope)
    expect(try store.load() == first.envelope, "loads what it saved")
    expect(!store.hasPrevious, "nothing previous yet")

    func mode(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber)?.intValue ?? 0
    }
    expect(mode(store.fileURL) == 0o600, "only the owner can read the file")
    expect(mode(store.directory) == 0o700, "only the owner can open the folder")

    let second = try VaultCrypto.updating(first, items: sampleItems())
    try store.save(second.envelope)
    expect(store.hasPrevious, "keeps the previous copy")
    expect(mode(store.previousURL) == 0o600, "previous copy is private")

    try Data("broken".utf8).write(to: store.fileURL)
    expect((try? store.load()) == nil, "notices damage")
    try store.restorePrevious()
    expect(try store.load() == first.envelope, "restores the previous copy")

    // Taking a way in away replaces the previous copy too, so no copy still opens with it.
    let enrollment = makeEnrollment()
    let both = try VaultCrypto.settingSecurityKey(enrollment, in: second)
    try store.save(both.envelope)
    let keyOnly = try VaultCrypto.removingDevice(from: both)
    try store.save(keyOnly.envelope, replacingPrevious: true)
    let previous = try VaultEnvelope.parse(Data(contentsOf: store.previousURL))
    expect((try? VaultCrypto.open(previous, using: .device(secret: secret))) == nil, "removed way in opens no copy")
    let names = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
    expect(!names.contains { $0.hasPrefix("vault.replaced-") }, "set-aside copies are removed")

    let backup = folder.appendingPathComponent("backup.cutoutvault")
    try store.export(to: backup)
    expect((try? store.importBackup(from: backup)) == nil, "import never overwrites a vault")
    let fresh = VaultStore(directory: folder.appendingPathComponent("Fresh"))
    try fresh.importBackup(from: backup)
    expect(try fresh.load() == keyOnly.envelope, "imports a backup")

    // Restoring reads first, so the key can be checked before anything is written.
    let restored = VaultStore(directory: folder.appendingPathComponent("Restored"))
    let candidate = try restored.readBackup(from: backup)
    expect(!restored.exists, "reading a backup writes nothing")
    try restored.install(candidate)
    expect(try Data(contentsOf: restored.fileURL) == candidate.data, "restores byte for byte")
    expect((try? restored.install(candidate)) == nil, "restore never overwrites a vault")
    expect((try? restored.loadConfirming(candidate.envelope)) != nil, "confirms what was saved")
    expect((try? restored.loadConfirming(first.envelope)) == nil, "notices a different file")
    restored.discardUnverifiedVault()
    expect(!restored.exists && !restored.hasPrevious, "an unverified vault leaves nothing behind")

    let leftovers = (try FileManager.default.contentsOfDirectory(atPath: store.directory.path)).filter { $0.hasSuffix(".tmp") }
    expect(leftovers.isEmpty, "no temporary files left")
}

func testGeneratorAndItems() {
    var recipe = PasswordRecipe()
    recipe.avoidLookAlikes = true
    let groups = PasswordGenerator.groups(for: recipe)
    var seen = Set<String>()
    for _ in 0..<500 {
        let password = PasswordGenerator.generate(recipe)
        seen.insert(password)
        expect(password.count == 24 && groups.allSatisfy { group in password.contains { group.contains($0) } }, "generator rules")
        expect(!password.contains { "0Oo1lI|".contains($0) }, "avoids look-alikes")
    }
    expect(seen.count == 500, "passwords don't repeat")
    expect(PasswordGenerator.masterPasswordProblem("short") != nil, "rejects short")
    expect(PasswordGenerator.masterPasswordProblem("123456789012345") != nil, "rejects digits")
    expect(PasswordGenerator.masterPasswordProblem(testPassword) == nil, "accepts a passphrase")

    func url(_ website: String) -> String? {
        VaultItem(kind: .login, website: website).websiteURL?.absoluteString
    }
    expect(url("example.com") == "https://example.com", "adds https")
    expect(url("file:///etc/passwd") == nil, "no file links")
    expect(url("javascript:alert(1)") == nil, "no script links")
    expect(url("ssh://host") == nil, "no other schemes")
    let item = sampleItems()[0]
    expect(item.matches("private") && !item.matches("hunter2"), "search skips passwords")
}

// MARK: - Security key PIN wording

func testPINAttempts() {
    expect(PINAttempts.level(8) == .normal && PINAttempts.level(3) == .limited, "attempt levels")
    expect(PINAttempts.level(1) == .critical && PINAttempts.level(0) == .blocked, "last attempts")
    expect(PINAttempts.message(8) == "8 attempts remaining", "plain count")
    expect(PINAttempts.message(2) == "2 attempts remaining. Too many incorrect attempts will block your security key.", "warning")
}

// MARK: - Run

let suites: [(String, () throws -> Void)] = [
    ("scrypt", testScrypt),
    ("CBOR", testCBOR),
    ("security key protocol", testProtocolVectors),
    ("USB framing", testFraming),
    ("security key flow", testSecurityKeyFlow),
    ("vault encryption", testVaultFile),
    ("vault storage", testVaultStore),
    ("generator and items", testGeneratorAndItems),
    ("PIN wording", testPINAttempts)
]

for (name, suite) in suites {
    do {
        try suite()
    } catch {
        failures += 1
        print("  FAILED: \(name) threw \(error)")
    }
}

if failures > 0 {
    print("Vault tests: \(failures) of \(checks) checks failed.")
    exit(1)
}
print("Vault tests: all \(checks) checks passed.")
