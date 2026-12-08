//
//  SMC.swift
//  Cutout
//
//  Also compiled into the fan helper. See build.sh.
//

import Foundation
import IOKit

/// A connection to the System Management Controller, which looks after the Mac's sensors and fans.
///
/// Apple doesn't document it. This follows what open-source monitoring and fan tools have
/// worked out. Anyone may read from it, and only root may write.
nonisolated final class SMC {
    private let connection: io_connect_t

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var opened: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &opened) == KERN_SUCCESS else { return nil }
        connection = opened
    }

    deinit {
        IOServiceClose(connection)
    }

    /// The controller takes and returns one 80 byte record. These are the places in it that are
    /// used. Writing them by offset avoids relying on how Swift lays out a struct.
    private nonisolated enum Field {
        static let size = 80
        static let key = 0
        static let dataSize = 28
        static let dataType = 32
        static let result = 40
        static let command = 42
        static let index = 44
        static let bytes = 48
    }

    private nonisolated enum Command {
        static let readBytes: UInt8 = 5
        static let writeBytes: UInt8 = 6
        static let readKeyAtIndex: UInt8 = 8
        static let readKeyInfo: UInt8 = 9
    }

    // MARK: - Reading

    /// A value's length and four letter type, or nil if the Mac has no such key.
    func info(_ key: String) -> (size: Int, type: String)? {
        var input = record(for: key)
        input[Field.command] = Command.readKeyInfo
        guard let output = call(input) else { return nil }

        let size = Int(word(at: Field.dataSize, in: output))
        guard size > 0, size <= 32 else { return nil }
        return (size, text(word(at: Field.dataType, in: output)))
    }

    func number(_ key: String) -> Double? {
        guard let info = info(key) else { return nil }

        var input = record(for: key)
        put(UInt32(info.size), at: Field.dataSize, in: &input)
        input[Field.command] = Command.readBytes
        guard let output = call(input) else { return nil }

        let bytes = Array(output[Field.bytes..<(Field.bytes + info.size)])
        // Whole numbers come most significant byte first.
        let whole = bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }

        switch info.type {
        case "flt " where info.size == 4:
            let value = Float(bitPattern: word(at: Field.bytes, in: output))
            return value.isFinite ? Double(value) : nil
        case "ui8 ", "ui16", "ui32":
            return Double(whole)
        // Intel's fixed point formats.
        case "fpe2" where info.size == 2:
            return Double(whole) / 4
        case "sp78" where info.size == 2:
            return Double(Int16(bitPattern: UInt16(truncatingIfNeeded: whole))) / 256
        default:
            return nil
        }
    }

    func key(at index: Int) -> String? {
        var input = [UInt8](repeating: 0, count: Field.size)
        input[Field.command] = Command.readKeyAtIndex
        put(UInt32(index), at: Field.index, in: &input)
        guard let output = call(input) else { return nil }
        return text(word(at: Field.key, in: output))
    }

    // MARK: - Writing

    /// Only works as root. The bytes must be exactly as long as the key's value.
    func write(_ key: String, bytes: [UInt8]) -> Bool {
        guard let info = info(key), info.size == bytes.count else { return false }

        var input = record(for: key)
        put(UInt32(info.size), at: Field.dataSize, in: &input)
        input[Field.command] = Command.writeBytes
        for (offset, byte) in bytes.enumerated() {
            input[Field.bytes + offset] = byte
        }
        return call(input) != nil
    }

    // MARK: - The record

    private func record(for key: String) -> [UInt8] {
        var record = [UInt8](repeating: 0, count: Field.size)
        // Key names are four characters packed into a number.
        put(key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }, at: Field.key, in: &record)
        return record
    }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: Field.size)
        var outputSize = Field.size
        // 2 is the controller's one entry point for all of these.
        let status: kern_return_t = input.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                IOConnectCallStructMethod(connection, 2, source.baseAddress, Field.size,
                                          destination.baseAddress, &outputSize)
            }
        }
        guard status == KERN_SUCCESS, output[Field.result] == 0 else { return nil }
        return output
    }

    private func put(_ value: UInt32, at offset: Int, in record: inout [UInt8]) {
        withUnsafeBytes(of: value) { bytes in
            for (position, byte) in bytes.enumerated() { record[offset + position] = byte }
        }
    }

    private func word(at offset: Int, in record: [UInt8]) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(record[offset + $1]) << (8 * $1) }
    }

    private func text(_ code: UInt32) -> String {
        let characters = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        return String(decoding: characters, as: UTF8.self)
    }
}

/// The temperature sensors this Mac has, grouped by what they measure.
nonisolated struct TemperatureSensors {
    let processor: [String]
    let graphics: [String]
    let battery: [String]

    /// Looks through every key once. Apple silicon names its core sensors "Tp…" and "Te…" and
    /// its graphics sensors "Tg…". Intel Macs use "TC…" and "TG…".
    init(_ smc: SMC) {
        let total = min(Int(smc.number("#KEY") ?? 0), 6000)
        var names: [String] = []
        for index in 0..<total {
            if let name = smc.key(at: index), name.hasPrefix("T"), Self.value(name, smc) != nil {
                names.append(name)
            }
        }

        func matching(_ prefixes: [String]) -> [String] {
            names.filter { name in prefixes.contains { name.hasPrefix($0) } }
        }
        let cores = matching(["Tp", "Te"])
        processor = cores.isEmpty ? matching(["TC"]) : cores
        let graphicsCores = matching(["Tg"])
        graphics = graphicsCores.isEmpty ? matching(["TG"]) : graphicsCores
        battery = matching(["TB"])
    }

    /// Leaves out what can't be a working sensor's reading.
    private static func value(_ name: String, _ smc: SMC) -> Double? {
        guard let value = smc.number(name), value > 10, value < 130 else { return nil }
        return value
    }

    /// The average and the hottest of a group, in degrees Celsius.
    static func read(_ names: [String], _ smc: SMC) -> (average: Double, hottest: Double)? {
        let values = names.compactMap { value($0, smc) }
        guard let hottest = values.max() else { return nil }
        return (values.reduce(0, +) / Double(values.count), hottest)
    }
}
