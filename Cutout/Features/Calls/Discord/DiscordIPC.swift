//
//  DiscordIPC.swift
//  Cutout
//
//  The socket the Discord app listens on for other apps on this Mac. Every message is a
//  kind, a length (both four bytes, little-endian) and that much JSON.
//

import Foundation
import Darwin

/// What Discord sent back. Each command returns its own shape, so it's read field by field.
nonisolated struct DiscordPayload: @unchecked Sendable {
    let value: Any?

    var object: [String: Any] { value as? [String: Any] ?? [:] }
    var list: [[String: Any]] { value as? [[String: Any]] ?? [] }
}

nonisolated struct DiscordEvent: Sendable {
    let name: String
    let data: DiscordPayload
}

nonisolated enum DiscordIPCError: Error, Equatable {
    case notRunning
    case closed
    case timedOut
    case refused(code: Int, message: String)
}

/// One connection to the Discord app. It's used once: after closing, make a new one.
nonisolated final class DiscordIPC: @unchecked Sendable {
    private nonisolated enum Kind: UInt32 {
        case handshake = 0, message = 1, close = 2, ping = 3, pong = 4
    }

    private static let largestMessage = 8 << 20
    private static let readyKey = "ready"

    /// Things Discord reports on its own. It ends when the connection does.
    let events: AsyncStream<DiscordEvent>
    private let eventSink: AsyncStream<DiscordEvent>.Continuation

    /// Guards everything below. `writeLock` keeps two messages from mixing on the socket.
    private let lock = NSLock()
    private let writeLock = NSLock()
    private var descriptor: Int32 = -1
    private var isClosed = false
    private var waiting: [String: CheckedContinuation<DiscordPayload, Error>] = [:]

    init() {
        (events, eventSink) = AsyncStream.makeStream(of: DiscordEvent.self)
    }

    /// Connects and says which application this is.
    func open(clientID: String) async throws {
        guard let socket = Self.connectedSocket() else { throw DiscordIPCError.notRunning }

        let wasClosed: Bool = lock.withLock {
            if !isClosed { descriptor = socket }
            return isClosed
        }
        if wasClosed {
            Darwin.close(socket)
            throw DiscordIPCError.closed
        }

        let reader = Thread { [self] in readMessages(from: socket) }
        reader.name = "Cutout Discord connection"
        reader.start()

        _ = try await reply(to: Self.readyKey, timeout: 10) {
            try self.send(.handshake, ["v": 1, "client_id": clientID])
        }
    }

    @discardableResult
    func request(_ command: String, _ arguments: [String: Any] = [:], event: String? = nil,
                 timeout: TimeInterval = 10) async throws -> DiscordPayload {
        let nonce = UUID().uuidString
        var message: [String: Any] = ["cmd": command, "args": arguments, "nonce": nonce]
        if let event { message["evt"] = event }

        return try await reply(to: nonce, timeout: timeout) {
            try self.send(.message, message)
        }
    }

    func subscribe(_ event: String, _ arguments: [String: Any] = [:]) async throws {
        try await request("SUBSCRIBE", arguments, event: event)
    }

    func unsubscribe(_ event: String, _ arguments: [String: Any] = [:]) async throws {
        try await request("UNSUBSCRIBE", arguments, event: event)
    }

    func close() {
        close(because: .closed)
    }

    private func close(because error: DiscordIPCError) {
        let abandoned: [CheckedContinuation<DiscordPayload, Error>] = lock.withLock {
            guard !isClosed else { return [] }
            isClosed = true
            // Wakes the reader, which then gives the socket back.
            if descriptor >= 0 { shutdown(descriptor, SHUT_RDWR) }
            let all = Array(waiting.values)
            waiting.removeAll()
            return all
        }
        abandoned.forEach { $0.resume(throwing: error) }
        eventSink.finish()
    }

    // MARK: - Waiting for replies

    private func reply(to key: String, timeout: TimeInterval,
                       after transmit: () throws -> Void) async throws -> DiscordPayload {
        try await withCheckedThrowingContinuation { continuation in
            let isOpen: Bool = lock.withLock {
                guard !isClosed else { return false }
                waiting[key] = continuation
                return true
            }
            guard isOpen else {
                continuation.resume(throwing: DiscordIPCError.closed)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.finish(key, with: .failure(DiscordIPCError.timedOut))
            }
            do {
                try transmit()
            } catch {
                finish(key, with: .failure(error))
            }
        }
    }

    /// Whoever takes the continuation out of the list resumes it, so it happens only once.
    private func finish(_ key: String, with result: Result<DiscordPayload, Error>) {
        let continuation = lock.withLock { waiting.removeValue(forKey: key) }
        continuation?.resume(with: result)
    }

    // MARK: - Writing

    private func send(_ kind: Kind, _ body: [String: Any]) throws {
        try send(kind, data: JSONSerialization.data(withJSONObject: body))
    }

    private func send(_ kind: Kind, data body: Data) throws {
        var message = Data()
        for number in [kind.rawValue, UInt32(body.count)] {
            withUnsafeBytes(of: number.littleEndian) { message.append(contentsOf: $0) }
        }
        message.append(body)

        try writeLock.withLock {
            let socket: Int32 = lock.withLock { isClosed ? -1 : descriptor }
            guard socket >= 0 else { throw DiscordIPCError.closed }

            try message.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                var sent = 0
                while sent < buffer.count {
                    let count = Darwin.write(socket, buffer.baseAddress! + sent, buffer.count - sent)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { throw DiscordIPCError.closed }
                    sent += count
                }
            }
        }
    }

    // MARK: - Reading

    private func readMessages(from socket: Int32) {
        var reason = DiscordIPCError.closed
        var isReady = false

        while let header = Self.read(8, from: socket) {
            let kind = Self.number(in: header, at: 0)
            let length = Int(Self.number(in: header, at: 4))
            guard length <= Self.largestMessage, let body = Self.read(length, from: socket) else { break }

            if kind == Kind.ping.rawValue {
                try? send(.pong, data: body)
                continue
            }
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]

            if kind == Kind.close.rawValue {
                // Turned away at the door, Discord says why, such as a Client ID it doesn't
                // know. Later on it's only a goodbye, and connecting again is fine.
                if !isReady {
                    reason = .refused(code: json["code"] as? Int ?? 0,
                                      message: json["message"] as? String ?? "Discord closed the connection")
                }
                break
            }
            if kind == Kind.message.rawValue {
                if json["evt"] as? String == "READY" { isReady = true }
                handle(json)
            }
        }

        close(because: reason)
        writeLock.withLock {
            lock.withLock {
                Darwin.close(socket)
                descriptor = -1
            }
        }
    }

    private func handle(_ json: [String: Any]) {
        let command = json["cmd"] as? String
        let event = json["evt"] as? String
        let data = json["data"]

        if command == "DISPATCH" {
            guard let event else { return }
            if event == "READY" {
                finish(Self.readyKey, with: .success(DiscordPayload(value: data)))
            } else {
                eventSink.yield(DiscordEvent(name: event, data: DiscordPayload(value: data)))
            }
            return
        }

        guard let nonce = json["nonce"] as? String else { return }
        if event == "ERROR" {
            let details = data as? [String: Any]
            finish(nonce, with: .failure(DiscordIPCError.refused(
                code: details?["code"] as? Int ?? 0,
                message: details?["message"] as? String ?? "Discord refused the request")))
        } else {
            finish(nonce, with: .success(DiscordPayload(value: data)))
        }
    }

    private static func read(_ count: Int, from socket: Int32) -> Data? {
        guard count > 0 else { return Data() }
        var bytes = [UInt8](repeating: 0, count: count)
        var received = 0

        while received < count {
            let result = bytes.withUnsafeMutableBytes { buffer in
                Darwin.read(socket, buffer.baseAddress! + received, count - received)
            }
            if result < 0 && errno == EINTR { continue }
            guard result > 0 else { return nil }
            received += result
        }
        return Data(bytes)
    }

    private static func number(in data: Data, at offset: Int) -> UInt32 {
        data.dropFirst(offset).prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    // MARK: - Finding the socket

    /// Discord puts `discord-ipc-0` in the temporary folder, or a higher number if that's taken.
    private static func connectedSocket() -> Int32? {
        let environment = ProcessInfo.processInfo.environment
        let folders = [environment["XDG_RUNTIME_DIR"], environment["TMPDIR"], NSTemporaryDirectory(), "/tmp"]
            .compactMap { $0 }

        for folder in folders {
            for index in 0..<10 {
                let path = (folder as NSString).appendingPathComponent("discord-ipc-\(index)")
                guard FileManager.default.fileExists(atPath: path), let socket = connect(to: path) else { continue }
                return socket
            }
        }
        return nil
    }

    private static func connect(to path: String) -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)

        let bytes = Array(path.utf8)
        // One byte is left for the zero that ends the path.
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }

        // Writing to a connection Discord has dropped must fail, not end Cutout.
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var limit = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        // The sign-in token goes over this socket, so the other end has to be this user's own.
        var user = uid_t()
        var group = gid_t()
        guard result == 0, getpeereid(descriptor, &user, &group) == 0, user == getuid() else {
            Darwin.close(descriptor)
            return nil
        }
        return descriptor
    }
}
