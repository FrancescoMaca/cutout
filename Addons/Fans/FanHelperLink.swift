//
//  FanHelperLink.swift
//  Cutout
//

import Foundation
import Darwin

nonisolated enum FanLinkError: Error {
    /// The helper isn't installed, isn't answering or is from another version of Cutout.
    case needsHelper
    case missingHelper
    case cancelled
    case installFailed(String)
    /// Something that may work if tried again.
    case failed(String)

    var message: String {
        switch self {
        case .needsHelper:
            return "Choose Manual or Curve to set up the fan helper again."
        case .missingHelper:
            return "This copy has no fan helper. Build Cutout with ./build.sh."
        case .cancelled:
            return "Setting up fan control needs an administrator password."
        case .installFailed(let reason), .failed(let reason):
            return reason
        }
    }
}

/// Talks to the installed fan helper, and installs or removes it. The helper gives the fans
/// back to macOS whenever the connection closes.
actor FanHelperLink {
    private var descriptor: Int32 = -1

    var isConnected: Bool { descriptor >= 0 }

    nonisolated static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: FanProtocol.helperPath)
            && FileManager.default.fileExists(atPath: FanProtocol.servicePath)
    }

    /// Connects to the installed helper. Never asks for anything.
    func connect() async throws {
        stop()
        guard Self.isInstalled else { throw FanLinkError.needsHelper }
        try await open()

        let reply = try send("hello")
        guard reply == "version \(FanProtocol.version)" else {
            stop()
            throw FanLinkError.needsHelper
        }
    }

    /// Closing the connection makes the helper give the fans back.
    func stop() {
        if descriptor >= 0 { Darwin.close(descriptor) }
        descriptor = -1
    }

    /// Sends one line and waits for the answer.
    func send(_ line: String) throws -> String {
        let lost = FanLinkError.failed("Lost touch with the fan helper, so macOS has the fans again.")
        guard descriptor >= 0, FanProtocol.send(line, to: descriptor) else { throw lost }

        var reply: [UInt8] = []
        var byte: UInt8 = 0
        while reply.count < 512 {
            guard Darwin.recv(descriptor, &byte, 1, 0) == 1 else { throw lost }
            if byte == UInt8(ascii: "\n") { return String(decoding: reply, as: UTF8.self) }
            reply.append(byte)
        }
        throw lost
    }

    // MARK: - Installing

    /// Both scripts get their paths and numbers as arguments, which are quoted there, never
    /// pasted into the script.
    ///
    /// The helper is first copied somewhere only root can change, and that copy finishes the job.
    private static let installScript = #"""
    on run argv
        set helperFile to quoted form of (item 2 of argv)
        set shellLine to "set -e; /bin/mkdir -p /Library/PrivilegedHelperTools; /bin/launchctl bootout " & quoted form of ("system/" & item 4 of argv) & " 2>/dev/null || true; /usr/bin/install -o root -g wheel -m 755 " & quoted form of (item 1 of argv) & " " & helperFile & "; " & helperFile & " install " & quoted form of (item 3 of argv)
        do shell script shellLine with prompt "Cutout needs your password once, to install its fan control helper." with administrator privileges
    end run
    """#

    private static let removeScript = #"""
    on run argv
        do shell script ((quoted form of (item 1 of argv)) & " uninstall") with prompt "Cutout needs your password to remove its fan control helper." with administrator privileges
    end run
    """#

    /// Asks for an administrator password.
    func install() async throws {
        stop()
        let bundled = Bundle(for: FanBundleToken.self).bundleURL.appendingPathComponent("Contents/Helpers/cutout-fan-helper")
        guard FileManager.default.isExecutableFile(atPath: bundled.path) else {
            throw FanLinkError.missingHelper
        }
        try await Self.runScript(Self.installScript,
                                 [bundled.path, FanProtocol.helperPath, String(getuid()), FanProtocol.label],
                                 failure: "The fan helper couldn't be installed.")
    }

    /// Asks for an administrator password.
    func uninstall() async throws {
        stop()
        try await Self.runScript(Self.removeScript, [FanProtocol.helperPath],
                                 failure: "The fan helper couldn't be removed.")
    }

    private static func runScript(_ script: String, _ arguments: [String], failure: String) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script] + arguments
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { finished in
                guard finished.terminationStatus != 0 else {
                    continuation.resume()
                    return
                }
                let data = errors.fileHandleForReading.readDataToEndOfFile()
                // -128 is AppleScript's number for pressing Cancel.
                let wasCancelled = String(decoding: data, as: UTF8.self).contains("-128")
                continuation.resume(throwing: wasCancelled
                    ? FanLinkError.cancelled
                    : FanLinkError.installFailed(failure))
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: FanLinkError.installFailed(failure))
            }
        }
    }

    // MARK: - Connecting

    /// Just after being installed, or as the Mac starts, the helper may need a moment.
    private func open() async throws {
        for _ in 0..<50 {
            let candidate = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard candidate >= 0 else { break }

            if FanProtocol.withAddress(FanProtocol.socketPath, { Darwin.connect(candidate, $0, $1) }) == 0 {
                var user: uid_t = 1
                var group: gid_t = 0
                // Only root's helper will do.
                guard getpeereid(candidate, &user, &group) == 0, user == 0 else {
                    Darwin.close(candidate)
                    break
                }
                // Taking the fans can keep the helper busy for a while.
                var timeout = timeval(tv_sec: 30, tv_usec: 0)
                setsockopt(candidate, SOL_SOCKET, SO_RCVTIMEO, &timeout,
                           socklen_t(MemoryLayout<timeval>.size))
                var on: Int32 = 1
                setsockopt(candidate, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                descriptor = candidate
                return
            }
            Darwin.close(candidate)
            try await Task.sleep(for: .milliseconds(100))
        }
        throw FanLinkError.needsHelper
    }
}

/// Something in this add-on's bundle to find the bundle by, since it isn't Cutout's own.
private final class FanBundleToken {}
