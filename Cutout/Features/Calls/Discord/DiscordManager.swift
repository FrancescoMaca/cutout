//
//  DiscordManager.swift
//  Cutout
//
//  The voice channel you're in, and the controls for it, through the Discord app on this Mac.
//  It signs in as an application you create yourself, since Discord only lets an app's own
//  developer and testers use these controls without being approved.
//

import AppKit
import Combine

/// Who is talking. This changes many times a second, so only the avatars watch it.
@MainActor
final class DiscordVoices: ObservableObject {
    @Published fileprivate(set) var speaking: Set<String> = []
}

/// How much room the Discord call preview needs.
enum DiscordCardSize: Equatable {
    case none
    case controls
    case soundboard
}

@MainActor
final class DiscordManager: ObservableObject {
    enum Status: Equatable {
        case notSetUp
        /// Set up, but calls are switched off.
        case off
        case waitingForDiscord
        case connecting
        /// Discord is showing its approval window.
        case approving
        case connected(String)
        case needsApproval
        case failed(String)
    }

    @Published private(set) var status: Status
    @Published private(set) var channel: DiscordChannel?
    @Published private(set) var guild: DiscordGuild?
    @Published private(set) var isMuted = false
    @Published private(set) var isDeafened = false
    /// Nil until Discord reports it, which it only does when the camera changes.
    @Published private(set) var isCameraOn: Bool?
    @Published private(set) var sounds: [DiscordSound] = []
    @Published private(set) var isLoadingSounds = false
    @Published private(set) var showsSoundboard = false
    /// Why the last button press did nothing.
    @Published private(set) var notice: String?
    /// Server icons and avatars.
    @Published private(set) var images: [URL: NSImage] = [:]
    @Published private(set) var clientID: String

    let voices = DiscordVoices()

    private static let clientIDKey = "discordClientID"
    private static let bundleIDs = ["com.hnc.Discord", "com.hnc.DiscordPTB", "com.hnc.DiscordCanary"]
    private static let voiceScopes = ["rpc", "identify", "rpc.voice.read", "rpc.voice.write"]
    private static let videoScopes = ["rpc.video.read", "rpc.video.write"]
    private static let channelEvents = ["VOICE_STATE_CREATE", "VOICE_STATE_UPDATE", "VOICE_STATE_DELETE",
                                        "SPEAKING_START", "SPEAKING_STOP"]

    /// A problem that trying again won't fix.
    private nonisolated enum Halt: Error {
        case needsApproval
        case failed(String)
    }

    private var isEnabled = false
    private var session: Task<Void, Never>?
    private var link: DiscordIPC?
    private var myID: String?
    private var noticeTask: Task<Void, Never>?
    private var loadingImages: Set<URL> = []

