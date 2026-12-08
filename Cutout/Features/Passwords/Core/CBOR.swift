import Foundation

/// The small part of CBOR (RFC 8949) that a FIDO2 security key speaks.
nonisolated indirect enum CBOR: Equatable {
    case int(Int)
    case bytes(Data)
    case text(String)
    case array([CBOR])
    case map([Pair])
    case bool(Bool)
    case null

    nonisolated struct Pair: Equatable {
        let key: CBOR
        let value: CBOR

        init(_ key: CBOR, _ value: CBOR) {
            self.key = key
            self.value = value
        }
    }

    nonisolated enum Failure: Error {
        case malformed
    }

    subscript(_ key: CBOR) -> CBOR? {
        guard case .map(let pairs) = self else { return nil }
        for pair in pairs where pair.key == key { return pair.value }
        return nil
    }

    subscript(_ key: Int) -> CBOR? { self[.int(key)] }
    subscript(_ key: String) -> CBOR? { self[.text(key)] }

    var intValue: Int? {
        if case .int(let value) = self { return value }
        return nil
    }

    var dataValue: Data? {
        if case .bytes(let value) = self { return value }
        return nil
    }

    var textValue: String? {
        if case .text(let value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var arrayValue: [CBOR]? {
        if case .array(let value) = self { return value }
        return nil
    }

    // MARK: Encoding

    /// Canonical CTAP2 encoding: shortest integers, and map keys in sorted order.
    func encoded() -> Data {
        var output: [UInt8] = []
        write(into: &output)
        return Data(output)
    }

    private func write(into output: inout [UInt8]) {
        switch self {
        case .int(let value):
            if value >= 0 {
                Self.writeHead(0, UInt64(value), into: &output)
            } else {
                Self.writeHead(1, UInt64(-(value + 1)), into: &output)
            }
        case .bytes(let data):
            Self.writeHead(2, UInt64(data.count), into: &output)
            output.append(contentsOf: data)
        case .text(let string):
            let utf8 = Array(string.utf8)
            Self.writeHead(3, UInt64(utf8.count), into: &output)
            output.append(contentsOf: utf8)
        case .array(let items):
            Self.writeHead(4, UInt64(items.count), into: &output)
            for item in items { item.write(into: &output) }
        case .map(let pairs):
            Self.writeHead(5, UInt64(pairs.count), into: &output)
            let encodedPairs = pairs.map { pair -> (key: [UInt8], value: CBOR) in
                var key: [UInt8] = []
                pair.key.write(into: &key)
                return (key, pair.value)
            }
            let sorted = encodedPairs.sorted { first, second in
                let firstType = first.key[0] >> 5
                let secondType = second.key[0] >> 5
                if firstType != secondType { return firstType < secondType }
                if first.key.count != second.key.count { return first.key.count < second.key.count }
                return first.key.lexicographicallyPrecedes(second.key)
            }
            for entry in sorted {
                output.append(contentsOf: entry.key)
                entry.value.write(into: &output)
            }
        case .bool(let value):
            output.append(value ? 0xF5 : 0xF4)
        case .null:
            output.append(0xF6)
        }
    }

    private static func writeHead(_ major: UInt8, _ value: UInt64, into output: inout [UInt8]) {
        let type = major << 5
        let width: Int
        if value < 24 {
            output.append(type | UInt8(value))
            return
        } else if value <= 0xFF {
            output.append(type | 24)
            width = 1
        } else if value <= 0xFFFF {
            output.append(type | 25)
            width = 2
        } else if value <= 0xFFFF_FFFF {
            output.append(type | 26)
            width = 4
        } else {
            output.append(type | 27)
            width = 8
        }
        for index in stride(from: width - 1, through: 0, by: -1) {
            output.append(UInt8(truncatingIfNeeded: value >> UInt64(index * 8)))
        }
    }

    // MARK: Decoding

    /// Decodes one item from the front of `bytes`, starting at `offset`, and moves `offset` past it.
    static func decode(_ bytes: [UInt8], offset: inout Int) throws -> CBOR {
        try decode(bytes, offset: &offset, depth: 0)
    }

    static func decode(_ data: Data) throws -> CBOR {
        var offset = 0
        return try decode([UInt8](data), offset: &offset)
    }

    private static func decode(_ bytes: [UInt8], offset: inout Int, depth: Int) throws -> CBOR {
        guard depth < 8, offset >= 0, offset < bytes.count else { throw Failure.malformed }
        let initial = bytes[offset]
        offset += 1
        let major = initial >> 5
        let info = initial & 0x1F

        if major == 7 {
            switch initial {
            case 0xF4: return .bool(false)
            case 0xF5: return .bool(true)
            case 0xF6: return .null
            default: throw Failure.malformed
            }
        }

        var argument: UInt64 = 0
        if info < 24 {
            argument = UInt64(info)
        } else if info <= 27 {
            let width = 1 << Int(info - 24)
            guard bytes.count - offset >= width else { throw Failure.malformed }
            for _ in 0..<width {
                argument = argument << 8 | UInt64(bytes[offset])
                offset += 1
            }
        } else {
            throw Failure.malformed
        }

        switch major {
        case 0:
            guard argument <= UInt64(Int.max) else { throw Failure.malformed }
            return .int(Int(argument))
        case 1:
            guard argument <= UInt64(Int.max) else { throw Failure.malformed }
            return .int(-1 - Int(argument))
        case 2, 3:
            guard argument <= UInt64(bytes.count - offset) else { throw Failure.malformed }
            let slice = bytes[offset..<(offset + Int(argument))]
            offset += Int(argument)
            if major == 2 { return .bytes(Data(slice)) }
            guard let string = String(bytes: slice, encoding: .utf8) else { throw Failure.malformed }
            return .text(string)
        case 4:
            // Every item takes at least one byte, which caps how large a claimed count can be.
            guard argument <= UInt64(bytes.count - offset) else { throw Failure.malformed }
            var items: [CBOR] = []
            for _ in 0..<Int(argument) {
                items.append(try decode(bytes, offset: &offset, depth: depth + 1))
            }
            return .array(items)
        case 5:
            guard argument <= UInt64(bytes.count - offset) else { throw Failure.malformed }
            var pairs: [Pair] = []
            for _ in 0..<Int(argument) {
                let key = try decode(bytes, offset: &offset, depth: depth + 1)
                let value = try decode(bytes, offset: &offset, depth: depth + 1)
                pairs.append(Pair(key, value))
            }
            return .map(pairs)
        default:
            throw Failure.malformed
        }
    }
}
