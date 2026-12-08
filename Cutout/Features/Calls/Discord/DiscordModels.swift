//
//  DiscordModels.swift
//  Cutout
//
//  What Cutout reads out of Discord's replies.
//

import Foundation

enum DiscordJSON {
    /// IDs arrive as text, though a few arrive as numbers.
    static func text(_ value: Any?) -> String? {
        if let text = value as? String { return text.isEmpty ? nil : text }
        return (value as? NSNumber)?.stringValue
    }

    static func flag(_ value: Any?) -> Bool {
        value as? Bool ?? false
    }
}

struct DiscordMember: Identifiable, Equatable {
    let id: String
    let name: String
    let avatarURL: URL?
    let isMuted: Bool
    let isDeafened: Bool

    /// One entry of a voice channel's `voice_states`.
    init?(_ json: [String: Any]) {
        let user = json["user"] as? [String: Any] ?? [:]
        guard let id = DiscordJSON.text(user["id"]) else { return nil }
        let state = json["voice_state"] as? [String: Any] ?? [:]

        self.id = id
        name = DiscordJSON.text(json["nick"]) ?? DiscordJSON.text(user["global_name"])
            ?? DiscordJSON.text(user["username"]) ?? "Someone"
        avatarURL = DiscordJSON.text(user["avatar"]).flatMap {
            URL(string: "https://cdn.discordapp.com/avatars/\(id)/\($0).png?size=64")
        }
        isDeafened = DiscordJSON.flag(state["deaf"]) || DiscordJSON.flag(state["self_deaf"])
        isMuted = DiscordJSON.flag(state["mute"]) || DiscordJSON.flag(state["self_mute"])
            || DiscordJSON.flag(state["suppress"])
    }
}

struct DiscordChannel: Equatable {
    let id: String
    let name: String
    /// Nil for calls in direct messages and group chats.
    let guildID: String?
    var members: [DiscordMember]

    init?(_ json: [String: Any]) {
        guard let id = DiscordJSON.text(json["id"]) else { return nil }
        self.id = id
        name = DiscordJSON.text(json["name"]) ?? ""
        guildID = DiscordJSON.text(json["guild_id"])
        members = (json["voice_states"] as? [[String: Any]] ?? []).compactMap { DiscordMember($0) }
    }
}

/// A server.
struct DiscordGuild: Equatable {
    let id: String
    let name: String
    let iconURL: URL?
}

struct DiscordSound: Identifiable, Equatable {
    let id: String
    let name: String
    /// Nil for the sounds everyone has.
    let guildID: String?
    /// A standard emoji. Servers' own emoji are only known by number.
    let emoji: String?

    init?(_ json: [String: Any]) {
        guard let id = DiscordJSON.text(json["sound_id"]) else { return nil }
        guard json["available"] as? Bool != false else { return nil }

        self.id = id
        name = DiscordJSON.text(json["name"]) ?? "Sound"
        let guild = DiscordJSON.text(json["guild_id"])
        guildID = guild == "0" || guild == "DEFAULT" ? nil : guild
        emoji = DiscordJSON.text(json["emoji_id"]) == nil ? DiscordJSON.text(json["emoji_name"]) : nil
    }

    /// This server's sounds first, then the ones everyone has, then other servers'.
    static func sorted(_ sounds: [DiscordSound], for guildID: String?) -> [DiscordSound] {
        func rank(_ sound: DiscordSound) -> Int {
            if sound.guildID == nil { return 1 }
            return sound.guildID == guildID ? 0 : 2
        }
        return sounds.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }
}
