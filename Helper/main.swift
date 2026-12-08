//
//  main.swift
//  Cutout fan helper
//

import Foundation
import Darwin

/// "install <user>" and "run <user>" take the ID of the user whose Cutout may connect.
let arguments = Array(CommandLine.arguments.dropFirst())
// Everything here needs root.
guard geteuid() == 0, setuid(0) == 0 else { exit(2) }

switch (arguments.first ?? "", arguments.count) {
case ("run", 2):
    guard let user = uid_t(arguments[1]) else { exit(2) }
    FanHelper.run(user: user)
case ("install", 2):
    guard let user = uid_t(arguments[1]) else { exit(2) }
    exit(FanService.install(user: user) ? 0 : 1)
case ("uninstall", 1):
    exit(FanService.uninstall() ? 0 : 1)
default:
    exit(2)
}
