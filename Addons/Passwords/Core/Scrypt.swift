//
//  Scrypt.swift
//  Cutout
//
//  scrypt (RFC 7914), the key derivation that makes each guess at a master password cost
//  time and memory. CryptoKit has the hash underneath it but not scrypt itself.
//  Tests/VaultTests checks this against published and independently made results.
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

nonisolated enum Scrypt {
    nonisolated enum Failure: Error {
        case invalidParameters
    }

    /// `costExponent` is log2 of N. Memory used is about 128 × blockSize × N bytes.
    static func deriveKey(password: Data, salt: Data, costExponent: Int, blockSize: Int,
                          parallelism: Int, length: Int) throws -> Data {
        guard (1...22).contains(costExponent), (1...32).contains(blockSize),
              (1...16).contains(parallelism), (1...1024).contains(length) else {
            throw Failure.invalidParameters
        }

        let cost = 1 << costExponent
        let words = 32 * blockSize
        var blocks = pbkdf2(password: password, salt: salt, length: parallelism * 128 * blockSize)

        let table = UnsafeMutablePointer<UInt32>.allocate(capacity: cost * words)
        let current = UnsafeMutablePointer<UInt32>.allocate(capacity: words)
        let mixed = UnsafeMutablePointer<UInt32>.allocate(capacity: words)
        table.initialize(repeating: 0, count: cost * words)
        current.initialize(repeating: 0, count: words)
        mixed.initialize(repeating: 0, count: words)
        defer {
            // Everything here was derived from the password.
            wipe(table, count: cost * words)
            wipe(current, count: words)
            wipe(mixed, count: words)
            table.deallocate()
            current.deallocate()
            mixed.deallocate()
        }

        for lane in 0..<parallelism {
            let start = lane * 128 * blockSize

            for index in 0..<words {
                let offset = start + index * 4
                current[index] = UInt32(blocks[offset])
                    | UInt32(blocks[offset + 1]) << 8
                    | UInt32(blocks[offset + 2]) << 16
                    | UInt32(blocks[offset + 3]) << 24
            }

            for step in 0..<cost {
                (table + step * words).update(from: current, count: words)
                blockMix(current, into: mixed, blockSize: blockSize)
                current.update(from: mixed, count: words)
            }

            for _ in 0..<cost {
                let chosen = Int(current[(2 * blockSize - 1) * 16]) & (cost - 1)
                let row = table + chosen * words
                for index in 0..<words {
                    current[index] ^= row[index]
                }
                blockMix(current, into: mixed, blockSize: blockSize)
                current.update(from: mixed, count: words)
            }

            for index in 0..<words {
                let offset = start + index * 4
                let value = current[index]
                blocks[offset] = UInt8(truncatingIfNeeded: value)
                blocks[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
                blocks[offset + 2] = UInt8(truncatingIfNeeded: value >> 16)
                blocks[offset + 3] = UInt8(truncatingIfNeeded: value >> 24)
            }
        }

        let result = pbkdf2(password: password, salt: Data(blocks), length: length)
        blocks.withUnsafeMutableBytes { _ = $0.initializeMemory(as: UInt8.self, repeating: 0) }
        return result.withUnsafeBufferPointer { Data($0) }
    }

    /// PBKDF2-HMAC-SHA256 with one iteration, which is all scrypt asks of it.
    private static func pbkdf2(password: Data, salt: Data, length: Int) -> [UInt8] {
        let key = SymmetricKey(data: password)
        var output: [UInt8] = []
        output.reserveCapacity(length + 32)
        var counter: UInt32 = 1

        while output.count < length {
            var hmac = HMAC<SHA256>(key: key)
            hmac.update(data: salt)
            hmac.update(data: Data([
                UInt8(truncatingIfNeeded: counter >> 24), UInt8(truncatingIfNeeded: counter >> 16),
                UInt8(truncatingIfNeeded: counter >> 8), UInt8(truncatingIfNeeded: counter)
            ]))
            output.append(contentsOf: hmac.finalize())
            counter += 1
        }

        output.removeLast(output.count - length)
        return output
    }

    private static func blockMix(_ input: UnsafeMutablePointer<UInt32>,
                                 into output: UnsafeMutablePointer<UInt32>, blockSize: Int) {
        var state = [UInt32](repeating: 0, count: 16)

        state.withUnsafeMutableBufferPointer { buffer in
            let x = buffer.baseAddress!
            x.update(from: input + (2 * blockSize - 1) * 16, count: 16)

            for chunk in 0..<(2 * blockSize) {
                let source = input + chunk * 16
                for index in 0..<16 {
                    x[index] ^= source[index]
                }
                salsa208(x)
                // Even chunks fill the first half of the output, odd ones the second.
                let place = chunk / 2 + (chunk % 2) * blockSize
                (output + place * 16).update(from: x, count: 16)
            }
        }
    }

    @inline(__always)
    private static func rotate(_ value: UInt32, _ bits: UInt32) -> UInt32 {
        (value << bits) | (value >> (32 - bits))
    }

    private static func salsa208(_ block: UnsafeMutablePointer<UInt32>) {
        var x0 = block[0], x1 = block[1], x2 = block[2], x3 = block[3]
        var x4 = block[4], x5 = block[5], x6 = block[6], x7 = block[7]
        var x8 = block[8], x9 = block[9], x10 = block[10], x11 = block[11]
        var x12 = block[12], x13 = block[13], x14 = block[14], x15 = block[15]

        for _ in 0..<4 {
            // Columns
            x4 ^= rotate(x0 &+ x12, 7)
            x8 ^= rotate(x4 &+ x0, 9)
            x12 ^= rotate(x8 &+ x4, 13)
            x0 ^= rotate(x12 &+ x8, 18)
            x9 ^= rotate(x5 &+ x1, 7)
            x13 ^= rotate(x9 &+ x5, 9)
            x1 ^= rotate(x13 &+ x9, 13)
            x5 ^= rotate(x1 &+ x13, 18)
            x14 ^= rotate(x10 &+ x6, 7)
            x2 ^= rotate(x14 &+ x10, 9)
            x6 ^= rotate(x2 &+ x14, 13)
            x10 ^= rotate(x6 &+ x2, 18)
            x3 ^= rotate(x15 &+ x11, 7)
            x7 ^= rotate(x3 &+ x15, 9)
            x11 ^= rotate(x7 &+ x3, 13)
            x15 ^= rotate(x11 &+ x7, 18)
            // Rows
            x1 ^= rotate(x0 &+ x3, 7)
            x2 ^= rotate(x1 &+ x0, 9)
            x3 ^= rotate(x2 &+ x1, 13)
            x0 ^= rotate(x3 &+ x2, 18)
            x6 ^= rotate(x5 &+ x4, 7)
            x7 ^= rotate(x6 &+ x5, 9)
            x4 ^= rotate(x7 &+ x6, 13)
            x5 ^= rotate(x4 &+ x7, 18)
            x11 ^= rotate(x10 &+ x9, 7)
            x8 ^= rotate(x11 &+ x10, 9)
            x9 ^= rotate(x8 &+ x11, 13)
            x10 ^= rotate(x9 &+ x8, 18)
            x12 ^= rotate(x15 &+ x14, 7)
            x13 ^= rotate(x12 &+ x15, 9)
            x14 ^= rotate(x13 &+ x12, 13)
            x15 ^= rotate(x14 &+ x13, 18)
        }

        block[0] &+= x0
        block[1] &+= x1
        block[2] &+= x2
        block[3] &+= x3
        block[4] &+= x4
        block[5] &+= x5
        block[6] &+= x6
        block[7] &+= x7
        block[8] &+= x8
        block[9] &+= x9
        block[10] &+= x10
        block[11] &+= x11
        block[12] &+= x12
        block[13] &+= x13
        block[14] &+= x14
        block[15] &+= x15
    }

    private static func wipe(_ pointer: UnsafeMutablePointer<UInt32>, count: Int) {
        #if canImport(Darwin)
        // Unlike a plain loop, the compiler may not drop this.
        _ = memset_s(pointer, count * 4, 0, count * 4)
        #else
        pointer.update(repeating: 0, count: count)
        #endif
    }
}
