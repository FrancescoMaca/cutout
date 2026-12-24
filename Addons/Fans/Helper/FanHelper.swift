//
//  FanHelper.swift
//  Cutout fan helper
//

import Foundation
import Darwin

/// The part of Cutout that runs as root, kept as small as it can be. It is installed once, with
/// the administrator password, and macOS starts it with the Mac. It does nothing until the
/// Cutout of the user who installed it connects.
///
/// It hands the fans back to macOS when the connection closes, when Cutout stops talking, and
/// when it is told to stop. While the processor is too hot it runs the fans at full speed.
struct FanHelper {
    private static let silenceLimit: Double = 10
    private static let hotTemperature: Double = 92
    private static let cooledTemperature: Double = 82

    private let hardware: FanHardware
    private let sensors: TemperatureSensors
    /// The speeds Cutout asked for, or nil while macOS has the fans.
    private var wanted: [Double]?
    private var isBoosting = false

    private init(hardware: FanHardware) {
        self.hardware = hardware
        sensors = TemperatureSensors(hardware.smc)
    }

    // MARK: - Running

    /// Waits for the given user's Cutout, one connection at a time, until told to stop.
    static func run(user: uid_t) -> Never {
        signal(SIGPIPE, SIG_IGN)
        for number in [SIGTERM, SIGINT, SIGHUP, SIGQUIT] {
            signal(number) { _ in stopRequested = 1 }
        }

        guard let hardware = FanHardware() else { exit(3) }
        hardware.recover()

        guard let listener = listen(for: user) else { exit(4) }

        while stopRequested == 0 {
            // A signal cuts the wait short.
            guard waitForData(listener, milliseconds: 5000) else { continue }
            let connection = Darwin.accept(listener, nil, nil)
            guard connection >= 0 else { continue }

            var peerUser: uid_t = 0
            var peerGroup: gid_t = 0
            if getpeereid(connection, &peerUser, &peerGroup) == 0, peerUser == user {
                // A Cutout that has gone must not be able to stall an answer.
                var on: Int32 = 1
                setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

                var helper = FanHelper(hardware: hardware)
                helper.serve(connection)
                helper.handBack()
            }
            close(connection)
        }

        hardware.releaseAll()
        unlink(FanProtocol.socketPath)
        exit(0)
    }

    private static func listen(for user: uid_t) -> Int32? {
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { return nil }

        let path = FanProtocol.socketPath
        unlink(path)
        umask(0o177)
        let bound = FanProtocol.withAddress(path) { bind(listener, $0, $1) }
        umask(0o022)
        // The socket belongs to the user, and nobody else may open it.
        guard bound == 0, chown(path, user, gid_t.max) == 0, chmod(path, 0o600) == 0,
              Darwin.listen(listener, 2) == 0 else {
            close(listener)
            return nil
        }
        return listener
    }

    private static func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }

    private static func waitForData(_ descriptor: Int32, milliseconds: Int32) -> Bool {
        var item = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        return poll(&item, 1, milliseconds) > 0
    }

    // MARK: - Serving

    private mutating func serve(_ connection: Int32) {
        var pending: [UInt8] = []
        var lastHeard = Self.now()
        var lastCheck = Self.now()

        while stopRequested == 0 {
            if Self.waitForData(connection, milliseconds: 500) {
                var buffer = [UInt8](repeating: 0, count: 256)
                let capacity = buffer.count
                let count = recv(connection, &buffer, capacity, 0)
                // Nothing to read means Cutout has gone.
                guard count > 0 else { return }
                pending += buffer[0..<count]

                while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                    let line = String(decoding: pending[..<end], as: UTF8.self)
                    pending.removeSubrange(...end)
                    guard FanProtocol.send(answer(line), to: connection) else { return }
                    // Taking the fans can take a while, which isn't silence.
                    lastHeard = Self.now()
                }
                guard pending.count < 1024 else { return }
            }

            if Self.now() - lastHeard > Self.silenceLimit { return }

            // Keeps watch on the temperature, and takes the fans back if macOS reclaimed them.
            if Self.now() - lastCheck >= 1 {
                lastCheck = Self.now()
                _ = enforce()
            }
        }
    }

    private mutating func answer(_ line: String) -> String {
        let words = line.split(separator: " ")
        switch words.first {
        case "hello":
            return "version \(FanProtocol.version)"
        case "auto":
            handBack()
            return "ok"
        case "apply":
            let speeds = words.dropFirst().compactMap { Double($0) }
            guard speeds.count == words.count - 1, speeds.count == hardware.count,
                  speeds.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                return "error The fan helper didn't understand the speeds."
            }
            wanted = speeds
            return enforce()
        default:
            return "error The fan helper didn't understand."
        }
    }

    private mutating func handBack() {
        wanted = nil
        isBoosting = false
        hardware.releaseAll()
    }

    /// Puts the wanted speeds into effect, unless it's too hot for them.
    private mutating func enforce() -> String {
        guard let wanted else { return "ok" }
        // Without a temperature there's no telling whether a slow fan is safe.
        guard let processor = TemperatureSensors.read(sensors.processor, hardware.smc) else {
            handBack()
            return "error The processor's temperature can't be read, so macOS has the fans."
        }

        let isUnderPressure = ProcessInfo.processInfo.thermalState.rawValue
            >= ProcessInfo.ThermalState.serious.rawValue
        if processor.average >= Self.hotTemperature || isUnderPressure {
            isBoosting = true
        } else if processor.average < Self.cooledTemperature {
            isBoosting = false
        }

        for fan in 0..<hardware.count {
            let speed = isBoosting ? hardware.maximum(fan) ?? 0 : wanted[fan]
            guard hardware.set(fan, speed: speed) else {
                handBack()
                return "error macOS wouldn't give up control of the fans."
            }
        }
        return isBoosting ? "boost" : "ok"
    }
}
