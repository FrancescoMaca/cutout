//
//  CallerNames.swift
//  Cutout
//

import Foundation
import Contacts

/// The contacts that can be recognised by name. Built for one call, then let go.
nonisolated struct CallerNames: Sendable {
    nonisolated struct Person: Sendable, Equatable {
        let id: String
        let name: String
    }

    /// Full names, nicknames and company names.
    private var full: [String: [Person]] = [:]
    /// First names, which only count when nothing fuller is on screen.
    private var first: [String: [Person]] = [:]

    var isEmpty: Bool { full.isEmpty && first.isEmpty }

    static var access: CNAuthorizationStatus { CNContactStore.authorizationStatus(for: .contacts) }

    static func requestAccess() async {
        _ = try? await CNContactStore().requestAccess(for: .contacts)
    }

    /// Reads every contact's name. Slow with a big address book, so call it off the main thread.
    static func load() -> CallerNames {
        var names = CallerNames()
        let keys: [CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor
        ]
        // Your own name can be on screen too, and it isn't who you're talking to.
        let mine = normalized(NSFullUserName())

        try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
            let formatted = CNContactFormatter.string(from: contact, style: .fullName) ?? contact.organizationName
            guard !formatted.isEmpty, normalized(formatted) != mine else { return }
            let person = Person(id: contact.identifier, name: formatted)

            let spellings = Set([formatted, contact.nickname, contact.organizationName].map(normalized))
            for spelling in spellings where spelling.count > 1 {
                names.full[spelling, default: []].append(person)
            }
            let given = normalized(contact.givenName)
            if given.count > 1 {
                names.first[given, default: []].append(person)
            }
        }
        return names
    }

    /// The one person some text points to. Nil if it names nobody, or more than one,
    /// as a group call would.
    func match(_ texts: [String]) -> [Person]? {
        let pieces = Set(texts.flatMap(Self.pieces))

        let named = pieces.compactMap { full[$0] }
        if !named.isEmpty {
            let everyone = named.flatMap { $0 }
            guard Set(everyone.map { Self.normalized($0.name) }).count == 1 else { return nil }
            return everyone.reduce(into: [Person]()) { result, person in
                if !result.contains(person) { result.append(person) }
            }
        }

        // A first name only counts if exactly one contact has it.
        let byFirstName = pieces.compactMap { first[$0] }
        guard byFirstName.count == 1, byFirstName[0].count == 1 else { return nil }
        return byFirstName[0]
    }

    func recognises(_ text: String) -> Bool {
        Self.pieces(text).contains { full[$0] != nil || first[$0] != nil }
    }

    /// The contact's photo. With several records under one name, they must agree.
    static func photo(of people: [Person]) -> Data? {
        let store = CNContactStore()
        let photos = Set(people.compactMap { person -> Data? in
            let keys = [CNContactThumbnailImageDataKey as CNKeyDescriptor, CNContactImageDataKey as CNKeyDescriptor]
            let contact = try? store.unifiedContact(withIdentifier: person.id, keysToFetch: keys)
            return contact?.thumbnailImageData ?? contact?.imageData
        })
        return photos.count == 1 ? photos.first : nil
    }

    /// A label such as "Name, FaceTime Audio" holds the name as one of its parts.
    private static func pieces(_ text: String) -> [String] {
        var parts = [text]
        parts += text
            .replacingOccurrences(of: #"\s+[-–—]\s+|[,·•|\n]"#, with: "\n", options: .regularExpression)
            .split(separator: "\n")
            .map(String.init)

        return parts.map { part in
            normalized(part).replacingOccurrences(
                of: #"^(facetime|call|audio call|video call) with "#, with: "", options: .regularExpression)
        }
        .filter { $0.count > 1 }
    }

    /// Ignores case, accents, extra spaces and the invisible marks macOS puts around names.
    private static func normalized(_ text: String) -> String {
        var visible = String.UnicodeScalarView()
        visible.append(contentsOf: text.unicodeScalars.filter { $0.properties.generalCategory != .format })
        return String(visible)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
