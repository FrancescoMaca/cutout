//
//  FanProtocol.swift
//  Cutout
//
//  Also compiled into the fan helper. See build.sh.
//

import Foundation
import Darwin

/// How Cutout and its fan helper talk: lines of text over a socket on this Mac.
///
/// Cutout starts with "hello", which the helper answers with its version. Then it says what it
/// wants every couple of seconds, which also tells the helper it's still there. "apply 2400 2600"
/// gives each fan a speed, and "auto" hands them back to macOS. The helper answers these with
/// "ok", "boost" (too hot, so the fans are at full speed) or "error" and the reason.
nonisolated enum FanProtocol {
    /// Raise this with any change to the helper, so that Cutout installs the new one. Rebuilding
    /// Cutout without changing it keeps the installed helper, and asks for no password.
    static let version = 1

    static let label = "com.swondi.cutout.fanhelper"
    /// Where the helper is installed. Only root can change either file.
    static let helperPath = "/Library/PrivilegedHelperTools/\(label)"
    static let servicePath = "/Library/LaunchDaemons/\(label).plist"
    /// Only root can create files in this folder.
    static let socketPath = "/private/var/run/\(label).sock"

    /// Hands `body` the socket address for a path. Nil if the path is too long for one.
    static func withAddress<Value>(_ path: String,
                                   _ body: (UnsafePointer<sockaddr>, socklen_t) -> Value) -> Value? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }

        let size = MemoryLayout<sockaddr_un>.size
        address.sun_len = UInt8(size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }

        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(size)) }
        }
    }

    /// Sends a whole line, adding the line break.
    static func send(_ line: String, to socket: Int32) -> Bool {
        let bytes = Array((line + "\n").utf8)
        var sent = 0
        while sent < bytes.count {
            let count = bytes.withUnsafeBytes { buffer in
                Darwin.send(socket, buffer.baseAddress! + sent, bytes.count - sent, 0)
            }
            guard count > 0 else { return false }
            sent += count
        }
        return true
    }
}
