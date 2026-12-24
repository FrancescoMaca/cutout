import Foundation

/// How CTAP messages are split into USB HID reports.
nonisolated enum CTAPHID {
    static let broadcastChannel: UInt32 = 0xFFFF_FFFF

    static let initCommand: UInt8 = 0x06
    static let cborCommand: UInt8 = 0x10
    static let cancelCommand: UInt8 = 0x11
    static let keepAliveCommand: UInt8 = 0x3B
    static let errorCommand: UInt8 = 0x3F

    static let capabilityCBOR: UInt8 = 0x04
    static let statusTouchNeeded: UInt8 = 0x02

    /// Returns the reports to send, each exactly `reportSize` bytes long.
    static func packets(channel: UInt32, command: UInt8, payload: [UInt8], reportSize: Int = 64) -> [[UInt8]]? {
        guard reportSize > 7, payload.count <= (reportSize - 7) + 128 * (reportSize - 5) else { return nil }
        let channelBytes = bytes(of: channel)

        var packets: [[UInt8]] = []
        var first = channelBytes
        first.append(0x80 | command)
        first.append(UInt8(payload.count >> 8))
        first.append(UInt8(payload.count & 0xFF))
        var sent = min(payload.count, reportSize - first.count)
        first.append(contentsOf: payload[0..<sent])
        packets.append(padded(first, to: reportSize))

        var sequence: UInt8 = 0
        while sent < payload.count {
            var next = channelBytes
            next.append(sequence)
            let count = min(payload.count - sent, reportSize - next.count)
            next.append(contentsOf: payload[sent..<(sent + count)])
            packets.append(padded(next, to: reportSize))
            sent += count
            sequence += 1
        }
        return packets
    }

    static func bytes(of channel: UInt32) -> [UInt8] {
        [UInt8(truncatingIfNeeded: channel >> 24), UInt8(truncatingIfNeeded: channel >> 16),
         UInt8(truncatingIfNeeded: channel >> 8), UInt8(truncatingIfNeeded: channel)]
    }

    static func channel(from bytes: [UInt8]) -> UInt32 {
        bytes.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func padded(_ packet: [UInt8], to size: Int) -> [UInt8] {
        packet + [UInt8](repeating: 0, count: size - packet.count)
    }

    nonisolated struct Message: Equatable {
        let command: UInt8
        let payload: [UInt8]
    }

    /// Puts the reports for one channel back together.
    nonisolated struct Assembler {
        let channel: UInt32
        private var command: UInt8 = 0
        private var expected = 0
        private var buffer: [UInt8] = []
        private var nextSequence: UInt8 = 0
        private var isCollecting = false

        nonisolated enum Failure: Error {
            case badSequence
        }

        init(channel: UInt32) {
            self.channel = channel
        }

        /// Returns a message once every part of it has arrived. Reports for other channels are skipped.
        mutating func add(_ packet: [UInt8]) throws -> Message? {
            guard packet.count >= 7, CTAPHID.channel(from: packet) == channel else { return nil }
            if packet[4] & 0x80 != 0 {
                let incoming = packet[4] & 0x7F
                let length = Int(packet[5]) << 8 | Int(packet[6])
                let part = Array(packet[7..<min(packet.count, 7 + length)])
                // A keep-alive can arrive on its own at any time and doesn't disturb a reply in progress.
                if incoming == CTAPHID.keepAliveCommand {
                    return Message(command: incoming, payload: part)
                }
                command = incoming
                expected = length
                buffer = part
                nextSequence = 0
                isCollecting = true
            } else {
                guard isCollecting else { return nil }
                guard packet[4] == nextSequence else { throw Failure.badSequence }
                nextSequence += 1
                let remaining = expected - buffer.count
                buffer.append(contentsOf: packet[5..<min(packet.count, 5 + remaining)])
            }
            guard isCollecting, buffer.count >= expected else { return nil }
            isCollecting = false
            return Message(command: command, payload: buffer)
        }
    }
}
