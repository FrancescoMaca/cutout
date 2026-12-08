//
//  DiscordAccount.swift
//  Cutout
//
//  The keys for the Discord application, which live in the Keychain, and the two web requests
//  that turn an approval into a sign-in token.
//

import Foundation
import Security

nonisolated struct DiscordCredentials: Codable, Sendable {
    var clientSecret: String
    var accessToken: String?
    var refreshToken: String?
}

/// All of it in one Keychain item, so macOS has only one thing to ask about.
nonisolated enum DiscordKeychain {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.swondi.cutout.discord",
         kSecAttrAccount as String: "credentials"]
    }

    static func load() -> DiscordCredentials? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(DiscordCredentials.self, from: data)
    }

    @discardableResult
    static func save(_ credentials: DiscordCredentials) -> Bool {
        guard let data = try? JSONEncoder().encode(credentials) else { return false }

        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }

        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "Cutout Discord sign-in"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

nonisolated enum DiscordOAuthError: Error {
    /// Discord answered and said no, with its short reason.
    case rejected(String)
    /// Discord couldn't be reached or didn't make sense.
    case unavailable
}

nonisolated enum DiscordOAuth {
    /// Has to be listed under Redirects in the application's OAuth2 settings. Nothing is ever
    /// sent to it.
    static let redirectURI = "http://localhost"

    nonisolated struct Tokens: Sendable {
        let access: String
        let refresh: String?
    }

    static func exchange(code: String, clientID: String, clientSecret: String) async throws -> Tokens {
        try await token(["grant_type": "authorization_code", "code": code, "redirect_uri": redirectURI,
                         "client_id": clientID, "client_secret": clientSecret])
    }

    static func refresh(_ refreshToken: String, clientID: String, clientSecret: String) async throws -> Tokens {
        try await token(["grant_type": "refresh_token", "refresh_token": refreshToken,
                         "client_id": clientID, "client_secret": clientSecret])
    }

    private static func token(_ fields: [String: String]) async throws -> Tokens {
        guard let url = URL(string: "https://discord.com/api/oauth2/token") else { throw DiscordOAuthError.unavailable }

        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let form = fields.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.joined(separator: "&").utf8)

        // Nothing about this exchange is cached or kept on disk.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }

        guard let reply = try? await session.data(for: request),
              let status = (reply.1 as? HTTPURLResponse)?.statusCode else { throw DiscordOAuthError.unavailable }
        let data = reply.0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        if status == 200, let access = json["access_token"] as? String {
            return Tokens(access: access, refresh: json["refresh_token"] as? String)
        }
        guard status == 400 || status == 401 else { throw DiscordOAuthError.unavailable }
        throw DiscordOAuthError.rejected(json["error"] as? String ?? "invalid_request")
    }
}
