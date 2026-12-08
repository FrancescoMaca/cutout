//
//  FanHardware.swift
//  Cutout fan helper
//

import Foundation
import Darwin

/// Takes the fans from macOS, sets their speeds and gives them back. Needs root.
///
/// Each fan has a mode key (0 for macOS, 1 for manual) and a target speed. Some chips refuse
/// manual mode until a test flag, "Ftst", is set. Newer ones spell the mode key in lowercase.
final class FanHardware {
    let smc: SMC
    let count: Int
    /// Fans this has tried to take, which all have to be given back.
    private var touched: Set<Int> = []
    /// True if this set the test flag, and so has to clear it.
    private var unlocked = false

    /// Says that fans are in this helper's hands, so that one starting after a crash knows to
    /// give them back. The folder is emptied when the Mac restarts, which resets the fans anyway.
    private static let marker = "/private/var/run/\(FanProtocol.label).held"

    init?() {
        guard let smc = SMC() else { return nil }
        self.smc = smc
        count = min(max(Int(smc.number("FNum") ?? 0), 0), 8)
        guard count > 0 else { return nil }
    }

    func maximum(_ fan: Int) -> Double? {
        guard let value = smc.number("F\(fan)Mx"), value > 0, value < 20_000 else { return nil }
        return value
    }

    private func modeKey(_ fan: Int) -> String? {
        ["F\(fan)Md", "F\(fan)md"].first { smc.info($0) != nil }
    }

    private func take(_ fan: Int) -> Bool {
        guard let key = modeKey(fan) else { return false }
        if touched.insert(fan).inserted { remember() }
        if smc.number(key) == 1 { return true }
        if smc.write(key, bytes: [1]), smc.number(key) == 1 { return true }

        guard smc.info("Ftst") != nil else { return false }
        if smc.number("Ftst") != 1 {
            unlocked = true
            remember()
            guard smc.write("Ftst", bytes: [1]) else { return false }
        }
        // macOS takes a few seconds to let go, so this tries for up to fifteen.
        for _ in 0..<150 {
            if stopRequested != 0 { return false }
            usleep(100_000)
            if smc.write(key, bytes: [1]), smc.number(key) == 1 { return true }
        }
        return false
    }

    /// Any speed from stopped to the fan's fastest. The fan's own slowest is not enforced, but
    /// the hardware may not follow a speed below it.
    func set(_ fan: Int, speed: Double) -> Bool {
        guard speed.isFinite, let maximum = maximum(fan), take(fan),
              smc.info("F\(fan)Tg")?.type == "flt " else { return false }
        let target = Float(min(max(speed, 0), maximum))
        let bytes = withUnsafeBytes(of: target.bitPattern.littleEndian) { Array($0) }
        return smc.write("F\(fan)Tg", bytes: bytes)
    }

    /// Gives every fan this has touched back to macOS.
    func releaseAll() {
        guard !touched.isEmpty || unlocked else { return }
        var isDone = true
        for fan in touched {
            guard let key = modeKey(fan) else { continue }
            var wasReleased = false
            for _ in 0..<20 {
                if smc.write(key, bytes: [0]) {
                    wasReleased = true
                    break
                }
                usleep(100_000)
            }
            isDone = isDone && wasReleased
        }
        touched = []
        // Only once no fan is left in manual mode.
        if unlocked {
            _ = smc.write("Ftst", bytes: [0])
            unlocked = false
        }
        if isDone { unlink(Self.marker) }
    }

    /// Gives back whatever an earlier run of the helper was still holding when it stopped.
    func recover() {
        guard let note = try? String(contentsOfFile: Self.marker, encoding: .utf8) else { return }
        touched = Set(0..<count)
        unlocked = note.hasPrefix("unlocked")
        releaseAll()
    }

    private func remember() {
        try? (unlocked ? "unlocked" : "held").write(toFile: Self.marker, atomically: true, encoding: .utf8)
    }
}

/// Set when the system asks the helper to quit.
var stopRequested: sig_atomic_t = 0
