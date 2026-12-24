//
//  FanService.swift
//  Cutout fan helper
//

import Foundation
import Darwin

/// Registers the installed helper with macOS, and removes it again. Both need root.
enum FanService {
    /// Only works from the installed copy, which Cutout's password prompt puts in place first.
    static func install(user: uid_t) -> Bool {
        guard CommandLine.arguments[0] == FanProtocol.helperPath else { return false }

        let service: [String: Any] = [
            "Label": FanProtocol.label,
            "ProgramArguments": [FanProtocol.helperPath, "run", String(user)],
            "RunAtLoad": true,
            "KeepAlive": true,
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: service,
                                                             format: .xml, options: 0),
              (try? data.write(to: URL(fileURLWithPath: FanProtocol.servicePath),
                               options: .atomic)) != nil,
              chown(FanProtocol.servicePath, 0, 0) == 0,
              chmod(FanProtocol.servicePath, 0o644) == 0 else { return false }

        _ = launchctl("enable", "system/\(FanProtocol.label)")
        // A copy that was just stopped can take a moment to go.
        for _ in 0..<20 {
            if launchctl("bootstrap", "system", FanProtocol.servicePath) { return true }
            usleep(250_000)
        }
        return false
    }

    /// Stopping the running helper makes it give the fans back.
    static func uninstall() -> Bool {
        unlink(FanProtocol.servicePath)
        unlink(FanProtocol.helperPath)
        _ = launchctl("bootout", "system/\(FanProtocol.label)")
        return true
    }

    private static func launchctl(_ arguments: String...) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