    var isSetUp: Bool { !clientID.isEmpty }

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.clientIDKey) ?? ""
        clientID = saved
        status = saved.isEmpty ? .notSetUp : .off
    }

    // MARK: - Set up

    /// Follows the Show Calls setting.
    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if enabled {
            if isSetUp { startSession(mayAsk: false) }
        } else {
            endSession()
            status = isSetUp ? .off : .notSetUp
        }
    }

    /// Saves a new application's keys and asks Discord for approval.
    func setUp(clientID newID: String, clientSecret: String) {
        let id = newID.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)

        guard id.count >= 15, id.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            status = .failed("The Client ID is the long number on the application's OAuth2 page.")
            return
        }
        guard !secret.isEmpty else {
            status = .failed("Enter the Client Secret too.")
            return
        }
        endSession()
        guard DiscordKeychain.save(DiscordCredentials(clientSecret: secret)) else {
            status = .failed("Cutout couldn't save the keys in your Keychain.")
            return
        }
        clientID = id
        UserDefaults.standard.set(id, forKey: Self.clientIDKey)
        if isEnabled { startSession(mayAsk: true) }
    }

    /// The Connect button, after an approval was missed or something failed.
    func reconnect() {
        guard isEnabled, isSetUp else { return }
        startSession(mayAsk: true)
    }

    func remove() {
        endSession()
        DiscordKeychain.delete()
        UserDefaults.standard.removeObject(forKey: Self.clientIDKey)
        clientID = ""
        status = .notSetUp
    }

    // MARK: - The connection

    private func startSession(mayAsk: Bool) {
        endSession()
        session = Task { [weak self] in await self?.run(mayAsk: mayAsk) }
    }

    private func endSession() {
        session?.cancel()
        session = nil
        link?.close()
        link = nil
        clearCall()
    }

    private static var isDiscordRunning: Bool {
        bundleIDs.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    }

    /// Stays connected for as long as it can, and comes back when Discord does.
    /// A cancelled session must leave everything alone, since another may have taken over.
    private func run(mayAsk: Bool) async {
        // Discord's approval window only ever appears because a button was pressed.
        var mayAsk = mayAsk
        var delay = 3.0

        while !Task.isCancelled {
            guard Self.isDiscordRunning else {
                status = .waitingForDiscord
                delay = 3
                try? await Task.sleep(for: .seconds(4))
                continue
            }

            let connection = DiscordIPC()
            link = connection
            status = .connecting
            var problem: Error = DiscordIPCError.closed

            do {
                try await connection.open(clientID: clientID)
                try await signIn(connection, mayAsk: mayAsk)
                mayAsk = false
                delay = 3
                try await follow(connection)
            } catch {
                problem = error
            }

            connection.close()
            guard !Task.isCancelled else { return }
            link = nil
            clearCall()

            if let halt = problem as? Halt {
                switch halt {
                case .needsApproval: status = .needsApproval
                case .failed(let message): status = .failed(message)
                }
                return
            }
            if case DiscordIPCError.refused(_, let message)? = problem as? DiscordIPCError {
                status = .failed("Discord said: \(message)")
                return
            }
            if case DiscordOAuthError.unavailable? = problem as? DiscordOAuthError {
                status = .failed("Couldn't reach Discord's sign-in service. Check your connection and try again.")
                // After an approval, only the button asks again.
                if mayAsk { return }
            } else {
                status = .waitingForDiscord
            }

            try? await Task.sleep(for: .seconds(delay))
            delay = min(delay * 2, 30)
        }
    }

    private func signIn(_ connection: DiscordIPC, mayAsk: Bool) async throws {
        // macOS may stop to ask about the Keychain, so this stays off the main thread.
        let saved = await Task.detached { DiscordKeychain.load() }.value
        try Task.checkCancellation()
        guard var credentials = saved else {
            throw Halt.failed("Cutout couldn't read its Discord keys from your Keychain. Choose Remove, then set it up again.")
        }

        if let token = credentials.accessToken {
            do {
                try await authenticate(connection, token: token)
                return
            } catch DiscordIPCError.refused {
                // Expired or revoked.
            }
            if let refresh = credentials.refreshToken {
                do {
                    let tokens = try await DiscordOAuth.refresh(refresh, clientID: clientID,
                                                                clientSecret: credentials.clientSecret)
                    try keep(tokens, in: &credentials)
                    try await authenticate(connection, token: tokens.access)
                    return
                } catch DiscordOAuthError.rejected {
                    // Has to be approved again.
                }
            }
        }

        try Task.checkCancellation()
        guard mayAsk else { throw Halt.needsApproval }

        status = .approving
        let code = try await authorize(connection)
        try Task.checkCancellation()
        status = .connecting

        do {
            let tokens = try await DiscordOAuth.exchange(code: code, clientID: clientID,
                                                         clientSecret: credentials.clientSecret)
            try keep(tokens, in: &credentials)
            try await authenticate(connection, token: tokens.access)
        } catch DiscordOAuthError.rejected(let reason) {
            throw Halt.failed(reason == "invalid_client"
                ? "Discord didn't accept the Client Secret. Choose Remove and enter it again."
                : "Discord didn't finish signing in (\(reason)). Check that \(DiscordOAuth.redirectURI) is listed under Redirects.")
        }
    }

    private func keep(_ tokens: DiscordOAuth.Tokens, in credentials: inout DiscordCredentials) throws {
        // Remove may have been pressed while Discord was answering.
        try Task.checkCancellation()
        credentials.accessToken = tokens.access
        credentials.refreshToken = tokens.refresh
        DiscordKeychain.save(credentials)
    }

    /// Shows Discord's approval window and returns the code it gives back.
    private func authorize(_ connection: DiscordIPC) async throws -> String {
        var scopes = Self.voiceScopes + Self.videoScopes
        var sendsRedirect = false

        // Discord's versions differ on these two points, so each gets one more try.
        while true {
            var arguments: [String: Any] = ["client_id": clientID, "scopes": scopes]
            if sendsRedirect { arguments["redirect_uri"] = DiscordOAuth.redirectURI }

            do {
                let reply = try await connection.request("AUTHORIZE", arguments, timeout: 120)
                guard let code = DiscordJSON.text(reply.object["code"]) else {
                    throw Halt.failed("Discord approved Cutout but sent nothing back. Try again.")
                }
                return code
            } catch DiscordIPCError.refused(_, let message) {
                let text = message.lowercased()
                if text.contains("scope") && scopes.count > Self.voiceScopes.count {
                    scopes = Self.voiceScopes
                } else if text.contains("missing") && text.contains("redirect_uri") && !sendsRedirect {
                    sendsRedirect = true
                } else if text.contains("access_denied") {
                    throw Halt.failed("Cutout wasn't approved in Discord. Choose Connect to try again.")
                } else {
                    throw Halt.failed("Discord said: \(message). Use an application made with the account you're signed in to, with \(DiscordOAuth.redirectURI) under Redirects.")
                }
            } catch DiscordIPCError.timedOut {
                throw Halt.failed("Nobody answered Discord's approval window. Choose Connect to try again.")
            }
        }
    }

    private func authenticate(_ connection: DiscordIPC, token: String) async throws {
        let reply = try await connection.request("AUTHENTICATE", ["access_token": token])
        try Task.checkCancellation()
        let user = reply.object["user"] as? [String: Any] ?? [:]
        myID = DiscordJSON.text(user["id"])
        status = .connected(DiscordJSON.text(user["global_name"]) ?? DiscordJSON.text(user["username"]) ?? "Discord")
    }

    // MARK: - Following the call

    /// Returns when the connection closes.
    private func follow(_ connection: DiscordIPC) async throws {
        try await connection.subscribe("VOICE_CHANNEL_SELECT")
        try await connection.subscribe("VOICE_SETTINGS_UPDATE")
        // Only allowed if the camera was part of the approval.
        try? await connection.subscribe("VIDEO_STATE_UPDATE")

        let voice = try await connection.request("GET_VOICE_SETTINGS")
        try Task.checkCancellation()
        apply(voiceSettings: voice.object)
        try await loadChannel(connection)

        for await event in connection.events {
            try Task.checkCancellation()
            await handle(event, on: connection)
        }
    }

    private func handle(_ event: DiscordEvent, on connection: DiscordIPC) async {
        let data = event.data.object

        switch event.name {
        case "VOICE_CHANNEL_SELECT":
            try? await loadChannel(connection)
        case "VOICE_SETTINGS_UPDATE":
            apply(voiceSettings: data)
        case "VIDEO_STATE_UPDATE":
            if let active = data["active"] as? Bool { isCameraOn = active }
        case "VOICE_STATE_CREATE", "VOICE_STATE_UPDATE":
            guard let member = DiscordMember(data), channel != nil else { return }
            if let index = channel?.members.firstIndex(where: { $0.id == member.id }) {
                channel?.members[index] = member
            } else {
                channel?.members.append(member)
            }
            loadImage(member.avatarURL)
        case "VOICE_STATE_DELETE":
            guard let member = DiscordMember(data) else { return }
            channel?.members.removeAll { $0.id == member.id }
            voices.speaking.remove(member.id)
        case "SPEAKING_START":
            if let id = DiscordJSON.text(data["user_id"]) { voices.speaking.insert(id) }
        case "SPEAKING_STOP":
            if let id = DiscordJSON.text(data["user_id"]) { voices.speaking.remove(id) }
        default:
            break
        }
    }

    private func apply(voiceSettings: [String: Any]) {
        if let mute = voiceSettings["mute"] as? Bool { isMuted = mute }
        if let deaf = voiceSettings["deaf"] as? Bool { isDeafened = deaf }
    }

    private func loadChannel(_ connection: DiscordIPC) async throws {
        let reply = try await connection.request("GET_SELECTED_VOICE_CHANNEL")
        try Task.checkCancellation()
        let next = DiscordChannel(reply.object)
        let previous = channel?.id

        if let previous, previous != next?.id {
            for event in Self.channelEvents {
                try? await connection.unsubscribe(event, ["channel_id": previous])
            }
        }
        try Task.checkCancellation()
        guard let next else {
            clearCall()
            return
        }

        voices.speaking = []
        if guild?.id != next.guildID { guild = nil }
        channel = next
        next.members.forEach { loadImage($0.avatarURL) }

        if next.id != previous {
            for event in Self.channelEvents {
                try? await connection.subscribe(event, ["channel_id": next.id])
            }
        }

        if let guildID = next.guildID,
           let found = try? await connection.request("GET_GUILD", ["guild_id": guildID]).object {
            try Task.checkCancellation()
            let icon = DiscordJSON.text(found["icon_url"]).flatMap(URL.init(string:))
            guild = DiscordGuild(id: guildID, name: DiscordJSON.text(found["name"]) ?? "Server", iconURL: icon)
            loadImage(icon)
        }
    }

    private func clearCall() {
        channel = nil
        guild = nil
        sounds = []
        isLoadingSounds = false
        showsSoundboard = false
        isCameraOn = nil
        voices.speaking = []
        notice = nil
    }

    // MARK: - What to show

    /// Whether this call is the one Discord is telling Cutout about.
    func isDescribing(_ call: ActiveCall) -> Bool {
        channel != nil && Self.bundleIDs.contains(call.bundleID)
    }

    func cardSize(for call: ActiveCall?) -> DiscordCardSize {
        guard let call, isDescribing(call) else { return .none }
        return showsSoundboard ? .soundboard : .controls
    }

    var others: [DiscordMember] {
        channel?.members.filter { $0.id != myID } ?? []
    }

    /// The channel's name. Direct calls have none, so they're named after the people in them.
    var channelTitle: String {
        if let channel, !channel.name.isEmpty { return channel.name }
        let names = others.map(\.name)
        return names.isEmpty ? "Voice call" : names.joined(separator: ", ")
    }

    var placeName: String {
        if let guild { return guild.name }
        return channel?.guildID == nil ? "Direct call" : "Discord"
    }

    // MARK: - Controls

    func toggleMute() {
        if isDeafened {
            // As in Discord, unmuting while deafened also lets you hear again.
            change([["deaf": false], ["mute": false]])
        } else {
            change([["mute": !isMuted]])
        }
    }

    func toggleDeafen() {
        change([["deaf": !isDeafened]])
    }

    /// Discord takes one voice setting at a time.
    private func change(_ settings: [[String: Any]]) {
        guard let connection = link else { return }
        Task {
            do {
                for setting in settings {
                    let reply = try await connection.request("SET_VOICE_SETTINGS", setting)
                    guard connection === link else { return }
                    apply(voiceSettings: reply.object)
                }
            } catch {
                show(error, while: "change your audio")
            }
        }
    }

    func toggleCamera() {
        perform("TOGGLE_VIDEO", [:], what: "switch the camera")
    }

    func leave() {
        perform("SELECT_VOICE_CHANNEL", ["channel_id": NSNull()], what: "leave the call")
    }

    func play(_ sound: DiscordSound) {
        var arguments: [String: Any] = ["sound_id": sound.id]
        if let guildID = sound.guildID { arguments["guild_id"] = guildID }
        perform("PLAY_SOUNDBOARD_SOUND", arguments, what: "play that sound")
    }

    private func perform(_ command: String, _ arguments: [String: Any], what: String) {
        guard let connection = link else { return }
        Task {
            do {
                try await connection.request(command, arguments)
            } catch {
                show(error, while: what)
            }
        }
    }

    func setShowsSoundboard(_ shows: Bool) {
        guard shows != showsSoundboard else { return }
        showsSoundboard = shows
        if shows { loadSounds() }
    }

    /// Asked for each time the soundboard opens, so newly added sounds show up.
    private func loadSounds() {
        guard let connection = link, !isLoadingSounds else { return }
        isLoadingSounds = true

        Task {
            do {
                let reply = try await connection.request("GET_SOUNDBOARD_SOUNDS")
                guard connection === link else { return }
                let list = reply.list.isEmpty ? reply.object["sounds"] as? [[String: Any]] ?? [] : reply.list
                sounds = DiscordSound.sorted(list.compactMap(DiscordSound.init), for: channel?.guildID)
            } catch {
                guard connection === link else { return }
                show(error, while: "list your sounds")
            }
            isLoadingSounds = false
        }
    }

    private func show(_ error: Error, while what: String) {
        if case DiscordIPCError.refused(_, let message) = error {
            notice = "Couldn't \(what): \(message)"
        } else {
            notice = "Couldn't \(what). Discord didn't answer."
        }
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    // MARK: - Pictures

    /// Only pictures from Discord's own servers are fetched.
    private func loadImage(_ url: URL?) {
        guard let url, url.scheme == "https", let host = url.host,
              ["cdn.discordapp.com", "media.discordapp.net", "cdn.discord.com"].contains(host),
              images[url] == nil, !loadingImages.contains(url) else { return }
        loadingImages.insert(url)

        Task {
            let data = try? await URLSession.shared.data(from: url).0
            loadingImages.remove(url)
            guard let data, let image = NSImage(data: data) else { return }
            if images.count >= 200 { images.removeAll() }
            images[url] = image
        }
    }
}
