import Foundation
import LocalAuthentication
import Security

/// The secret that belongs to this Mac's way into the vault. It's 32 random bytes in the login
/// Keychain, for this Mac only and never synced. Cutout reads it only after Touch ID, an
/// Apple Watch or the Mac's password has confirmed it's you.
nonisolated enum DeviceSecretStore {
    private static let service = "com.swondi.cutout.vault"
    private static let account = "device-secret"

    private static func baseQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// Asks the Mac to confirm it's you, with Touch ID or the password.
    static func confirmUser(reason: String, context: LAContext = LAContext(),
                            policy: LAPolicy = .deviceOwnerAuthentication) async throws {
        var availability: NSError?
        guard context.canEvaluatePolicy(policy, error: &availability) else {
            throw VaultError.message("This Mac can't confirm it's you. Set a login password in System Settings first.")
        }
        do {
            let confirmed = try await context.evaluatePolicy(policy, localizedReason: reason)
            guard confirmed else { throw VaultError.cancelled }
        } catch let failure as LAError {
            NSLog("CutoutVault LA error \(failure.code.rawValue): \(failure.localizedDescription)")
            switch failure.code {
            case .userCancel, .appCancel, .systemCancel:
                throw VaultError.cancelled
            default:
                throw VaultError.message(failure.localizedDescription)
            }
        }
    }

    /// Makes a new secret and keeps it in the Keychain, replacing any older one.
    static func create() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw VaultError.message("The Mac couldn't make a random key.")
        }
        let secret = Data(bytes)

        SecItemDelete(baseQuery() as CFDictionary)
        var item = baseQuery()
        item[kSecValueData as String] = secret
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw VaultError.message("The key couldn't be saved to the Keychain (error \(status)).")
        }
        return secret
    }

    /// Reads the secret. Callers confirm the user first.
    static func read() throws -> Data {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            throw VaultError.message("This Mac doesn't hold the key for this vault. Use your YubiKey to open it.")
        }
        guard status == errSecSuccess, let data = result as? Data, data.count == 32 else {
            throw VaultError.message("The Keychain wouldn't release the key (error \(status)).")
        }
        return data
    }

    static func unlock(reason: String, context: LAContext = LAContext(),
                       policy: LAPolicy = .deviceOwnerAuthentication) async throws -> Data {
        try await confirmUser(reason: reason, context: context, policy: policy)
        return try read()
    }

    static func delete() {
        SecItemDelete(baseQuery() as CFDictionary)
    }
}
