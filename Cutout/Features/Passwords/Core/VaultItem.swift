import Foundation

nonisolated enum VaultItemKind: String, Codable {
    case login, note
}

/// One login or secure note. It only ever reaches the disk inside the encrypted vault.
nonisolated struct VaultItem: Codable, Identifiable, Equatable {
    var id: UUID
    var kind: VaultItemKind
    var title: String
    var username: String
    var password: String
    var website: String
    var notes: String
    var created: Date
    var modified: Date

    init(id: UUID = UUID(), kind: VaultItemKind, title: String = "", username: String = "",
         password: String = "", website: String = "", notes: String = "",
         created: Date = Date(), modified: Date = Date()) {
        self.id = id
        self.kind = kind
        self.title = title
        self.username = username
        self.password = password
        self.website = website
        self.notes = notes
        self.created = created
        self.modified = modified
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(VaultItemKind.self, forKey: .kind)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        username = try values.decodeIfPresent(String.self, forKey: .username) ?? ""
        password = try values.decodeIfPresent(String.self, forKey: .password) ?? ""
        website = try values.decodeIfPresent(String.self, forKey: .website) ?? ""
        notes = try values.decodeIfPresent(String.self, forKey: .notes) ?? ""
        created = try values.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        modified = try values.decodeIfPresent(Date.self, forKey: .modified) ?? Date()
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return websiteURL?.host ?? (kind == .login ? "Untitled login" : "Untitled note")
    }

    /// Only web addresses are ever opened, so a stored value can't launch a file or another app.
    var websiteURL: URL? {
        let trimmed = website.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        if !trimmed.contains("://") {
            // Without "://", a colon may only start a port number. This turns away "mailto:" and the like.
            let authority = trimmed.prefix { $0 != "/" }
            if let colon = authority.firstIndex(of: ":"),
               !authority[authority.index(after: colon)...].allSatisfy(\.isNumber) {
                return nil
            }
        }
        let text = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Search looks at names, usernames and addresses, never at passwords or note text.
    func matches(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return [displayTitle, username, website].contains { $0.localizedStandardContains(trimmed) }
    }
}
